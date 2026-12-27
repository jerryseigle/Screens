import CryptoKit
import Foundation
import Network
#if os(iOS)
import AuthenticationServices
import UIKit
#endif

/// Signs in with ChatGPT, so Ask AI can use the plan a person already has. The person signs in on OpenAI's own page in
/// their browser; Screens never sees a password. It keeps only the passes OpenAI gives it, in the Keychain.
@MainActor
final class ChatGPTSignIn: NSObject, ObservableObject {
    static let shared = ChatGPTSignIn()

    private struct Saved: Codable {
        var clientID: String
        var access: String
        var refresh: String
        var expires: Date
        var person: String
        var email: String?
    }

    @Published private(set) var isWaiting = false
    @Published private(set) var email: String?
    @Published private(set) var isSignedIn = false
    /// Said once after signing in, as OpenAI asks.
    @Published var showsNotice = false

    private let account = "chatgpt-sign-in"
    private let site = "https://auth.openai.com"
    private var saved: Saved?
    private var listener: NWListener?
    private var refreshing: Task<String, Error>?
    #if os(iOS)
    private var session: ASWebAuthenticationSession?
    #endif

    private override init() {
        super.init()
        if let text = Keychain.get(account), let kept = try? JSONDecoder().decode(Saved.self, from: Data(text.utf8)) { hold(kept) }
    }

    private func hold(_ next: Saved?) {
        saved = next
        isSignedIn = next != nil
        email = next?.email
    }

    private func keep(_ next: Saved?) {
        hold(next)
        Keychain.set(account, next.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) })
    }

    /// A name for this computer that says nothing about who uses it.
    private var host: String {
        let key = "screens.askAI.host"
        if let known = ScreensPreferences.current.string(forKey: key) { return known }
        let made = "urn:uuid:" + UUID().uuidString.lowercased()
        ScreensPreferences.current.set(made, forKey: key)
        return made
    }

    // MARK: Signing in

    /// Opens OpenAI's page and waits for the browser to come back, for up to ten minutes.
    func signIn() async throws {
        cancel()
        isWaiting = true
        defer { cancel() }
        let state = Self.secret(), nonce = Self.secret(), verifier = Self.secret()
        let known = saved?.clientID
        let (listener, port) = try await listen()
        self.listener = listener
        let back = "http://127.0.0.1:\(port)/auth/callback"
        var page = URLComponents(string: site + "/api/accounts/authorize")!
        var fields = ["client_id": known ?? "dynamic_agent_client", "ext_agent_host_id": host, "response_type": "code", "redirect_uri": back,
                      "scope": "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct", "resource": "https://api.openai.com/v1",
                      "state": state, "nonce": nonce, "code_challenge": Self.base64(Data(SHA256.hash(data: Data(verifier.utf8)))), "code_challenge_method": "S256"]
        if known == nil { fields["agent_name_hint"] = "ChurchPolished Screens" } else { fields["login_hint"] = saved?.email }
        page.queryItems = fields.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        page.percentEncodedQuery = page.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        let answer = try await answer(on: listener, state: state) { self.open(page.url!) }
        if answer["error"] != nil { throw StudioError(answer["error"] == "access_denied" ? "ChatGPT sign-in was cancelled." : "ChatGPT couldn't sign you in. Try again.") }
        guard let code = answer["code"], let client = answer["client_id"] ?? known, known == nil || client == known else { throw StudioError("ChatGPT sent back an answer that didn't match. Try again.") }
        let tokens = try await tokens(["grant_type": "authorization_code", "client_id": client, "code": code, "code_verifier": verifier, "redirect_uri": back, "resource": "https://api.openai.com/v1"])
        let scopes = (tokens["scope"] as? String ?? answer["scope"] ?? "").split(separator: " ")
        guard scopes.contains("chatgpt.tokens.use.direct") else { throw StudioError("Your ChatGPT plan wasn't shared with Screens. Sign in again and allow it to use your plan.") }
        guard let access = tokens["access_token"] as? String, let refresh = tokens["refresh_token"] as? String,
              let identity = Self.claims(tokens["id_token"] as? String), identity["iss"] as? String == site, identity["nonce"] as? String == nonce,
              (identity["aud"] as? String).map({ [$0] }) ?? (identity["aud"] as? [String]) ?? [] == [client],
              (identity["exp"] as? NSNumber)?.doubleValue ?? 0 > Date().timeIntervalSince1970, let person = identity["sub"] as? String else {
            throw StudioError("ChatGPT sent back an answer that didn't match. Try again.")
        }
        keep(Saved(clientID: client, access: access, refresh: refresh, expires: Self.end(tokens), person: person, email: identity["email"] as? String))
        showsNotice = true
    }

    func cancel() {
        listener?.cancel()
        listener = nil
        waiting?.resume(throwing: CancellationError())
        waiting = nil
        isWaiting = false
        #if os(iOS)
        session?.cancel()
        session = nil
        #endif
    }

    private func open(_ url: URL) {
        #if os(iOS)
        // Leaving for Safari would stop Screens before the answer comes back, so the page opens over it.
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: nil) { [weak self] _, _ in Task { @MainActor in if self?.waiting != nil { self?.cancel() } } }
        session.presentationContextProvider = self
        self.session = session
        session.start()
        #else
        CloudAccount.open(url)
        #endif
    }

    // MARK: The browser coming back

    private var waiting: CheckedContinuation<[String: String], Error>?

    /// Listens on this computer only. Nothing else on the network can reach it.
    private func listen() async throws -> (NWListener, UInt16) {
        for port in [UInt16(1455), 1457, 1461] {
            let options = NWParameters.tcp
            options.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
            guard let listener = try? NWListener(using: options) else { continue }
            listener.newConnectionHandler = { $0.cancel() }
            let ready = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                var said = false
                listener.stateUpdateHandler = { state in
                    guard !said else { return }
                    switch state {
                    case .ready: said = true; continuation.resume(returning: true)
                    case .failed, .cancelled, .waiting: said = true; continuation.resume(returning: false)
                    default: break
                    }
                }
                listener.start(queue: .main)
            }
            if ready { return (listener, port) }
            listener.cancel()
        }
        throw StudioError("Another app is using the way back from the browser. Close other apps that sign in with ChatGPT and try again.")
    }

    private func answer(on listener: NWListener, state: String, then begin: () -> Void) async throws -> [String: String] {
        let limit = Task { [weak self] in
            try await Task.sleep(for: .seconds(600))
            self?.cancel()
        }
        defer { limit.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            waiting = continuation
            listener.newConnectionHandler = { connection in
                connection.start(queue: .main)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
                    let line = data.flatMap { String(decoding: $0, as: UTF8.self).components(separatedBy: "\r\n").first } ?? ""
                    let path = line.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                    let parts = URLComponents(string: "http://127.0.0.1" + path)
                    let fields = Dictionary((parts?.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { first, _ in first }
                    let ours = parts?.path == "/auth/callback" && fields["state"] == state
                    let words = !ours ? "Nothing here." : fields["error"] == nil ? "You can close this page and go back to Screens." : "Sign-in was cancelled. You can close this page."
                    let page = "<!doctype html><meta charset=utf-8><title>Screens</title><body style='font:18px -apple-system;background:#111;color:#eee;display:grid;place-items:center;height:90vh'>\(words)"
                    let head = "HTTP/1.1 \(ours ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data((head + page).utf8), completion: .contentProcessed { _ in
                        connection.cancel()
                        guard ours else { return }
                        Task { @MainActor [weak self] in
                            self?.waiting?.resume(returning: fields)
                            self?.waiting = nil
                        }
                    })
                }
            }
            begin()
        }
    }

    // MARK: Passes

    /// A pass that works now. It lasts an hour and is renewed once, however many requests want it.
    func pass() async throws -> String {
        guard let saved else { throw StudioError("Sign in to ChatGPT first.") }
        if saved.expires.timeIntervalSinceNow > 60 { return saved.access }
        if let refreshing { return try await refreshing.value }
        let task = Task { () throws -> String in
            do {
                let tokens = try await self.tokens(["grant_type": "refresh_token", "client_id": saved.clientID, "refresh_token": saved.refresh, "resource": "https://api.openai.com/v1"])
                guard let access = tokens["access_token"] as? String else { throw StudioError("ChatGPT couldn't be reached. Try again.") }
                var next = saved
                next.access = access
                next.refresh = tokens["refresh_token"] as? String ?? saved.refresh
                next.expires = Self.end(tokens)
                self.keep(next)
                return access
            } catch is SignInEnded {
                self.keep(nil)
                throw StudioError("Your ChatGPT sign-in ended. Sign in again in Settings › AI.")
            }
        }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    func signOut() {
        guard let saved else { return }
        keep(nil)
        // OpenAI is told as well. Screens has already forgotten it either way.
        Task {
            guard let (data, _) = try? await URLSession.shared.data(from: URL(string: site + "/.well-known/openid-configuration")!),
                  let address = (try? JSONSerialization.jsonObject(with: data) as? JSONRecord)?["revocation_endpoint"] as? String,
                  let url = URL(string: address), url.scheme == "https", url.host?.hasSuffix("openai.com") == true else { return }
            _ = try? await URLSession.shared.data(for: Self.form(url, ["token": saved.refresh, "token_type_hint": "refresh_token", "client_id": saved.clientID]))
        }
    }

    private struct SignInEnded: Error {}

    private func tokens(_ fields: [String: String]) async throws -> JSONRecord {
        let request = Self.form(URL(string: site + "/api/accounts/oauth/token")!, fields)
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch { throw StudioError("ChatGPT couldn't be reached. Check the internet connection.") }
        let json = try? JSONSerialization.jsonObject(with: data) as? JSONRecord
        if (response as? HTTPURLResponse)?.statusCode == 200, let json { return json }
        let code = json?["error"] as? String ?? (json?["error"] as? JSONRecord)?["code"] as? String ?? ""
        if ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused"].contains(code) { throw SignInEnded() }
        throw StudioError("ChatGPT couldn't finish signing in. Try again.")
    }

    private static func form(_ url: URL, _ fields: [String: String]) -> URLRequest {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(fields.map { $0.key + "=" + ($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") }.joined(separator: "&").utf8)
        return request
    }

    private static func end(_ tokens: JSONRecord) -> Date { Date().addingTimeInterval((tokens["expires_in"] as? NSNumber)?.doubleValue ?? 3600) }
    private static func base64(_ data: Data) -> String { data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    private static func secret() -> String { base64(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })) }

    /// Who signed in. It comes straight from OpenAI over a secure connection, which OpenID accepts in place of checking its signature.
    private static func claims(_ token: String?) -> JSONRecord? {
        guard let part = token?.split(separator: ".").dropFirst().first else { return nil }
        var text = part.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        return Data(base64Encoded: text).flatMap { try? JSONSerialization.jsonObject(with: $0) as? JSONRecord }
    }
}

#if os(iOS)
extension ChatGPTSignIn: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }
}
#endif
