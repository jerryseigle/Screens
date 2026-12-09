import AuthenticationServices
import CryptoKit
import Foundation
#if os(macOS)
import AppKit
#endif

/// The cloud services this version of Screens carries: the Worker bundle in Resources/Cloud, built from Cloud/.
enum CloudServices {
    /// Keep equal to CLOUD_VERSION in Cloud/src/shared.ts.
    static let bundledVersion = 3
    static let scriptName = "screens-cloud"
    /// The R2 bucket for photos and videos, bound to the Worker as MEDIA once the church turns on R2. Keep equal to
    /// MEDIA_BUCKET in Cloud/src/media.ts.
    static let mediaBucket = "screens-media"
    static let compatibilityDate = "2025-09-01"
    /// Durable Object migrations in order. Add a step here, and raise MIGRATION_TAG in Cloud/src/shared.ts, when
    /// the Worker gains or renames a Durable Object class.
    static let migrations: [(tag: String, step: JSONRecord)] = [
        ("v1", ["new_sqlite_classes": ["Directory", "Workspace"]])
    ]

    static var bundle: Data {
        get throws {
            guard let url = Bundle.main.url(forResource: "screens-cloud", withExtension: "js") ?? Bundle.main.url(forResource: "screens-cloud", withExtension: "js", subdirectory: "Cloud"),
                  let data = try? Data(contentsOf: url) else {
                throw StudioError("This copy of Screens is missing its cloud services. Install Screens again.")
            }
            return data
        }
    }
}

/// Signs in to the church's Cloudflare account and creates, picks up or updates the cloud services in it. Nothing
/// is run by hand: Screens uploads its Worker through Cloudflare's API, so no Node.js or scripts are needed.
@MainActor
final class CloudflareSetup: NSObject {
    static let shared = CloudflareSetup()
    static let api = "https://api.cloudflare.com/client/v4"
    static let accessKey = "cloudflare.access_token"
    static let refreshKey = "cloudflare.refresh_token"
    static let expiryKey = "cloudflare.access_expiry"
    static let apiTokenKey = "cloudflare.api_token"

    /// The ChurchSimply Screens OAuth client in the ScreenApp Cloudflare account. Its ID comes from the
    /// SCREENS_CLOUDFLARE_CLIENT_ID build setting; the redirect and scopes can be overridden in Config/macOS.plist.
    static var clientID: String { Bundle.main.object(forInfoDictionaryKey: "ScreensCloudflareClientID") as? String ?? "" }
    /// Cloudflare only accepts web redirect addresses, so it returns to a page on churchsimply.com that hands the
    /// code straight back to the app through its own URL scheme, which ASWebAuthenticationSession catches.
    static var redirectURI: String { Bundle.main.object(forInfoDictionaryKey: "ScreensCloudflareRedirectURI") as? String ?? "https://churchsimply.com/cloudflare/authorized/" }
    static let callbackScheme = "com.churchsimply.screens"
    /// Scope IDs as Cloudflare names them: Workers Admin (create and update the service with its Durable Objects,
    /// secret and address), Account Settings Read (list the accounts to choose from) and Workers R2 Storage Write
    /// (make the media bucket; optional on Cloudflare's consent screen, so a church can decline it). Workers Editor
    /// (workers-scripts.edit) is not enough: Cloudflare refuses to create a new Worker with it, and the dashboard no
    /// longer offers Workers Scripts Write to OAuth clients. The client in the ScreenApp account lists the same three.
    /// Cloudflare does not let this client ask for offline_access, so a sign-in lasts until its token expires; Set Up
    /// and Update ask to sign in again after that.
    static var scopes: String {
        Bundle.main.object(forInfoDictionaryKey: "ScreensCloudflareScopes") as? String ?? "workers-scripts.admin account-settings.read workers-r2.write"
    }
    static var oauthAvailable: Bool { !clientID.isEmpty }

    private var cloud: ScreensCloud { ScreensCloud.shared }

    // MARK: Signing in

    /// Opens Cloudflare's sign-in page. The church approves Screens there, and Screens keeps the sign-in in the
    /// Keychain. Approving stays the operator's decision on Cloudflare's own page.
    func signInWithOAuth() async throws {
        guard Self.oauthAvailable else {
            throw StudioError("Cloudflare sign-in is not set up in this copy of Screens yet. Use an API token instead.")
        }
        let verifier = Self.randomString()
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        let stateValue = Self.randomString()
        var components = URLComponents(string: "https://dash.cloudflare.com/oauth2/auth")!
        components.queryItems = [
            .init(name: "response_type", value: "code"), .init(name: "client_id", value: Self.clientID),
            .init(name: "redirect_uri", value: Self.redirectURI), .init(name: "scope", value: Self.scopes),
            .init(name: "state", value: stateValue), .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
        ]
        let scheme = Self.callbackScheme
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: components.url!, callbackURLScheme: scheme) { url, error in
                if let url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: StudioError((error as? ASWebAuthenticationSessionError)?.code == .canceledLogin ? "Sign-in was cancelled." : "Cloudflare sign-in did not finish. Try again.")) }
            }
            session.presentationContextProvider = self
            session.start()
        }
        // Cloudflare form-encodes its answer, so a space arrives as "+", which URLComponents leaves alone.
        let fixed = URL(string: callback.absoluteString.replacingOccurrences(of: "+", with: "%20")) ?? callback
        let query = URLComponents(url: fixed, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        if let error = value("error") { throw StudioError(Self.explain(error: error, description: value("error_description"))) }
        guard value("state") == stateValue, let code = value("code") else {
            throw StudioError("Cloudflare did not finish the sign-in. Try again.")
        }
        try await exchange(["grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirectURI,
                            "client_id": Self.clientID, "code_verifier": verifier])
        cloud.update { $0.signIn = "oauth" }
        try await chooseAccountIfOnlyOne()
    }

    /// Uses an API token the church made in Cloudflare with the Edit Cloudflare Workers template. The token goes
    /// straight to the Keychain and is never shown or returned.
    func signIn(apiToken: String) async throws {
        let token = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw StudioError("Paste the API token from Cloudflare.") }
        Keychain.set(Self.apiTokenKey, token)
        do {
            _ = try await cf("GET", "/accounts")
        } catch {
            Keychain.set(Self.apiTokenKey, nil)
            throw StudioError("Cloudflare did not accept that token. Make one with the Edit Cloudflare Workers template, then paste it here.")
        }
        cloud.update { $0.signIn = "api_token" }
        try await chooseAccountIfOnlyOne()
    }

    /// Forgets the Cloudflare sign-in. The cloud services keep running and this computer stays joined, so signing
    /// in again with the same account picks up the same setup.
    func signOut() {
        for key in [Self.accessKey, Self.refreshKey, Self.expiryKey, Self.apiTokenKey] { Keychain.set(key, nil) }
        cloud.update { $0.signIn = nil; $0.grantedScopes = nil }
        cloud.setupFailedStep = nil
        cloud.servicesInAccount = nil
    }

    private func exchange(_ form: [String: String]) async throws {
        var request = URLRequest(url: URL(string: "https://dash.cloudflare.com/oauth2/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "content-type")
        request.httpBody = form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }.joined(separator: "&").data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        let body = (try? JSONSerialization.jsonObject(with: data)) as? JSONRecord ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200, let access = body["access_token"] as? String else {
            throw StudioError(Self.explain(error: body["error"] as? String ?? "", description: body["error_description"] as? String))
        }
        Keychain.set(Self.accessKey, access)
        if let refresh = body["refresh_token"] as? String { Keychain.set(Self.refreshKey, refresh) }
        if let granted = body["scope"] as? String { cloud.update { $0.grantedScopes = granted } }
        let lifetime = (body["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        Keychain.set(Self.expiryKey, String(Date().addingTimeInterval(lifetime - 60).timeIntervalSince1970))
    }

    /// Turns Cloudflare's OAuth error codes into a plain sentence that says what to do.
    static func explain(error: String, description: String?) -> String {
        switch error {
        case "access_denied": return "The sign-in was not approved in Cloudflare. Choose Sign In to Cloudflare to try again."
        case "invalid_scope": return "Cloudflare would not give Screens the permissions it needs. Update Screens, then sign in again."
        case "invalid_client", "unauthorized_client":
            return "Cloudflare does not recognize this copy of Screens. Use an API token instead, or update Screens."
        case "invalid_grant": return "The Cloudflare sign-in ended. Choose Sign In to Cloudflare to sign in again."
        case "temporarily_unavailable", "server_error": return "Cloudflare is not answering right now. Try again in a few minutes."
        default:
            let detail = description?.trimmingCharacters(in: .whitespaces) ?? ""
            return "Cloudflare did not finish the sign-in" + (detail.isEmpty ? ". Try again." : ": \(detail)")
        }
    }

    private func accessToken() async throws -> String {
        if cloud.settings.signIn == "api_token", let token = Keychain.get(Self.apiTokenKey) { return token }
        guard cloud.settings.signIn == "oauth", let token = Keychain.get(Self.accessKey) else {
            throw StudioError("Sign in to Cloudflare in Settings › Cloud first.")
        }
        if let expiry = Double(Keychain.get(Self.expiryKey) ?? ""), Date().timeIntervalSince1970 > expiry {
            guard let refresh = Keychain.get(Self.refreshKey) else { signOut(); throw StudioError("The Cloudflare sign-in ended. Sign in again.") }
            try await exchange(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": Self.clientID])
            return Keychain.get(Self.accessKey) ?? token
        }
        return token
    }

    // MARK: Cloudflare's API

    @discardableResult
    func cf(_ method: String, _ path: String, json: Any? = nil, multipart: (boundary: String, body: Data)? = nil) async throws -> Any {
        var request = URLRequest(url: URL(string: Self.api + path)!, timeoutInterval: 60)
        request.httpMethod = method
        request.setValue("Bearer \(try await accessToken())", forHTTPHeaderField: "authorization")
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        } else if let multipart {
            request.setValue("multipart/form-data; boundary=\(multipart.boundary)", forHTTPHeaderField: "content-type")
            request.httpBody = multipart.body
        }
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch { throw StudioError("Screens could not reach Cloudflare. Check the internet connection and try again.") }
        let body = (try? JSONSerialization.jsonObject(with: data)) as? JSONRecord ?? [:]
        guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) == true, body["success"] as? Bool != false else {
            let errors = body["errors"] as? [JSONRecord] ?? []
            throw CloudflareError(codes: errors.compactMap { ($0["code"] as? NSNumber)?.intValue },
                                  message: errors.compactMap { $0["message"] as? String }.joined(separator: " "),
                                  status: (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        return body["result"] ?? NSNull()
    }

    func accounts() async throws -> [(id: String, name: String)] {
        (try await cf("GET", "/accounts?per_page=50") as? [JSONRecord] ?? []).compactMap { entry in
            guard let id = entry["id"] as? String else { return nil }
            return (id, entry["name"] as? String ?? id)
        }
    }

    func chooseAccount(_ id: String) async throws {
        guard let account = try await accounts().first(where: { $0.id == id }) else { throw StudioError("Choose an account from list_cloudflare_accounts.") }
        cloud.update { $0.accountID = account.id; $0.accountName = account.name }
    }

    private func chooseAccountIfOnlyOne() async throws {
        let list = try await accounts()
        if let saved = cloud.settings.accountID, list.contains(where: { $0.id == saved }) { return }
        if list.count == 1 { cloud.update { $0.accountID = list[0].id; $0.accountName = list[0].name } }
        else { cloud.update { $0.accountID = nil; $0.accountName = nil } }
    }

    // MARK: Setting up the cloud services

    /// Runs Set Up straight after signing in, when one account is chosen and this computer is not set up yet, so
    /// a church never has to find a second button. With several accounts it waits for the operator to choose.
    func setUpIfReady() async throws {
        guard cloud.settings.accountID != nil, !cloud.isJoined else { return }
        try await setUp()
    }

    /// Checks whether the chosen account already holds the cloud services, for the status in Settings › Cloud.
    func checkSetup() async {
        guard cloud.isSignedInToCloudflare, !cloud.isJoined, let account = cloud.settings.accountID else { return }
        cloud.servicesInAccount = try? await scriptExists(account)
    }

    /// Creates the cloud services in the chosen account, or picks up the ones already there, then joins this computer
    /// as an owner. Safe to run again: it never makes a second copy. Each step is recorded as it starts, so the
    /// checklist shows progress and a failure names the step it stopped at.
    func setUp() async throws {
        guard let account = cloud.settings.accountID else {
            throw StudioError("Choose which Cloudflare account to use. This sign-in can see more than one.")
        }
        var step = CloudSetupStep.account
        func begin(_ next: CloudSetupStep, _ text: String) {
            step = next
            cloud.setupStep = next
            cloud.progress = text
        }
        cloud.setupFailedStep = nil
        defer { cloud.progress = nil; cloud.setupStep = nil }
        do {
            begin(.account, "Checking your Cloudflare account…")
            let exists = try await scriptExists(account)
            cloud.servicesInAccount = exists
            begin(.address, "Getting your cloud address…")
            let subdomain = try await workersSubdomain(account)
            let address = "https://\(CloudServices.scriptName).\(subdomain).workers.dev"
            let setupKey = Self.randomString()
            if exists {
                begin(.services, "Picking up the cloud services already in this account…")
                let running = try? await runningVersion(address)
                if (running?.version ?? 0) < CloudServices.bundledVersion {
                    try await upload(account, newScript: false, fromTag: running?.tag ?? CloudServices.migrations.last?.tag, setupKey: nil)
                }
                try await cf("PUT", "/accounts/\(account)/workers/scripts/\(CloudServices.scriptName)/secrets",
                             json: ["name": "SETUP_KEY", "text": setupKey, "type": "secret_text"])
            } else {
                begin(.services, "Installing the cloud services…")
                try await upload(account, newScript: true, fromTag: nil, setupKey: setupKey)
            }
            cloud.progress = "Turning on the cloud address…"
            try await cf("POST", "/accounts/\(account)/workers/scripts/\(CloudServices.scriptName)/subdomain", json: ["enabled": true, "previews_enabled": false])
            begin(.publish, "This can take a minute the first time.")
            let version = try await waitUntilReachable(address)
            begin(.join, "Connecting this computer…")
            var request = URLRequest(url: URL(string: address + "/api/owners")!, timeoutInterval: 30)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            request.setValue(setupKey, forHTTPHeaderField: "x-setup-key")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["name": cloud.settings.computerName])
            var lastError: Error?
            // A new secret can take a few seconds to reach every Cloudflare location.
            for _ in 0..<10 {
                do {
                    let result = try await ScreensCloud.send(request) as? JSONRecord ?? [:]
                    try cloud.finishJoining(address: address, result: result, owner: true)
                    cloud.update { $0.deployedVersion = version }
                    return
                } catch {
                    lastError = error
                    try await Task.sleep(nanoseconds: 3_000_000_000)
                }
            }
            throw lastError ?? StudioError("The cloud services did not accept this computer. Try Set up again.")
        } catch {
            cloud.setupFailedStep = step
            throw CloudSetupError(step: step, underlying: error)
        }
    }

    /// Uploads the cloud services this version of Screens carries, keeping every workspace, device and setting.
    func updateServices() async throws {
        guard let account = cloud.settings.accountID, let address = cloud.settings.address else {
            throw StudioError("Sign in to Cloudflare and set up the cloud services first.")
        }
        cloud.progress = "Updating the cloud services…"
        defer { cloud.progress = nil }
        let running = try? await runningVersion(address)
        try await upload(account, newScript: false, fromTag: running?.tag ?? CloudServices.migrations.last?.tag, setupKey: nil)
        let version = try await waitUntilReachable(address, atLeast: CloudServices.bundledVersion)
        cloud.update { $0.deployedVersion = version }
    }

    /// Reads which version of the cloud services is running, for get_cloud_status and the update check.
    func refreshDeployedVersion() async {
        guard let address = cloud.settings.address, let running = try? await runningVersion(address) else { return }
        cloud.update { $0.deployedVersion = running.version }
    }

    private func workersSubdomain(_ account: String) async throws -> String {
        do {
            if let name = (try await cf("GET", "/accounts/\(account)/workers/subdomain") as? JSONRecord)?["subdomain"] as? String, !name.isEmpty { return name }
        } catch let error as CloudflareError where error.status == 404 || error.codes.contains(10007) {
            // A new account has no workers.dev address yet. Screens makes one.
        }
        let name = "screens-" + String(Self.randomString().lowercased().filter { $0.isLetter || $0.isNumber }.prefix(8))
        let result = try await cf("PUT", "/accounts/\(account)/workers/subdomain", json: ["subdomain": name]) as? JSONRecord
        return result?["subdomain"] as? String ?? name
    }

    private func scriptExists(_ account: String) async throws -> Bool {
        do {
            try await cf("GET", "/accounts/\(account)/workers/scripts/\(CloudServices.scriptName)/settings")
            return true
        } catch let error as CloudflareError where error.status == 404 || error.codes.contains(10007) {
            return false
        }
    }

    /// Uploads the Worker. An update keeps the setup key and, once media is on, the media bucket; `bindMedia` binds the
    /// bucket explicitly when media is being turned on.
    private func upload(_ account: String, newScript: Bool, fromTag: String?, setupKey: String?, bindMedia: Bool = false) async throws {
        var bindings: [JSONRecord] = [
            ["type": "durable_object_namespace", "name": "DIRECTORY", "class_name": "Directory"],
            ["type": "durable_object_namespace", "name": "WORKSPACE", "class_name": "Workspace"],
        ]
        if let setupKey { bindings.append(["type": "secret_text", "name": "SETUP_KEY", "text": setupKey]) }
        if bindMedia { bindings.append(["type": "r2_bucket", "name": "MEDIA", "bucket_name": CloudServices.mediaBucket]) }
        var metadata: JSONRecord = ["main_module": "screens-cloud.js", "compatibility_date": CloudServices.compatibilityDate, "bindings": bindings]
        if !newScript { metadata["keep_bindings"] = bindMedia ? ["secret_text"] : ["secret_text", "r2_bucket"] }
        let pending = newScript ? CloudServices.migrations : Array(CloudServices.migrations.drop { $0.tag != fromTag }.dropFirst())
        if let last = pending.last {
            var migrations: JSONRecord = ["new_tag": last.tag, "steps": pending.map(\.step)]
            if !newScript, let fromTag { migrations["old_tag"] = fromTag }
            metadata["migrations"] = migrations
        }
        let boundary = "screens-" + UUID().uuidString
        var body = Data()
        func part(_ header: String, _ data: Data) {
            body.append("--\(boundary)\r\n\(header)\r\n\r\n".data(using: .utf8)!)
            body.append(data)
            body.append("\r\n".data(using: .utf8)!)
        }
        part("Content-Disposition: form-data; name=\"metadata\"\r\nContent-Type: application/json", try JSONSerialization.data(withJSONObject: metadata))
        part("Content-Disposition: form-data; name=\"screens-cloud.js\"; filename=\"screens-cloud.js\"\r\nContent-Type: application/javascript+module", try CloudServices.bundle)
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        try await cf("PUT", "/accounts/\(account)/workers/scripts/\(CloudServices.scriptName)", multipart: (boundary, body))
    }

    // MARK: Media storage (Cloudflare R2)

    /// Whether the chosen account can hold the church's photos and videos: R2 off (Cloudflare wants a payment method
    /// first), the sign-in lacking the R2 permission, or ready.
    func checkMediaStorage() async -> CloudMediaStorage {
        guard cloud.isSignedInToCloudflare, let account = cloud.settings.accountID else { return .unknown }
        do {
            _ = try await mediaBucketExists(account)
            return .ready
        } catch let error as CloudflareError where error.codes.contains(10042) {
            return .needsR2
        } catch let error as CloudflareError where error.refused {
            return .needsPermission
        } catch {
            return .unknown
        }
    }

    private func mediaBucketExists(_ account: String) async throws -> Bool {
        let result = try await cf("GET", "/accounts/\(account)/r2/buckets?name_contains=\(CloudServices.mediaBucket)") as? JSONRecord
        let buckets = result?["buckets"] as? [JSONRecord] ?? []
        return buckets.contains { $0["name"] as? String == CloudServices.mediaBucket }
    }

    /// Turns on media sync: makes the church's media bucket in R2 if it isn't there, connects it to the cloud services
    /// and waits until they answer with media on. R2 itself is turned on by the church in Cloudflare, because
    /// Cloudflare asks for a payment method there.
    func turnOnMedia() async throws {
        guard let account = cloud.settings.accountID, let address = cloud.settings.address, cloud.isJoined else {
            throw StudioError("Sign in to Cloudflare and set up the cloud services first.")
        }
        cloud.progress = "Checking Cloudflare R2…"
        defer { cloud.progress = nil }
        let exists: Bool
        do {
            exists = try await mediaBucketExists(account)
        } catch let error as CloudflareError where error.codes.contains(10042) {
            throw StudioError("R2 isn't turned on in your Cloudflare account yet. Choose Open Cloudflare, add R2 (“Add R2 subscription to my account”; Cloudflare asks for a card, but the first 10 GB each month are free), then choose Turn On Media Sync again.")
        } catch let error as CloudflareError where error.refused {
            throw StudioError("Your Cloudflare sign-in doesn't let Screens use R2\(error.quoted). Sign out, sign in again and allow Workers R2 Storage on Cloudflare's page.")
        }
        if !exists {
            cloud.progress = "Making your media storage…"
            do {
                try await cf("POST", "/accounts/\(account)/r2/buckets", json: ["name": CloudServices.mediaBucket])
            } catch let error as CloudflareError where error.codes.contains(10004) {
                // Another computer made it a moment ago.
            }
        }
        cloud.progress = "Connecting media storage to the cloud services…"
        let running = try? await runningVersion(address)
        try await upload(account, newScript: false, fromTag: running?.tag ?? CloudServices.migrations.last?.tag, setupKey: nil, bindMedia: true)
        cloud.progress = "Waiting for Cloudflare to publish the change…"
        for _ in 0..<40 {
            if let info = try? await ScreensCloud.send(URLRequest(url: URL(string: address + "/api/version")!, timeoutInterval: 10)) as? JSONRecord,
               info["media"] as? Bool == true {
                cloud.update { $0.deployedVersion = (info["version"] as? NSNumber)?.intValue ?? CloudServices.bundledVersion }
                return
            }
            try await Task.sleep(nanoseconds: 3_000_000_000)
        }
        throw StudioError("Cloudflare hasn't finished connecting the media storage yet. Wait a minute, then choose Turn On Media Sync again. Nothing is made twice.")
    }

    private func runningVersion(_ address: String) async throws -> (version: Int, tag: String) {
        let result = try await ScreensCloud.send(URLRequest(url: URL(string: address + "/api/version")!, timeoutInterval: 10)) as? JSONRecord ?? [:]
        return ((result["version"] as? NSNumber)?.intValue ?? 0, result["migration_tag"] as? String ?? "")
    }

    private func waitUntilReachable(_ address: String, atLeast version: Int = 1) async throws -> Int {
        for _ in 0..<60 {
            if let running = try? await runningVersion(address), running.version >= version { return running.version }
            try await Task.sleep(nanoseconds: 3_000_000_000)
        }
        throw StudioError("Cloudflare has not finished publishing the cloud services yet. Wait a few minutes, then choose Set up again. Nothing will be made twice.")
    }

    static func randomString() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URL
    }
}

extension CloudflareSetup: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            #if os(macOS)
            NSApp.keyWindow ?? NSApp.windows.first ?? NSWindow()
            #else
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? UIWindow()
            #endif
        }
    }
}

/// A setup that stopped, with the step it stopped at, so the alert can say exactly what Screens was doing and what
/// Cloudflare answered.
struct CloudSetupError: LocalizedError {
    var step: CloudSetupStep
    var underlying: Error
    var errorDescription: String? {
        if let refused = underlying as? CloudflareError, refused.refused {
            return "Cloudflare would not let Screens \(step.action)\(refused.quoted). Sign out, sign in again and approve every permission Screens asks for, or use an API token made with the Edit Cloudflare Workers template."
        }
        return "Screens couldn't \(step.action). \(underlying.localizedDescription)"
    }
}

/// An error Cloudflare's API answered with, with its codes so setup can tell "not found" from a real problem.
struct CloudflareError: LocalizedError {
    var codes: [Int]
    var message: String
    var status: Int
    /// Cloudflare refused the request because the sign-in lacks a permission.
    var refused: Bool { status == 403 || codes.contains(10000) }
    /// Cloudflare's own words and error code, as " (Cloudflare said: “…”, error 10000)", or nothing.
    var quoted: String {
        let code = codes.first.map { "error \($0)" } ?? (status > 0 ? "status \(status)" : "")
        let parts = [message.isEmpty ? nil : "Cloudflare said: “\(message)”", code.isEmpty ? nil : code].compactMap { $0 }
        return parts.isEmpty ? "" : " (\(parts.joined(separator: ", ")))"
    }
    var errorDescription: String? {
        if refused { return "Cloudflare did not allow this\(quoted). Sign in again and allow Screens to edit Workers, or use a token made with the Edit Cloudflare Workers template." }
        return message.isEmpty ? "Cloudflare answered with an error (\(status)). Try again in a moment." : "Cloudflare said: \(message)"
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
