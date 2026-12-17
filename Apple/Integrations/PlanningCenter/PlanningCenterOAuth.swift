import Foundation
import CryptoKit
import Security

/// Public native clients use Planning Center's authorization-code exchange with PKCE.
/// Register this redirect URI for the public application. Its client ID is not a secret.
struct PlanningCenterAuthorization {
    static let callbackScheme = "com.churchpolished.screens"
    static let callback = "com.churchpolished.screens://planning-center/authorized"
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
        let account = PlanningCenterOAuthAccount(clientID: clientID, signedIn: token, session: session)
        return PlanningCenterClient(session: session) { try await account.authorization() }
    }

    /// The sign-in saved on this Mac, ready to use again, or nil when there is none for this client ID.
    static func savedClient(clientID: String, session: URLSession = URLSession(configuration: .ephemeral)) -> PlanningCenterClient? {
        guard let refresh = PlanningCenterSavedSignIn.refreshToken(for: clientID) else { return nil }
        let account = PlanningCenterOAuthAccount(clientID: clientID, saved: refresh, session: session)
        return PlanningCenterClient(session: session) { try await account.authorization() }
    }
}

/// Keeps the browser sign-in in the Keychain between launches, as YouTube's is kept, until the operator disconnects or
/// Planning Center ends it. Only the refresh token is saved; each launch trades it for a new short-lived pass.
enum PlanningCenterSavedSignIn {
    private static let account = "planning-center-sign-in"
    private struct Saved: Codable { var clientID: String; var refreshToken: String }

    private static var saved: Saved? { Keychain.get(account).flatMap { try? JSONDecoder().decode(Saved.self, from: Data($0.utf8)) } }
    static var exists: Bool { saved != nil }

    static func refreshToken(for clientID: String) -> String? {
        guard let saved, saved.clientID == clientID else { return nil }
        return saved.refreshToken
    }

    static func save(clientID: String, refreshToken: String) {
        let data = try? JSONEncoder().encode(Saved(clientID: clientID, refreshToken: refreshToken))
        Keychain.set(account, data.flatMap { String(data: $0, encoding: .utf8) })
    }

    /// Replaces a renewed sign-in only while it is still the one saved, so a renewal that finishes after Disconnect
    /// never brings it back.
    static func replace(_ old: String, with new: String, clientID: String) {
        guard refreshToken(for: clientID) == old else { return }
        save(clientID: clientID, refreshToken: new)
    }

    /// Forgets the saved sign-in, and asks Planning Center to end it too when the operator disconnects.
    static func forget(revoking: Bool = false) {
        let ended = saved
        Keychain.set(account, nil)
        guard revoking, let ended else { return }
        Task.detached {
            var request = URLRequest(url: URL(string: "https://api.planningcenteronline.com/oauth/revoke")!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONEncoder().encode(["client_id": ended.clientID, "token": ended.refreshToken])
            _ = try? await URLSession(configuration: .ephemeral).data(for: request)
        }
    }
}

/// Planning Center no longer accepts the saved sign-in, so the person signs in again.
struct PlanningCenterSignInRefused: Error {}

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
        request.setValue("Screens by ChurchPolished (com.churchpolished.screens)", forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONEncoder().encode(fields)
        let (data,response) = try await session.data(for: request, delegate: RejectPlanningRedirects())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            if fields["grant_type"] == "refresh_token", status == 400 || status == 401 { throw PlanningCenterSignInRefused() }
            throw StudioError("Planning Center could not authorize Screens. Check the public client ID and registered callback, then sign in again.")
        }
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
    private var access: String?
    private var refresh: String?
    private var expires = Date.distantPast
    private var refreshing: Task<PlanningCenterAccessToken, Error>?

    /// A new sign-in, saved so Screens stays signed in after it closes.
    init(clientID: String, signedIn token: PlanningCenterAccessToken, session: URLSession) {
        self.clientID = clientID; self.session = session
        access = token.accessToken; refresh = token.refreshToken
        expires = Date().addingTimeInterval(TimeInterval(token.expiresIn))
        if let refresh = token.refreshToken { PlanningCenterSavedSignIn.save(clientID: clientID, refreshToken: refresh) }
        else { PlanningCenterSavedSignIn.forget() }
    }

    /// The sign-in saved on this Mac. Its first request gets a new pass.
    init(clientID: String, saved refresh: String, session: URLSession) {
        self.clientID = clientID; self.session = session; self.refresh = refresh
    }

    func authorization() async throws -> String {
        if let access, expires.timeIntervalSinceNow > 30 { return "Bearer " + access }
        if let refreshing { return "Bearer " + (try await refreshing.value).accessToken }
        guard let old = refresh else { throw StudioError("Your Planning Center sign-in expired. Reconnect in Connections.") }
        let fields = ["grant_type":"refresh_token", "client_id":clientID, "refresh_token":old]
        let task = Task { try await PlanningCenterAccessToken.fetch(fields, session: session) }
        refreshing = task
        defer { refreshing = nil }
        let token: PlanningCenterAccessToken
        do { token = try await task.value } catch is PlanningCenterSignInRefused {
            if PlanningCenterSavedSignIn.refreshToken(for: clientID) == old { PlanningCenterSavedSignIn.forget() }
            refresh = nil
            throw StudioError("Your Planning Center sign-in has ended. Sign in again in Connections.")
        }
        access = token.accessToken
        expires = Date().addingTimeInterval(TimeInterval(token.expiresIn))
        // Planning Center may hand out a new refresh token each time, and the old one then stops working.
        if let next = token.refreshToken, next != old {
            refresh = next
            PlanningCenterSavedSignIn.replace(old, with: next, clientID: clientID)
        }
        return "Bearer " + token.accessToken
    }
}
