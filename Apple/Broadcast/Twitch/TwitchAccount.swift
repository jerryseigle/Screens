import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The Twitch channel Screens streams to. The person approves Screens on Twitch's own page, so Screens never sees a
/// password, and then it gets the stream key and sets the title itself.
///
/// Screens is registered with Twitch as an app that can't hold a secret. It asks Twitch for a code, opens the page that
/// approves it, and waits for the answer, so only the public client ID is in the build.
@MainActor
final class TwitchAccount: ObservableObject {
    static let shared = TwitchAccount()
    nonisolated static let scopes = "channel:read:stream_key channel:manage:broadcast"
    /// The public client ID Twitch gave Screens, set when the app is built (SCREENS_TWITCH_CLIENT_ID).
    nonisolated static let bundledClientID = Bundle.main.object(forInfoDictionaryKey: "ScreensTwitchClientID") as? String ?? ""
    static let titleLimit = 140

    struct Channel: Codable, Equatable {
        var id: String
        var name: String
        var login: String
    }

    @Published private(set) var channel: Channel?
    @Published private(set) var signingIn = false
    /// Twitch no longer accepts the saved sign-in, so the person signs in again.
    @Published private(set) var expired = false
    /// Why the last sign-in or sign-out from Settings failed, until the operator presses OK.
    @Published private(set) var problem: String?

    let clientID: String
    private let session: URLSession
    private let identity: URL
    private let address: URL
    private let defaults: UserDefaults
    /// Opens the page that approves Screens. Checks answer it themselves.
    var open: (URL) -> Void = { url in
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }
    private static let tokenAccount = "twitch-refresh-token"
    private static let channelKey = "broadcast.twitch.channel"
    private var access: (token: String, until: Date)?
    private var refreshing: Task<String, Error>?
    private var waiting: Task<Token?, Error>?

    init(clientID: String = TwitchAccount.bundledClientID, identity: URL = URL(string: "https://id.twitch.tv/oauth2")!,
         address: URL = URL(string: "https://api.twitch.tv/helix")!, session: URLSession = URLSession(configuration: .ephemeral),
         defaults: UserDefaults = ScreensPreferences.current) {
        self.clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.identity = identity
        self.address = address
        self.session = session
        self.defaults = defaults
        channel = defaults.data(forKey: Self.channelKey).flatMap { try? JSONDecoder().decode(Channel.self, from: $0) }
    }

    var available: Bool { !clientID.isEmpty }
    var signedIn: Bool { channel != nil && !expired }
    func dismissProblem() { problem = nil }
    func report(_ error: Error) { problem = error.localizedDescription }

    // MARK: Signing in

    private struct Invitation: Decodable {
        var device_code: String
        var expires_in: Double
        var interval: Double
        var verification_uri: String
    }
    private struct Token: Decodable {
        var access_token: String
        var expires_in: Double
        var refresh_token: String?
    }
    private struct Refusal: Decodable { var message: String? }

    /// Opens Twitch's page and waits for the person to approve it. Returns false when they cancelled.
    func signIn() async throws -> Bool {
        guard available else { throw StudioError("Twitch sign-in isn't set up in this copy of Screens yet. Add Twitch with its stream key for now.") }
        guard !signingIn else { throw StudioError("Finish signing in with the page already open in your browser.") }
        signingIn = true
        defer { signingIn = false; waiting = nil }
        let (data, code) = try await post("device", ["client_id": clientID, "scopes": Self.scopes])
        guard code == 200, let invitation = try? JSONDecoder().decode(Invitation.self, from: data), let page = URL(string: invitation.verification_uri),
              page.scheme == "https", page.host == "twitch.tv" || page.host?.hasSuffix(".twitch.tv") == true
        else { throw StudioError("Twitch couldn't start the sign-in. Try again.") }
        open(page)
        let task = Task { try await approval(of: invitation) }
        waiting = task
        guard let token = try await task.value else { return false }
        guard let refresh = token.refresh_token else { throw StudioError("Twitch did not let Screens stay signed in. Try again.") }
        Keychain.set(Self.tokenAccount, refresh)
        access = (token.access_token, Date().addingTimeInterval(token.expires_in))
        expired = false
        do { remember(try await me()) } catch { forget(); throw error }
        return true
    }

    func cancelSignIn() { waiting?.cancel() }

    private func approval(of invitation: Invitation) async throws -> Token? {
        let end = Date().addingTimeInterval(invitation.expires_in)
        while Date() < end {
            do { try await Task.sleep(for: .seconds(max(1, invitation.interval))) } catch { return nil }
            let (data, code): (Data, Int)
            do {
                (data, code) = try await post("token", ["client_id": clientID, "scopes": Self.scopes, "device_code": invitation.device_code,
                                                        "grant_type": "urn:ietf:params:oauth:grant-type:device_code"])
            } catch {
                if Task.isCancelled { return nil }
                continue
            }
            if code == 200, let token = try? JSONDecoder().decode(Token.self, from: data) { return token }
            let reason = (try? JSONDecoder().decode(Refusal.self, from: data))?.message?.lowercased() ?? ""
            guard reason.contains("pending") || reason.contains("slow") || code >= 500 else { throw StudioError("Twitch did not give Screens access to the channel.") }
        }
        throw StudioError("The Twitch sign-in ran out of time. Try again.")
    }

    /// Takes Screens' access away at Twitch as well as here.
    func signOut() async {
        let token = try? await accessToken()
        forget()
        if let token { _ = try? await post("revoke", ["client_id": clientID, "token": token]) }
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

    // MARK: Requests

    private func accessToken(fresh: Bool = false) async throws -> String {
        if !fresh, let access, access.until.timeIntervalSinceNow > 60 { return access.token }
        if let refreshing { return try await refreshing.value }
        guard !expired, let saved = Keychain.get(Self.tokenAccount) else { throw StudioError("Sign in to Twitch in Settings › Streaming.") }
        let task = Task { () throws -> String in
            let (data, code) = try await post("token", ["client_id": clientID, "refresh_token": saved, "grant_type": "refresh_token"])
            guard code == 200, let token = try? JSONDecoder().decode(Token.self, from: data) else {
                if code == 400 || code == 401 { expired = channel != nil }
                throw StudioError(code == 400 || code == 401 ? "Your Twitch sign-in has ended. Sign in again in Settings › Streaming." : "Twitch didn't answer. Try again.")
            }
            // Each of Twitch's refresh tokens works once, so the next one is saved before anything else happens.
            if let next = token.refresh_token { Keychain.set(Self.tokenAccount, next) }
            access = (token.access_token, Date().addingTimeInterval(token.expires_in))
            return token.access_token
        }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private func post(_ path: String, _ fields: [String: String]) async throws -> (Data, Int) {
        var request = URLRequest(url: identity.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = YouTubeAccount.form(fields)
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch { throw StudioError("Screens couldn't reach Twitch. Check the internet connection and try again.") }
    }

    private struct List<Item: Decodable>: Decodable { var data: [Item] }
    private struct User: Decodable { var id: String; var login: String; var display_name: String }
    private struct Key: Decodable { var stream_key: String }

    private func send(_ method: String, _ path: String, _ query: [String: String] = [:], body: JSONRecord? = nil) async throws -> Data {
        var parts = URLComponents(url: address.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: parts.url!)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue(clientID, forHTTPHeaderField: "Client-Id")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        for attempt in 0...1 {
            request.setValue("Bearer " + (try await accessToken(fresh: attempt > 0)), forHTTPHeaderField: "Authorization")
            let (data, response): (Data, URLResponse)
            do { (data, response) = try await session.data(for: request) }
            catch { throw StudioError("Screens couldn't reach Twitch. Check the internet connection and try again.") }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401, attempt == 0 { continue }
            if code == 403 { throw StudioError("Twitch isn't letting this channel stream. Turn on two-factor authentication in Twitch's security settings and try again.") }
            guard (200..<300).contains(code) else { throw StudioError("Twitch couldn't do that. Try again.") }
            return data
        }
        throw StudioError("Twitch didn't accept the sign-in. Sign in again in Settings › Streaming.")
    }

    private func me() async throws -> Channel {
        guard let user = try? JSONDecoder().decode(List<User>.self, from: try await send("GET", "users")).data.first else { throw StudioError("Twitch didn't say which channel this is. Try again.") }
        return Channel(id: user.id, name: user.display_name, login: user.login)
    }

    /// Where the picture goes. Twitch's own address sends it to the closest server.
    func target(for destination: StreamDestinations.Destination) async throws -> StreamConnection.Target {
        guard signedIn, let channel else { throw StudioError("Sign in to Twitch in Settings › Streaming, or turn Twitch off.") }
        guard let key = try? JSONDecoder().decode(List<Key>.self, from: try await send("GET", "streams/key", ["broadcaster_id": channel.id])).data.first?.stream_key else {
            throw StudioError("Twitch didn't say where to send the stream. Try again.")
        }
        return .init(destinationID: destination.id, server: destination.service.server, key: key, maxKbps: destination.service.maxKbps)
    }

    func setTitle(_ title: String) async throws {
        guard let channel, !title.isEmpty else { return }
        _ = try await send("PATCH", "channels", ["broadcaster_id": channel.id], body: ["title": String(title.prefix(Self.titleLimit))])
    }

    // MARK: Commands

    func register(in store: StudioStore, broadcast: BroadcastCoordinator) {
        let none = CommandField.structure([])
        let status = CommandField.structure([
            CommandField("available", "boolean", "This copy of Screens can sign in to Twitch."), CommandField("signed_in", "boolean", "A channel is signed in."),
            CommandField("sign_in_ended", "boolean", "Twitch no longer accepts the sign-in, so someone signs in again."), CommandField("signing_in", "boolean", "Screens is waiting for the page in the browser."),
            CommandField("channel", "string", "The channel's name, or empty."), CommandField("problem", "string", "Why signing in or out failed, while its alert is open (dismiss_twitch_problem), or empty.")
        ])
        func record() -> JSONRecord {
            ["available": available, "signed_in": signedIn, "sign_in_ended": expired, "signing_in": signingIn, "channel": channel?.name ?? "", "problem": problem ?? ""]
        }
        store.registerNativeTool(name: "get_twitch_status", description: "Read the Twitch sign-in in Settings › Streaming.", inputs: none, outputSchema: status, readOnly: true) { _ in record() }
        store.registerNativeAsyncTool(name: "sign_in_twitch", description: "Open Twitch's page in the operator's browser to connect a channel, as Sign In does in Settings › Streaming. The operator approves it there, and Screens then gets the stream key itself and sets the title.",
                                      inputs: none, outputSchema: status) { [self] _ in
            if try await signIn() { StreamDestinations.shared.addSignedIn(.twitch) }
            return record()
        }
        store.registerNativeTool(name: "cancel_twitch_sign_in", description: "Stop waiting for the Twitch page that is open.", inputs: none, outputSchema: PresentationCommands.ack) { [self] _ in
            cancelSignIn()
            return ["ok": true]
        }
        store.registerNativeTool(name: "dismiss_twitch_problem", description: "Close the Couldn't sign in alert about Twitch in Settings › Streaming, as its OK does.", inputs: none, outputSchema: PresentationCommands.ack) { [self] _ in
            dismissProblem()
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "sign_out_twitch", description: "Sign this computer out of Twitch, take away Screens' access and stop streaming there.", inputs: none, outputSchema: PresentationCommands.ack) { [self] _ in
            guard !broadcast.streaming else { throw StudioError("End the stream before signing out.") }
            await signOut()
            StreamDestinations.shared.removeSignedIn(.twitch)
            return ["ok": true]
        }
    }
}
