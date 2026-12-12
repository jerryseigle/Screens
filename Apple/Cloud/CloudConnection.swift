import Foundation
#if os(macOS)
import AppKit
#endif

/// A named workspace in the church's cloud setup.
struct CloudWorkspace: Identifiable, Equatable, Codable {
    var id: String
    var name: String
}

/// A computer or browser joined to the church's cloud setup.
struct CloudDevice: Identifiable, Equatable {
    var id: String
    var name: String
    var kind: String
    var owner: Bool
    /// An owner lets this computer invite others.
    var canInvite = false
    var lastSeen: String?
}

/// An invite that hasn't been used yet. Each works once.
struct CloudInvite: Identifiable, Equatable {
    var code: String
    var expires: Date
    var madeBy: String
    var id: String { code }
}

/// This computer's part in the church's cloud setup, kept in the app's preferences. Tokens are in the Keychain.
struct CloudSettings: Codable, Equatable {
    /// The address of the church's own cloud services, such as https://screens-cloud.example.workers.dev.
    var address: String?
    var accountID: String?
    var accountName: String?
    /// The Cloudflare account the cloud services at `address` live in, recorded by Set Up. Signing in again can choose
    /// a different account, so Screens checks this before it changes the cloud services.
    var servicesAccountID: String?
    var servicesAccountName: String?
    /// The workspace being moved to a different Cloudflare account, made again there once Set Up finishes. It stays
    /// set if setup stops partway, so signing in again finishes the move.
    var movingWorkspaceName: String?
    var deployedVersion: Int?
    /// How this computer manages the services: "oauth" or "api_token". Nil when signed out of Cloudflare.
    var signIn: String?
    /// The permissions Cloudflare granted at the last sign-in, as it names them, so a refused setup can be explained.
    var grantedScopes: String?
    var computerID = UUID().uuidString
    var computerName = CloudSettings.defaultComputerName
    var deviceID: String?
    /// Joined from a Cloudflare sign-in, so this computer can invite and remove devices.
    var owner = false
    /// The open workspace. Nil means this Mac's own library, which never syncs.
    var workspaceID: String?
    /// The library file the workspace was opened with. A workspace never opens by itself into a different library,
    /// such as one opened from another folder, so it can never replace that library's contents.
    var libraryFile: String?
    var remoteControl = false
    var syncPaused = false
    /// A new setup whose owner hasn't chosen where media is kept. Nothing syncs until then.
    var needsStorage: Bool?
    /// This computer, which joined with an invite, may invite others.
    var canInvite: Bool?

    static var defaultComputerName: String {
        #if os(macOS)
        Host.current().localizedName ?? "Mac"
        #else
        "iPad"
        #endif
    }
}

/// The steps from signing in to a working cloud setup, in order. Settings › Cloud shows them as a checklist with the
/// one running now, and get_cloud_status reports each one's state.
enum CloudSetupStep: String, CaseIterable, Identifiable {
    case signIn = "sign_in", account, address, services, publish, join

    var id: String { rawValue }

    var title: String {
        switch self {
        case .signIn: "Sign in to Cloudflare"
        case .account: "Check your Cloudflare account"
        case .address: "Get your cloud address"
        case .services: "Install the cloud services"
        case .publish: "Wait for Cloudflare to publish them"
        case .join: "Connect this computer"
        }
    }

    /// What Screens was trying to do, to finish the sentence "Screens couldn't …".
    var action: String {
        switch self {
        case .signIn: "sign in to Cloudflare"
        case .account: "check your Cloudflare account"
        case .address: "get your cloud address"
        case .services: "install the cloud services"
        case .publish: "reach the cloud services after Cloudflare published them"
        case .join: "connect this computer to the cloud services"
        }
    }
}

/// The church's cloud setup as this computer sees it: the Cloudflare sign-in, the cloud services, the open
/// workspace and its sync, and the devices and workspaces in the setup. One object serves the Settings page,
/// the workspace switcher and the commands.
@MainActor
final class ScreensCloud: ObservableObject {
    static let shared = ScreensCloud()
    static let deviceTokenKey = "cloud.device_token"

    @Published private(set) var settings: CloudSettings {
        didSet { if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: Self.settingsKey) } }
    }
    @Published private(set) var workspaces: [CloudWorkspace] = []
    @Published private(set) var devices: [CloudDevice] = []
    /// Invites waiting to be used, from every computer that may invite.
    @Published private(set) var invites: [CloudInvite] = []
    /// What setup is doing now, such as "Uploading the cloud services…". Nil when idle.
    @Published var progress: String?
    /// The setup step running now, and the one the last setup stopped at.
    @Published var setupStep: CloudSetupStep?
    @Published var setupFailedStep: CloudSetupStep?
    /// Whether the chosen account already holds the cloud services, from check_cloud_setup. Nil until checked.
    @Published var servicesInAccount: Bool?
    /// True when this computer is set up but the chosen Cloudflare account doesn't hold its cloud services, from
    /// check_cloud_setup. Nil until checked.
    @Published var servicesInOtherAccount: Bool?
    /// The Cloudflare sign-in expired. Cloudflare doesn't let Screens renew it, so it lasts about an hour. This Mac
    /// stays in the cloud and keeps syncing; signing in again is needed only to update or activate storage.
    @Published var cloudflareSignInEnded = false

    /// Where each setup step stands: "done", "working", "failed" or "waiting".
    func setupState(_ step: CloudSetupStep) -> String {
        if isJoined { return "done" }
        if step == .signIn { return isSignedInToCloudflare ? "done" : "waiting" }
        let steps = CloudSetupStep.allCases
        if let failed = setupFailedStep, setupStep == nil {
            if step == failed { return "failed" }
            return steps.firstIndex(of: step)! < steps.firstIndex(of: failed)! ? "done" : "waiting"
        }
        guard let current = setupStep else { return "waiting" }
        if step == current { return "working" }
        return steps.firstIndex(of: step)! < steps.firstIndex(of: current)! ? "done" : "waiting"
    }
    /// The most recent problem, in a plain sentence with what to do about it. Settings › Cloud shows it in an alert
    /// titled with `problemTitle` until it is dismissed.
    @Published var problem: String?
    @Published var problemTitle: String?

    /// Reports a problem from an action someone started, for the alert in Settings › Cloud.
    func report(_ problem: String, title: String) {
        problemTitle = title
        self.problem = problem
    }

    func dismissProblem() {
        problem = nil
        problemTitle = nil
    }
    @Published var joinCode: (code: String, expires: Date, link: String)?

    private static let settingsKey = "screens.cloud.settings"
    weak var store: StudioStore?

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.settingsKey), let saved = try? JSONDecoder().decode(CloudSettings.self, from: data) {
            settings = saved
        } else {
            settings = CloudSettings()
        }
        if let data = UserDefaults.standard.data(forKey: Self.workspacesKey), let saved = try? JSONDecoder().decode([CloudWorkspace].self, from: data) {
            workspaces = saved
        }
    }

    private static let workspacesKey = "screens.cloud.workspaces"

    /// This device's token, read from the Keychain once per launch. Views ask whether this computer is joined many
    /// times a second, and each Keychain read can make macOS ask for the login password.
    private lazy var cachedToken: String? = settings.address == nil ? nil : Keychain.get(Self.deviceTokenKey)
    var deviceToken: String? { cachedToken }
    var isJoined: Bool { settings.address != nil && !(cachedToken ?? "").isEmpty }
    var isSignedInToCloudflare: Bool { settings.signIn != nil }
    /// An owner, or a computer an owner lets invite others.
    var mayInvite: Bool { isJoined && settings.needsStorage != true && (settings.owner || settings.canInvite == true) }
    private var hasTimedInvites: Bool { (settings.deployedVersion ?? CloudServices.bundledVersion) >= 5 }
    var openWorkspace: CloudWorkspace? { workspaces.first { $0.id == settings.workspaceID } }
    var updateAvailable: Bool { isJoined && (settings.deployedVersion ?? CloudServices.bundledVersion) < CloudServices.bundledVersion }

    func update(_ change: (inout CloudSettings) -> Void) { change(&settings) }

    func start(store: StudioStore) {
        self.store = store
        WorkspaceSync.shared.start(store: store)
        KnownScreens.shared.start(store: store)
        CloudMedia.shared.start(store: store)
        guard isJoined else { return }
        if settings.workspaceID != nil, settings.libraryFile != StudioStore.defaultStorageURL.path {
            settings.workspaceID = nil
            problem = "Screens opened a different library than the one the workspace was using, so the workspace was closed. Open it again here to bring it into this library."
        }
        Task {
            try? await refreshWorkspaces()
            try? await CloudMedia.shared.refresh()
            if let id = settings.workspaceID { WorkspaceSync.shared.open(workspaceID: id) }
        }
    }

    // MARK: The church's cloud services

    /// Calls the church's cloud services with this device's token.
    func call(_ method: String, _ path: String, body: Any? = nil) async throws -> Any {
        guard let address = settings.address, let url = URL(string: address + path) else {
            throw StudioError("This computer is not joined to a cloud setup. Sign in to Cloudflare or join with a code in Settings › Cloud.")
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        if let token = deviceToken { request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization") }
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        return try await Self.send(request)
    }

    static func send(_ request: URLRequest) async throws -> Any {
        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw StudioError("Screens could not reach the cloud services. Check the internet connection and try again.")
        }
        let value = (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw StudioError((value as? JSONRecord)?["error"] as? String ?? "The cloud services answered with an error (\(status)). Try again in a moment.")
        }
        return value
    }

    /// Joins the church's cloud setup with a code from a computer signed in to Cloudflare.
    func join(address: String, code: String) async throws {
        var base = address.trimmingCharacters(in: .whitespacesAndNewlines)
        var code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        // A join link carries both: https://screens-cloud.church.workers.dev/#join=ABC-123
        if let range = base.range(of: "#join=") {
            if code.isEmpty { code = String(base[range.upperBound...]) }
            base = String(base[..<range.lowerBound])
        }
        if !base.hasPrefix("http") { base = "https://" + base }
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + "/api/join"), url.host != nil else { throw StudioError("Enter the address shown under Invite a device, such as screens-cloud.church.workers.dev.") }
        guard !code.isEmpty else { throw StudioError("Enter the code shown under Invite a device.") }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["code": code, "name": settings.computerName, "kind": "mac"])
        let result = try await Self.send(request) as? JSONRecord ?? [:]
        try finishJoining(address: base, result: result, owner: false)
    }

    func finishJoining(address: String, result: JSONRecord, owner: Bool) throws {
        guard let token = result["token"] as? String, let device = result["device"] as? JSONRecord else {
            throw StudioError("The cloud services did not accept this computer. Try again with a new code.")
        }
        Keychain.set(Self.deviceTokenKey, token)
        cachedToken = token
        settings.address = address
        settings.deviceID = device["id"] as? String
        settings.owner = owner
        problem = nil
        Task {
            try? await refreshWorkspaces()
            KnownScreens.shared.report()
        }
    }

    /// Forgets the cloud setup on this computer. The library stays as it is, as this Mac's own library.
    /// Leaves the church's cloud setup. Normally this goes back to this Mac's own library. When moving to another
    /// Cloudflare account, `keepingOpenWorkspace` sends the open workspace's last edits and keeps its services on
    /// screen instead, so they can be made into the workspace in the new account.
    func leave(keepingOpenWorkspace: Bool = false) async {
        if settings.workspaceID != nil {
            if keepingOpenWorkspace {
                if !settings.syncPaused { await WorkspaceSync.shared.sync() }
            } else {
                // Go back to this Mac's own library first, while the open workspace can still sync its last edits.
                try? await WorkspaceSync.shared.switchTo(workspaceID: nil, startingWith: .thisLibrary)
            }
        }
        if let id = settings.deviceID { _ = try? await call("DELETE", "/api/devices/\(id)") }
        WorkspaceSync.shared.close()
        Keychain.set(Self.deviceTokenKey, nil)
        cachedToken = nil
        settings.address = nil
        settings.servicesAccountID = nil
        settings.servicesAccountName = nil
        settings.deviceID = nil
        settings.owner = false
        settings.workspaceID = nil
        settings.needsStorage = nil
        settings.canInvite = nil
        workspaces = []
        devices = []
        invites = []
        joinCode = nil
        CloudMedia.shared.forget()
        KnownScreens.shared.forgetAll()
    }

    // MARK: Workspaces

    func refreshWorkspaces() async throws {
        let list = try await call("GET", "/api/workspaces") as? [JSONRecord] ?? []
        workspaces = list.compactMap { entry in
            guard let id = entry["id"] as? String, let name = entry["name"] as? String else { return nil }
            return CloudWorkspace(id: id, name: name)
        }
        if let data = try? JSONEncoder().encode(workspaces) { UserDefaults.standard.set(data, forKey: Self.workspacesKey) }
    }

    func createWorkspace(name: String, copyLibrary: Bool) async throws -> CloudWorkspace {
        let result = try await call("POST", "/api/workspaces", body: ["name": name]) as? JSONRecord ?? [:]
        guard let id = result["id"] as? String else { throw StudioError("The workspace could not be created. Try again.") }
        try await refreshWorkspaces()
        try await WorkspaceSync.shared.switchTo(workspaceID: id, startingWith: copyLibrary ? .thisLibrary : .empty(title: name))
        return CloudWorkspace(id: id, name: result["name"] as? String ?? name)
    }

    func renameWorkspace(_ id: String, name: String) async throws {
        _ = try await call("PATCH", "/api/workspaces/\(id)", body: ["name": name])
        try await refreshWorkspaces()
    }

    func deleteWorkspace(_ id: String) async throws {
        if settings.workspaceID == id { try await WorkspaceSync.shared.switchTo(workspaceID: nil, startingWith: .saved) }
        _ = try await call("DELETE", "/api/workspaces/\(id)")
        WorkspaceSync.shared.forgetCache(workspaceID: id)
        try await refreshWorkspaces()
    }

    func setOpenWorkspace(_ id: String?) {
        settings.workspaceID = id
        settings.libraryFile = id == nil ? nil : StudioStore.defaultStorageURL.path
    }

    // MARK: Devices

    func refreshDevices() async throws {
        let list = try await call("GET", "/api/devices") as? [JSONRecord] ?? []
        devices = list.compactMap { entry in
            guard let id = entry["id"] as? String else { return nil }
            return CloudDevice(id: id, name: entry["name"] as? String ?? "Device", kind: entry["kind"] as? String ?? "other",
                               owner: entry["owner"] as? Bool ?? false, canInvite: entry["can_invite"] as? Bool ?? false, lastSeen: entry["last_seen"] as? String)
        }
    }

    /// Lets another computer invite people, or stops it.
    func setCanInvite(_ id: String, _ allowed: Bool) async throws {
        guard settings.owner else { throw StudioError("Choose who can invite others on a Mac signed in to Cloudflare.") }
        _ = try await call("PATCH", "/api/devices/\(id)", body: ["can_invite": allowed])
        try await refreshDevices()
    }

    func refreshInvites() async throws {
        guard mayInvite, hasTimedInvites else { invites = []; return }
        let list = try await call("GET", "/api/join-codes") as? [JSONRecord] ?? []
        invites = list.compactMap { entry in
            guard let code = entry["code"] as? String, let expires = ISO8601DateFormatter.withFractions.date(from: entry["expires_at"] as? String ?? "") else { return nil }
            return CloudInvite(code: code, expires: expires, madeBy: entry["made_by"] as? String ?? "")
        }
        // The one shown with its picture code was used, cancelled or ran out.
        if let shown = joinCode, !invites.contains(where: { $0.code == shown.code }) { joinCode = nil }
    }

    func inviteLink(_ code: String) -> String { "\(settings.address ?? "")/#join=\(code)" }

    func cancelInvite(_ code: String) async throws {
        _ = try await call("DELETE", "/api/join-codes/\(code)")
        if joinCode?.code == code { joinCode = nil }
        try await refreshInvites()
    }

    func makeJoinCode(lasts: String = "15_minutes") async throws -> JSONRecord {
        guard hasTimedInvites || lasts == "15_minutes" else { throw StudioError("Update the cloud services first. Until then, invites last 15 minutes.") }
        let result = try await call("POST", "/api/join-codes", body: ["lasts": lasts]) as? JSONRecord ?? [:]
        guard let code = result["code"] as? String, let address = settings.address else { throw StudioError("A code could not be made. Try again.") }
        let expires = ISO8601DateFormatter.withFractions.date(from: result["expires_at"] as? String ?? "") ?? Date().addingTimeInterval(900)
        let link = "\(address)/#join=\(code)"
        joinCode = (code, expires, link)
        try? await refreshInvites()
        return ["code": code, "expires_at": result["expires_at"] as? String ?? "", "join_link": link, "address": address]
    }

    func removeDevice(_ id: String) async throws {
        _ = try await call("DELETE", "/api/devices/\(id)")
        try await refreshDevices()
    }

    func renameComputer(_ name: String) async throws {
        try StudioValidation.name(name, "Computer name")
        settings.computerName = name
        guard isJoined else { return }
        if let id = settings.deviceID { _ = try await call("PATCH", "/api/devices/\(id)", body: ["name": name]) }
        _ = try? await call("PATCH", "/api/computers/\(settings.computerID)", body: ["name": name])
    }

    /// Everything Settings › Cloud shows, for get_cloud_status.
    var statusRecord: JSONRecord {
        let sync = WorkspaceSync.shared
        var record: JSONRecord = [
            "signed_in_to_cloudflare": isSignedInToCloudflare,
            "cloudflare_sign_in_ended": cloudflareSignInEnded,
            "joined": isJoined,
            "owner": settings.owner,
            "can_invite": mayInvite,
            "storage_required": settings.needsStorage == true,
            "computer_id": settings.computerID,
            "computer_name": settings.computerName,
            "bundled_version": CloudServices.bundledVersion,
            "update_available": updateAvailable,
            "remote_control": settings.remoteControl,
            "sync_paused": settings.syncPaused,
            "sync_state": sync.state.rawValue,
            "pending_changes": sync.pendingCount,
            "workspaces": workspaces.map { ["workspace_id": $0.id, "name": $0.name] },
            "oauth_available": CloudflareSetup.oauthAvailable,
        ]
        record["sign_in_method"] = settings.signIn
        record["account_id"] = settings.accountID
        record["account_name"] = settings.accountName
        record["address"] = settings.address
        record["deployed_version"] = settings.deployedVersion
        record["workspace_id"] = settings.workspaceID
        record["workspace_name"] = openWorkspace?.name
        record["last_synced"] = sync.lastSynced.map { ISO8601DateFormatter().string(from: $0) }
        record["sync_message"] = sync.message
        record["remote_hosts"] = sync.hosts
        record["progress"] = progress
        record["setup_finished"] = isJoined
        record["setup_steps"] = CloudSetupStep.allCases.map { ["step": $0.rawValue, "title": $0.title, "state": setupState($0)] }
        record["setup_failed_step"] = setupFailedStep?.rawValue
        record["services_in_account"] = servicesInAccount
        record["services_in_other_account"] = servicesInOtherAccount
        record["moving_workspace"] = settings.movingWorkspaceName
        record["granted_scopes"] = settings.grantedScopes
        record["problem"] = problem
        record["problem_title"] = problemTitle
        record["media"] = CloudMedia.shared.statusRecord
        if let joinCode, joinCode.expires > Date() {
            record["join_code"] = joinCode.code
            record["join_link"] = joinCode.link
        }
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
