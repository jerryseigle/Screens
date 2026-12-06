import Foundation
import CryptoKit
import Security

/// Public native clients use Planning Center's authorization-code exchange with PKCE.
/// Register this redirect URI for the public application. Its client ID is not a secret.
struct PlanningCenterAuthorization {
    static let callbackScheme = "com.churchsimply.screens"
    static let callback = "com.churchsimply.screens://planning-center/authorized"
    let clientID: String
    let verifier: String
    let state: String

    init(clientID: String) throws {
        let value = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw StudioError("Enter the public client ID from the registered Planning Center app.") }
        self.clientID = value
        verifier = try Self.randomKey()
        state = try Self.randomKey()
    }

    private static func randomKey() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
        guard status == errSecSuccess else { throw StudioError("Screens could not start a secure sign-in. Please try again.") }
        return encoded(Data(bytes))
    }

    private static func encoded(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    var url: URL {
        var parts = URLComponents(string: "https://api.planningcenteronline.com/oauth/authorize")!
        parts.queryItems = ["client_id":clientID, "redirect_uri":Self.callback, "response_type":"code",
                            "scope":"services", "state":state, "code_challenge_method":"S256",
                            "code_challenge":Self.encoded(Data(SHA256.hash(data: Data(verifier.utf8))))]
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        return parts.url!
    }

    func code(from url: URL) throws -> String {
        guard let response = URLComponents(url: url, resolvingAgainstBaseURL: false),
              response.scheme == Self.callbackScheme, response.host == "planning-center",
              response.user == nil, response.password == nil, response.port == nil, response.fragment == nil,
              response.path == "/authorized", let fields = response.queryItems,
              fields.filter({ $0.name == "state" }).map(\.value) == [state] else {
            throw StudioError("The sign-in response did not match this request. Start sign-in again.")
        }
        if fields.contains(where: { $0.name == "error" }) { throw StudioError("Planning Center did not grant access.") }
        let codes = fields.filter { $0.name == "code" }.compactMap(\.value)
        guard codes.count == 1, !codes[0].isEmpty else { throw StudioError("Planning Center did not return an authorization code.") }
        return codes[0]
    }

    func complete(callbackURL: URL, session: URLSession = URLSession(configuration: .ephemeral)) async throws -> PlanningCenterClient {
        let code = try code(from: callbackURL)
        let token = try await PlanningCenterAccessToken.fetch(["client_id":clientID, "code":code,
            "redirect_uri":Self.callback,"grant_type":"authorization_code","code_verifier":verifier], session: session)
        let account = PlanningCenterOAuthAccount(clientID: clientID, token: token, session: session)
        return PlanningCenterClient(session: session) { try await account.authorization() }
    }
}

private struct PlanningCenterAccessToken: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Int
    let tokenType: String
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token", refreshToken = "refresh_token", expiresIn = "expires_in", tokenType = "token_type"
    }

    static func fetch(_ fields: [String:String], session: URLSession) async throws -> Self {
        var request = URLRequest(url: URL(string:"https://api.planningcenteronline.com/oauth/token")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Screens by Create It for Church (com.churchsimply.screens)", forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONEncoder().encode(fields)
        let (data,response) = try await session.data(for: request, delegate: RejectPlanningRedirects())
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw StudioError("Planning Center could not authorize Screens. Check the public client ID and registered callback, then sign in again.") }
        let result = try JSONDecoder().decode(Self.self, from: data)
        guard result.tokenType.lowercased() == "bearer", !result.accessToken.isEmpty, result.expiresIn > 0 else {
            throw StudioError("Planning Center returned an unsupported sign-in response.")
        }
        return result
    }
}

private actor PlanningCenterOAuthAccount {
    let clientID: String
    let session: URLSession
    private var token: PlanningCenterAccessToken
    private var expires: Date
    private var refreshing: Task<PlanningCenterAccessToken, Error>?

    init(clientID: String, token: PlanningCenterAccessToken, session: URLSession) {
        self.clientID = clientID; self.token = token; self.session = session
        expires = Date().addingTimeInterval(TimeInterval(token.expiresIn))
    }

    func authorization() async throws -> String {
        if expires.timeIntervalSinceNow <= 30 {
            guard let refresh = token.refreshToken else { throw StudioError("Your Planning Center sign-in expired. Reconnect in Connections.") }
            if let refreshing { return "Bearer " + (try await refreshing.value).accessToken }
            let fields = ["grant_type":"refresh_token", "client_id":clientID, "refresh_token":refresh]
            let task = Task { try await PlanningCenterAccessToken.fetch(fields, session: session) }
            refreshing = task
            defer { refreshing = nil }
            token = try await task.value
            expires = Date().addingTimeInterval(TimeInterval(token.expiresIn))
        }
        return "Bearer " + token.accessToken
    }
}
