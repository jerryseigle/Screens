import AuthenticationServices
import CryptoKit
import Foundation

/// The YouTube channel Screens streams to. The person signs in to Google in their own browser and Screens never sees a
/// password. What Google gives back is kept in this computer's Keychain, so they sign in once.
///
/// Screens is registered with Google as an app that can't hold a secret, so sign-in uses a one-time proof (PKCE) and only
/// the public client ID is in the build.
@MainActor
final class YouTubeAccount: NSObject, ObservableObject {
    static let shared = YouTubeAccount()
    nonisolated static let scope = "https://www.googleapis.com/auth/youtube"

    /// The public client ID Google gave Screens, set when the app is built (SCREENS_YOUTUBE_CLIENT_ID).
    nonisolated static let bundledClientID = Bundle.main.object(forInfoDictionaryKey: "ScreensYouTubeClientID") as? String ?? ""

    struct Channel: Codable, Equatable {
        var id: String
        var title: String
    }

    @Published private(set) var channel: Channel?
    @Published private(set) var signingIn = false
    /// Google no longer accepts the saved sign-in, so the person signs in again.
    @Published private(set) var expired = false

    /// Why the last sign-in or sign-out from Settings failed, until the operator presses OK.
    @Published private(set) var problem: String?

    func report(_ error: Error) { problem = error.localizedDescription }
    func dismissProblem() { problem = nil }

    let clientID: String
    private let session: URLSession
    private let tokenAddress: URL
    private let revokeAddress: URL
    private let defaults: UserDefaults
    private static let tokenAccount = "youtube-refresh-token"
    private static let channelKey = "broadcast.youtube.channel"
    private var access: (token: String, until: Date)?
    private var refreshing: Task<String, Error>?
    private var browser: ASWebAuthenticationSession?

    init(clientID: String = YouTubeAccount.bundledClientID,
         google: URL = URL(string: "https://oauth2.googleapis.com")!, session: URLSession = URLSession(configuration: .ephemeral),
         defaults: UserDefaults = ScreensPreferences.current) {
        self.clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        tokenAddress = google.appendingPathComponent("token")
        revokeAddress = google.appendingPathComponent("revoke")
        self.session = session
        self.defaults = defaults
        super.init()
        channel = defaults.data(forKey: Self.channelKey).flatMap { try? JSONDecoder().decode(Channel.self, from: $0) }
    }

    /// This build knows its Google client ID, so signing in is possible.
    var available: Bool { !clientID.isEmpty }
    var signedIn: Bool { channel != nil && !expired }

    // MARK: Signing in

    /// One sign-in: what is sent to Google and what its answer must match.
    struct Request {
        let clientID: String
        let verifier: String
        let state: String

        init(clientID: String) throws {
            self.clientID = clientID
            verifier = try Self.random()
            state = try Self.random()
        }

        /// Google sends the answer to the client ID written backwards, which only Screens is listening for.
        var scheme: String { clientID.split(separator: ".").reversed().joined(separator: ".") }
        var callback: String { scheme + ":/oauth2redirect" }

        var url: URL {
            var parts = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
            parts.queryItems = [
                URLQueryItem(name: "client_id", value: clientID), URLQueryItem(name: "redirect_uri", value: callback),
                URLQueryItem(name: "response_type", value: "code"), URLQueryItem(name: "scope", value: YouTubeAccount.scope),
                URLQueryItem(name: "state", value: state), URLQueryItem(name: "code_challenge_method", value: "S256"),
                URLQueryItem(name: "code_challenge", value: Self.encoded(Data(SHA256.hash(data: Data(verifier.utf8)))))
            ]
            return parts.url!
        }

        func code(from answer: URL) throws -> String {
            let fields = URLComponents(url: answer, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard answer.scheme?.lowercased() == scheme.lowercased(), fields.filter({ $0.name == "state" }).map(\.value) == [state] else {
                throw StudioError("The answer from Google did not match this sign-in. Try again.")
            }
            guard !fields.contains(where: { $0.name == "error" }), let code = fields.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
                throw StudioError("Google did not give Screens access to YouTube.")
            }
            return code
        }

        private static func random() throws -> String {
            var bytes = [UInt8](repeating: 0, count: 32)
            guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw StudioError("Screens could not start a secure sign-in. Try again.") }
            return encoded(Data(bytes))
        }

        private static func encoded(_ data: Data) -> String {
            data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
    }

    /// Opens Google's sign-in page in the browser. Returns false when the person closed it.
    @discardableResult
    func signIn() async throws -> Bool {
        guard available else { throw StudioError("YouTube sign-in isn't set up in this copy of Screens yet. Use a server and stream key for now.") }
        guard !signingIn else { throw StudioError("Finish signing in with the page already open in your browser.") }
        signingIn = true
        defer { signingIn = false; browser = nil }
        let request = try Request(clientID: clientID)
        let answer: URL
        do { answer = try await openBrowser(request) }
        catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin { return false }
        try await finish(request, answer: answer)
        return true
    }

    func cancelSignIn() { browser?.cancel() }

    private func openBrowser(_ request: Request) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: request.url, callbackURLScheme: request.scheme) { url, error in
                if let url { continuation.resume(returning: url) } else { continuation.resume(throwing: error ?? StudioError("The sign-in page closed.")) }
            }
            session.presentationContextProvider = self
            browser = session
            if !session.start() { continuation.resume(throwing: StudioError("Screens could not open your browser to sign in.")) }
        }
    }

    /// Trades Google's one-time code for a lasting sign-in, then finds the channel.
    func finish(_ request: Request, answer: URL) async throws {
        let fields = try await token(["client_id": clientID, "code": request.code(from: answer), "code_verifier": request.verifier,
                                      "redirect_uri": request.callback, "grant_type": "authorization_code"])
        guard let refresh = fields.refresh_token else { throw StudioError("Google did not let Screens stay signed in. Try again.") }
        if let granted = fields.scope, !granted.split(separator: " ").contains(Substring(Self.scope)) {
            throw StudioError("Screens needs permission to manage your YouTube account. Sign in again and leave that box checked.")
        }
        Keychain.set(Self.tokenAccount, refresh)
        keep(fields)
        expired = false
        do {
            guard let found = try await YouTubeLive.shared.api.channel() else {
                throw StudioError("This Google account has no YouTube channel. Make one at youtube.com, or sign in with the account that has it.")
            }
            remember(found)
        } catch {
            forget()
            throw error
        }
    }

    /// Takes Screens' access away at Google as well as here.
    func signOut() async {
        let saved = Keychain.get(Self.tokenAccount)
        forget()
        guard let saved else { return }
        var request = URLRequest(url: revokeAddress)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.form(["token": saved])
        _ = try? await session.data(for: request)
    }

    private func forget() {
        Keychain.set(Self.tokenAccount, nil)
        access = nil
        refreshing?.cancel()
        refreshing = nil
        expired = false
        remember(nil)
    }

    private func remember(_ next: Channel?) {
        channel = next
        if let next, let data = try? JSONEncoder().encode(next) { defaults.set(data, forKey: Self.channelKey) } else { defaults.removeObject(forKey: Self.channelKey) }
    }

    // MARK: Access

    private struct Token: Decodable {
        var access_token: String
        var expires_in: Double
        var refresh_token: String?
        var scope: String?
    }
    private struct Refusal: Decodable { var error: String }

    /// A pass for YouTube's requests, made again when it runs out.
    func accessToken(fresh: Bool = false) async throws -> String {
        if !fresh, let access, access.until.timeIntervalSinceNow > 60 { return access.token }
        if let refreshing { return try await refreshing.value }
        guard !expired, let saved = Keychain.get(Self.tokenAccount) else { throw StudioError("Sign in to YouTube in Settings › Streaming.") }
        let task = Task { () throws -> String in
            let fields = try await token(["client_id": clientID, "refresh_token": saved, "grant_type": "refresh_token"])
            keep(fields)
            return fields.access_token
        }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private func keep(_ fields: Token) {
        access = (fields.access_token, Date().addingTimeInterval(fields.expires_in))
    }

    private func token(_ fields: [String: String]) async throws -> Token {
        var request = URLRequest(url: tokenAddress)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.form(fields)
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await session.data(for: request) }
        catch { throw StudioError("Screens couldn't reach Google. Check the internet connection and try again.") }
        guard (response as? HTTPURLResponse)?.statusCode == 200, let token = try? JSONDecoder().decode(Token.self, from: data) else {
            if (try? JSONDecoder().decode(Refusal.self, from: data))?.error == "invalid_grant" {
                if channel != nil { expired = true }
                throw StudioError("Your YouTube sign-in has ended. Sign in again in Settings › Streaming.")
            }
            throw StudioError("Google didn't accept the sign-in. Try again.")
        }
        return token
    }

    private static func form(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return Data(fields.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&").utf8)
    }
}

extension YouTubeAccount: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        #if os(macOS)
        NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible } ?? ASPresentationAnchor()
        #else
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
        #endif
    }
}
