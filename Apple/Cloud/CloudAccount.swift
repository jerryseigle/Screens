import CryptoKit
import Foundation
#if os(iOS)
import UIKit
#endif
#if os(macOS)
import AppKit
#endif

/// A problem reaching Screens Cloud or an answer it gave, with words to show.
enum CloudError: LocalizedError, Equatable {
    case unreachable
    case signedOut
    case storageFull(String)
    case refused(Int, String)
    /// Screens Cloud needs a newer Screens for this one feature. Everything else keeps working.
    case updateNeeded(String)

    var errorDescription: String? {
        switch self {
        case .unreachable: "Screens Cloud can't be reached. Check the internet connection and try again."
        case .signedOut: "This Mac is signed out of Screens Cloud. Sign in from Settings › Cloud."
        case .storageFull(let message), .refused(_, let message), .updateNeeded(let message): message
        }
    }
}

/// What this computer remembers about its Screens Cloud account, in the app's preferences. The pass that proves it is
/// signed in is in the Keychain.
struct CloudAccountSettings: Codable, Equatable {
    var churchID: String?
    var churchName = ""
    var personName = ""
    var personEmail = ""
    var role = ""
    /// Outputs remember the screen they belong on as computer ID / screen key, so this never changes.
    var computerID = UUID().uuidString
    var computerName = CloudAccountSettings.defaultComputerName
    /// Let others run this Mac, in Settings › Remote Control: from Screens on another Mac, or from Screens Web.
    var remoteControl = false
    /// Show them this Mac's cameras too. Optional, so accounts saved before it was added still open.
    var liveVideo: Bool?
    var remoteVideo: Bool { liveVideo ?? false }
    var syncPaused = false

    static var defaultComputerName: String {
        #if os(macOS)
        Host.current().localizedName ?? "Mac"
        #else
        UIDevice.current.name
        #endif
    }
}

/// This computer's Screens Cloud account: signing in through the browser, who is signed in, the space used, and every
/// request to the cloud. People, computers, storage and billing are managed on the website.
///
/// Signing in happens in the person's own browser, so Screens never sees a password. Screens makes a secret and opens
/// the website with the secret's hash. The website sends back a code that works once, and only with that secret.
@MainActor
final class CloudAccount: ObservableObject {
    static let shared = CloudAccount()

    @Published private(set) var settings: CloudAccountSettings {
        didSet { if settings != oldValue { save() } }
    }
    @Published private(set) var usedBytes: Int64 = 0
    @Published private(set) var limitBytes: Int64 = 0
    /// The browser is open on the sign-in page and Screens is waiting for it.
    @Published private(set) var signingIn = false
    /// An organization the person signed in here belongs to, for Switch Organization.
    struct Organization: Identifiable, Equatable { let id: String; let name: String; let role: String; let current: Bool }
    /// The organizations the person signed in here is in, read when Switch Organization opens.
    @Published private(set) var organizations: [Organization] = []
    /// The organization being switched to, while it happens.
    @Published private(set) var switchingTo: String?
    /// The last problem from something a person started, shown as an alert in Settings › Cloud until it is dismissed.
    @Published private(set) var problem: (title: String, message: String)?

    private static let settingsKey = "screens.cloud.account"
    private var attempt: (verifier: String, state: String, page: URL)?
    /// Read from the Keychain once per launch: views ask often, and each read can make macOS ask for the login password.
    private lazy var pass: String? = settings.churchID == nil ? nil : Keychain.get(Self.passKey)

    /// The cloud this build of Screens uses. A development build can use a copy running on the same Mac instead.
    static let address: String = {
        #if DEBUG
        if let test = UserDefaults.standard.string(forKey: "screens.cloud.test_address"), ["localhost", "127.0.0.1"].contains(URL(string: test)?.host) { return test }
        #endif
        return Bundle.main.object(forInfoDictionaryKey: "ScreensCloudAddress") as? String ?? ""
    }()
    /// Each address has its own pass, so one is never sent anywhere else.
    private static var passKey: String { "cloud.pass." + (URL(string: address)?.host ?? "") }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.settingsKey), let saved = try? JSONDecoder().decode(CloudAccountSettings.self, from: data) {
            settings = saved
            // Older versions kept an account whose sign-in had ended; a Mac is now either signed in or signed out.
            if let record = try? JSONSerialization.jsonObject(with: data) as? JSONRecord, record["signInEnded"] as? Bool == true {
                Keychain.set(Self.passKey, nil)
                settings.churchID = nil; settings.churchName = ""; settings.personName = ""; settings.personEmail = ""; settings.role = ""
                save()
            }
        } else {
            // Saved now, because outputs remember their screen by this computer's ID from the first launch on.
            settings = CloudAccountSettings()
            save()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: Self.settingsKey) }
    }

    var isSignedIn: Bool { settings.churchID != nil && !(pass ?? "").isEmpty }
    /// Media is close to filling the plan, or a file was refused because it is full. Settings › Cloud then offers more.
    var storageRunningLow: Bool { CloudMedia.shared.storageFull || limitBytes > 0 && Double(usedBytes) >= Double(limitBytes) * 0.8 }
    /// The church whose workspaces this computer can open now.
    var church: String? { isSignedIn ? settings.churchID : nil }
    var isOwner: Bool { settings.role == "owner" }

    func update(_ change: (inout CloudAccountSettings) -> Void) { change(&settings) }

    func report(_ error: Error, title: String) { problem = (title, error.localizedDescription) }
    func dismissProblem() { problem = nil }

    func start(store: StudioStore) {
        ComputerSetups.thisComputer = settings.computerID
        WorkspaceSync.shared.noteDevices()
        Workspaces.shared.start(store: store)
        WorkspaceSync.shared.start(store: store)
        KnownScreens.shared.start(store: store)
        MacVisitors.shared.start(store: store)
        OtherMac.shared.start(store: store)
        OtherMacVideo.shared.start()
        MacDisplays.shared.start(store: store)
        CloudMedia.shared.start(store: store)
        WorkspaceSync.shared.open(Workspaces.shared.open)
        guard isSignedIn else { return }
        Task {
            try? await refresh()
            try? await Workspaces.shared.refresh()
            KnownScreens.shared.report()
        }
    }

    // MARK: Signing in and out

    /// The address scheme that opens this app. The website is told it, because copies under an earlier name use another.
    private static let scheme = "com.churchpolished.screens"

    func signIn(creatingAccount: Bool) throws {
        let verifier = Self.secret(), state = Self.secret()
        let challenge = SHA256.hash(data: Data(verifier.utf8)).map { String(format: "%02x", $0) }.joined()
        var page = URLComponents(string: Self.address + "/connect")
        page?.queryItems = [.init(name: "challenge", value: challenge), .init(name: "state", value: state), .init(name: "name", value: settings.computerName), .init(name: "app", value: Self.scheme)]
            + (creatingAccount ? [.init(name: "new", value: "1")] : [])
        guard let url = page?.url, url.host != nil else { throw StudioError("This copy of Screens has no cloud address. Download Screens again from churchpolished.com.") }
        attempt = (verifier, state, url)
        signingIn = true
        Self.open(url)
    }

    func cancelSignIn() {
        attempt = nil
        signingIn = false
    }

    /// Whether an address opened by the browser belongs to signing in, which this then finishes.
    func finishSignIn(_ url: URL) -> Bool {
        guard url.scheme == Self.scheme, url.host == "signed-in" else { return false }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        // Only an answer to the sign-in this computer started counts. Anything else could be someone else's account.
        guard let attempt, items.first(where: { $0.name == "state" })?.value == attempt.state, let code = items.first(where: { $0.name == "code" })?.value else {
            report(StudioError("That sign-in had ended. Press Sign In to start again."), title: "Couldn't sign in")
            return true
        }
        self.attempt = nil
        Task {
            defer { signingIn = false }
            do {
                let answer = try await send("POST", "app/sign-in", body: ["code": code, "verifier": attempt.verifier, "computer_id": settings.computerID, "computer_name": settings.computerName], pass: nil)
                guard let pass = (answer as? JSONRecord)?["pass"] as? String else { throw CloudError.unreachable }
                // Who it is comes before the pass is kept, so a half-finished sign-in leaves nothing behind.
                let account = try await send("GET", "account", body: nil, pass: pass) as? JSONRecord ?? [:]
                Keychain.set(Self.passKey, pass)
                self.pass = pass
                take(account)
                // The Bibles list fills in by itself, because it may be where Sign In was pressed.
                BibleLibrary.shared.refreshQuietly()
                try await Workspaces.shared.signedIn()
                KnownScreens.shared.report()
            } catch { report(error, title: "Couldn't sign in") }
        }
        return true
    }

    // MARK: Switching organizations

    /// Reads every organization the person signed in here belongs to.
    func loadOrganizations() async throws -> [Organization] {
        guard isSignedIn else { throw StudioError("Sign in to Screens Cloud first.") }
        let rows = try await call("GET", "app/organizations") as? [JSONRecord] ?? []
        organizations = rows.compactMap { row in
            guard let id = row["id"] as? String, let name = row["name"] as? String else { return nil }
            return Organization(id: id, name: name, role: row["role"] as? String ?? "editor", current: row["current"] as? Bool == true)
        }
        return organizations
    }

    /// Moves this Mac into another organization the same person is in, with no trip to the website. The last edits go
    /// out first and This Mac opens, as signing out does; the old organization's Bibles leave this Mac, and Screens Cloud
    /// frees their places. What is live on each display stays live.
    func switchOrganization(to id: String) async throws {
        guard isSignedIn else { throw StudioError("Sign in to Screens Cloud first.") }
        guard id != settings.churchID else { throw StudioError("This Mac is already in that organization.") }
        switchingTo = id
        defer { switchingTo = nil }
        try await Workspaces.shared.leaveCloud()
        let answer = try await call("POST", "app/switch", body: ["church_id": id])
        guard let pass = (answer as? JSONRecord)?["pass"] as? String else { throw CloudError.unreachable }
        let account = try await send("GET", "account", body: nil, pass: pass) as? JSONRecord ?? [:]
        WorkspaceSync.shared.close()
        CloudMedia.shared.forget()
        KnownScreens.shared.forgetAll()
        BibleLibrary.shared.forgetAll()
        Keychain.set(Self.passKey, pass)
        self.pass = pass
        take(account)
        organizations = organizations.map { Organization(id: $0.id, name: $0.name, role: $0.role, current: $0.id == id) }
        try await Workspaces.shared.signedIn()
        KnownScreens.shared.report()
        BibleLibrary.shared.refreshQuietly()
    }

    /// Sends the last edits, goes back to This Mac and forgets the account. Copies of cloud workspaces stay on this
    /// computer, out of sight, so edits that couldn't be sent go out after signing in again.
    func signOut() async throws {
        try await Workspaces.shared.leaveCloud()
        _ = try? await call("DELETE", "computers/\(settings.computerID)")
        forgetSignIn()
    }

    /// Screens Cloud no longer accepts this Mac: someone signed it out on the website or removed the person. It signs
    /// out here too, so a Mac is only ever signed in or signed out. Edits not sent yet stay in the workspace's copy on
    /// this Mac and go out after signing in again. What is live on each display stays live.
    private func signedOutElsewhere() async {
        guard isSignedIn else { return }
        try? await Workspaces.shared.leaveCloud()
        forgetSignIn()
    }

    /// Forgets the pass and the account, and what belonged to the organization on this Mac.
    private func forgetSignIn() {
        WorkspaceSync.shared.close()
        Keychain.set(Self.passKey, nil)
        pass = nil
        update {
            $0.churchID = nil
            $0.churchName = ""
            $0.personName = ""
            $0.personEmail = ""
            $0.role = ""
        }
        usedBytes = 0
        CloudMedia.shared.forget()
        KnownScreens.shared.forgetAll()
        organizations = []
        // The organization's Bibles leave this Mac with it. Signing the computer out above freed their places.
        BibleLibrary.shared.forgetAll()
    }

    /// Reads who is signed in, the church's name and the space used.
    func refresh() async throws {
        take(try await call("GET", "account") as? JSONRecord ?? [:])
    }

    private func take(_ record: JSONRecord) {
        guard let church = record["church"] as? JSONRecord, let person = record["person"] as? JSONRecord else { return }
        settings.churchID = church["id"] as? String
        settings.churchName = church["name"] as? String ?? ""
        settings.personEmail = person["email"] as? String ?? ""
        settings.personName = person["name"] as? String ?? settings.personEmail
        settings.role = person["role"] as? String ?? ""
        if let name = (record["computer"] as? JSONRecord)?["name"] as? String { settings.computerName = name }
        take(storage: record["storage"])
    }

    func take(storage: Any?) {
        guard let storage = storage as? JSONRecord else { return }
        let before = limitBytes
        defer {
            // After an upgrade, media that didn't fit goes up without anyone asking.
            if before > 0, limitBytes > before, CloudMedia.shared.storageFull { CloudMedia.shared.requestSync() }
        }
        usedBytes = (storage["used_bytes"] as? NSNumber)?.int64Value ?? 0
        limitBytes = (storage["limit_bytes"] as? NSNumber)?.int64Value ?? 0
    }

    func renameComputer(_ name: String) async throws {
        try StudioValidation.name(name, "Computer name")
        if isSignedIn { _ = try await call("PATCH", "computers/\(settings.computerID)", body: ["name": name]) }
        settings.computerName = name
    }

    // MARK: The website

    /// The website's pages that Screens opens. Screens Web opens on the workspace open here.
    enum Page: String, CaseIterable { case account = "workspaces", people, computers, ai, storage, billing, web }

    @discardableResult
    func openWebsite(_ page: Page) throws -> String {
        let place = page == .web && Workspaces.shared.open.isCloud ? "web#\(Workspaces.shared.open.id)" : page.rawValue
        guard let url = URL(string: "\(Self.address)/\(place)") else { throw CloudError.unreachable }
        Self.open(url)
        return url.absoluteString
    }

    /// Opens a page in the person's own browser. The sign-in check takes the browser's place.
    static var open: (URL) -> Void = { url in
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }

    private static func secret() -> String {
        (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
    }

    // MARK: Requests

    /// Asks the cloud for something as this computer.
    func call(_ method: String, _ path: String, body: JSONRecord? = nil, timeout: TimeInterval = 30) async throws -> Any {
        guard let pass, isSignedIn else { throw CloudError.signedOut }
        return try await send(method, path, body: body, pass: pass, timeout: timeout)
    }

    /// A request as this computer, for media, which sends and receives files.
    func request(_ method: String, _ path: String, headers: [String: String] = [:], timeout: TimeInterval = 300) throws -> URLRequest {
        guard let pass, isSignedIn else { throw CloudError.signedOut }
        return try Self.request(method, path, headers: headers, timeout: timeout, pass: pass)
    }

    static let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    private static func request(_ method: String, _ path: String, headers: [String: String], timeout: TimeInterval, pass: String?) throws -> URLRequest {
        guard let url = URL(string: "\(address)/api/v1/\(path)") else { throw CloudError.unreachable }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        if let pass { request.setValue("Bearer \(pass)", forHTTPHeaderField: "authorization") }
        // Screens Cloud keeps every released version working, and this tells it which one is asking, so a feature
        // that needs a newer Screens can say so instead of failing.
        request.setValue(appVersion, forHTTPHeaderField: "screens-version")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }

    private func send(_ method: String, _ path: String, body: JSONRecord?, pass: String?, timeout: TimeInterval = 30) async throws -> Any {
        var request = try Self.request(method, path, headers: ["content-type": "application/json"], timeout: timeout, pass: pass)
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch { throw CloudError.unreachable }
        return try read(data, response, to: request)
    }

    /// Turns an answer into its value, or into the problem it describes.
    func read(_ data: Data, _ response: URLResponse, to request: URLRequest) throws -> Any {
        let value = (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(status) { return value }
        let message = (value as? JSONRecord)?["error"] as? String
        switch status {
        case 401:
            // An answer to a request from before signing in again says nothing about the new pass.
            if let pass, request.value(forHTTPHeaderField: "authorization") == "Bearer \(pass)" { Task { await signedOutElsewhere() } }
            throw CloudError.signedOut
        case 507: throw CloudError.storageFull(message ?? "Your cloud storage is full.")
        case 426 where (value as? JSONRecord)?["needs_version"] != nil:
            throw CloudError.updateNeeded(message ?? "Update Screens to use this feature. Everything else keeps working.")
        case 400..<500 where message != nil: throw CloudError.refused(status, message ?? "")
        default: throw CloudError.unreachable
        }
    }

    // MARK: State

    /// Everything Settings › Cloud shows, for get_cloud_status.
    /// The yellow icon beside the workspace menu: signed out while there are workspaces besides This Mac, so a
    /// workspace kept here never looks like it syncs. A Mac that only ever uses This Mac, or has no internet, sees nothing.
    var showsSignedOutWarning: Bool { !isSignedIn && Workspaces.shared.all.count > 1 && InternetConnection.shared.isOnline }

    var statusRecord: JSONRecord {
        let sync = WorkspaceSync.shared, workspaces = Workspaces.shared
        var record: JSONRecord = [
            "signed_in": isSignedIn, "signing_in": signingIn, "signed_out_warning": showsSignedOutWarning,
            "computer_id": settings.computerID, "computer_name": settings.computerName,
            "remote_control": settings.remoteControl, "remote_video": settings.remoteVideo, "visitors": MacVisitors.shared.statusRecord, "website": Self.address,
            "secrets_storage": Keychain.storage,
            "workspace": workspaces.record(workspaces.open),
            "sync_paused": settings.syncPaused, "sync_state": sync.state.rawValue, "pending_changes": sync.pendingCount, "remote_hosts": sync.hosts,
            "media": CloudMedia.shared.statusRecord,
        ]
        if settings.churchID != nil {
            record["church"] = settings.churchName
            record["person"] = settings.personName
            record["email"] = settings.personEmail
            record["role"] = settings.role
            record["used_bytes"] = usedBytes
            record["limit_bytes"] = limitBytes
            record["storage_running_low"] = storageRunningLow
        }
        record["last_synced"] = sync.lastSynced.map { ISO8601DateFormatter().string(from: $0) }
        record["sync_message"] = sync.message
        record["problem_title"] = problem?.title
        record["problem"] = problem?.message
        return record
    }
}

extension ISO8601DateFormatter {
    static let withFractions: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}
