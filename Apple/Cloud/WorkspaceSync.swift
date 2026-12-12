import Combine
import Foundation

/// Keeps the open cloud workspace the same on every computer. Edits made here are sent as records; edits from other
/// computers and browsers arrive over a live connection and are put into the library. A computer that was off
/// catches up first and then sends only what changed on it, so older work never overwrites newer work.
///
/// With Let Screens Web run this Mac on (remote control), this computer also shares what is live and runs commands sent from a browser, through
/// the same command layer the buttons and the chatbot connection use.
@MainActor
final class WorkspaceSync: ObservableObject {
    static let shared = WorkspaceSync()

    enum State: String { case off, connecting, syncing, upToDate = "up_to_date", offline, paused, problem }

    /// What is known about one workspace on this computer, so it opens without the internet and catches up later.
    private struct Cache: Codable {
        var seq = 0
        var revs: [String: Int] = [:]
        /// The record text this computer last agreed with the cloud on.
        var synced: [String: String] = [:]
        /// When each unsent local change was first made, in milliseconds. The later of two competing edits wins.
        var editedAt: [String: Double] = [:]
        var initialized = false
        /// Where the workspace's music files are on this computer, kept while another workspace is open.
        var trackPaths: [String: String]?
    }

    enum Start { case saved, thisLibrary, empty(title: String) }

    @Published private(set) var state: State = .off
    @Published private(set) var pendingCount = 0
    @Published private(set) var lastSynced: Date?
    @Published private(set) var message: String?
    /// Computers in this workspace accepting remote control.
    @Published private(set) var hosts: [String] = []
    @Published private(set) var replaced: [JSONRecord] = []

    private weak var store: StudioStore?
    private var workspaceID: String?
    private var cache = Cache()
    private var observation: AnyCancellable?
    private var liveObservation: AnyCancellable?
    private var socket: URLSessionWebSocketTask?
    private var running = false
    private var runAgain = false
    private var retry: Task<Void, Never>?
    private var lastLive = ""

    private var cloud: ScreensCloud { ScreensCloud.shared }

    static var folder: URL { StudioStore.defaultStorageURL.deletingLastPathComponent().appendingPathComponent("Cloud", isDirectory: true) }
    /// This Mac's own library, kept aside while a workspace is open.
    static var thisMacLibrary: URL { folder.appendingPathComponent("this-mac-library.json") }
    private func cacheURL(_ id: String) -> URL { Self.folder.appendingPathComponent("workspace-\(id).json") }

    func start(store: StudioStore) {
        self.store = store
        observation = store.sessionChanges
            .map { $0.persisted() }
            .removeDuplicates()
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.requestSync() }
        liveObservation = store.sessionChanges
            .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in self?.publishLive() }
    }

    // MARK: Opening workspaces

    /// Opens a workspace from the saved copy on this computer and catches up with the cloud.
    func open(workspaceID id: String) {
        close()
        workspaceID = id
        cache = (try? JSONDecoder().decode(Cache.self, from: Data(contentsOf: cacheURL(id)))) ?? Cache()
        if cloud.settings.syncPaused { state = .paused; return }
        connect()
        requestSync()
    }

    /// Switches the library to another workspace, or back to this Mac's own library when the ID is nil. Unsent edits
    /// are sent first. This Mac's own library is set aside the first time, so nothing is lost by trying a workspace.
    func switchTo(workspaceID id: String?, startingWith start: Start) async throws {
        guard let store else { return }
        if workspaceID != nil, !cloud.settings.syncPaused { await sync() }
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        if cloud.settings.workspaceID == nil, id != nil {
            try JSONEncoder().encode(store.session.persisted()).write(to: Self.thisMacLibrary, options: .atomic)
            _ = try? LibraryManager.shared.backUp(automatic: false)
        }
        close()
        guard let id else {
            if let data = try? Data(contentsOf: Self.thisMacLibrary), let saved = try? JSONDecoder().decode(StudioSession.self, from: data) {
                try store.applyExternalChange { session in
                    session.service = saved.service
                    session.archivedServices = saved.archivedServices
                    session.savedPresentations = saved.savedPresentations
                    session.presentationThemeLibrary = saved.presentationThemeLibrary
                    session.themeGalleryLibrary = saved.themeGalleryLibrary
                    session.savedLooks = saved.savedLooks
                    session.show = saved.show
                    // Displays keep what they are showing; only their setup returns to this Mac's own.
                    session.outputs = saved.outputs.map { output in
                        var restored = session.outputs.first { $0.id == output.id } ?? output
                        restored.name = output.name
                        restored.look = output.look
                        restored.assignedScreen = output.assignedScreen
                        return restored
                    }
                }
            }
            cloud.setOpenWorkspace(nil)
            state = .off
            return
        }
        var fresh = (try? JSONDecoder().decode(Cache.self, from: Data(contentsOf: cacheURL(id)))) ?? Cache()
        switch start {
        case .saved:
            if fresh.initialized { try applyRecords(fresh.synced, opening: fresh.trackPaths ?? [:]) }
        case .thisLibrary:
            fresh = Cache(initialized: true)
        case .empty(let title):
            fresh = Cache(initialized: true)
            try store.applyExternalChange { session in
                session.service = ServicePlan(scheduledDate: nil, title: title, items: [])
                session.archivedServices = nil
                session.savedPresentations = nil
            }
        }
        try JSONEncoder().encode(fresh).write(to: cacheURL(id), options: .atomic)
        cloud.setOpenWorkspace(id)
        open(workspaceID: id)
    }

    func close() {
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        retry?.cancel()
        workspaceID = nil
        hosts = []
        state = .off
        pendingCount = 0
    }

    func forgetCache(workspaceID id: String) { try? FileManager.default.removeItem(at: cacheURL(id)) }

    func setPaused(_ paused: Bool) {
        cloud.update { $0.syncPaused = paused }
        if paused { let id = workspaceID; close(); workspaceID = id; state = .paused }
        else if let id = cloud.settings.workspaceID { open(workspaceID: id) }
    }

    // MARK: Sending and receiving

    func requestSync() {
        guard workspaceID != nil, !cloud.settings.syncPaused else { return }
        Task { await sync() }
    }

    /// Sends local edits, then takes in edits from elsewhere. Runs one at a time; a request during a run runs again.
    func sync() async {
        guard let id = workspaceID, let store else { return }
        if running { runAgain = true; return }
        running = true
        defer {
            running = false
            if runAgain { runAgain = false; requestSync() }
        }
        if state != .upToDate { state = .syncing }
        do {
            if !cache.initialized {
                // A computer opening a workspace for the first time takes the workspace as it is before sending
                // anything, so its own library never overwrites the church's work.
                let result = try await cloud.call("GET", "/api/w/\(id)/changes?since=0") as? JSONRecord ?? [:]
                var records: [String: String] = [:]
                for record in result["records"] as? [JSONRecord] ?? [] {
                    guard let key = record["key"] as? String else { continue }
                    cache.revs[key] = (record["rev"] as? NSNumber)?.intValue ?? 0
                    if record["deleted"] as? Bool != true, let data = record["data"] as? String { records[key] = data }
                }
                cache.seq = (result["seq"] as? NSNumber)?.intValue ?? 0
                if !records.isEmpty { try applyRecords(records, opening: [:]) }
                cache.synced = try WorkspaceRecords.make(from: store.session).filter { records[$0.key] != nil }
                cache.initialized = true
                save()
            }

            // Images, videos and audio deleted elsewhere leave this library before its edits go out, so a computer that was off
            // never sends one back.
            try await CloudMedia.shared.settleDeletions(in: id)

            let before = try WorkspaceRecords.make(from: store.session)
            var changes: [JSONRecord] = []
            let now = Date().timeIntervalSince1970 * 1000
            for (key, text) in before where cache.synced[key] != text {
                let edited = cache.editedAt[key] ?? now
                cache.editedAt[key] = edited
                changes.append(["key": key, "base_rev": cache.revs[key] ?? 0, "data": text, "edited_at": edited])
            }
            for key in cache.synced.keys where before[key] == nil && Self.deletable(key) {
                let edited = cache.editedAt[key] ?? now
                cache.editedAt[key] = edited
                changes.append(["key": key, "base_rev": cache.revs[key] ?? 0, "deleted": true, "edited_at": edited])
            }
            for batch in stride(from: 0, to: changes.count, by: 200).map({ Array(changes[$0..<min($0 + 200, changes.count)]) }) {
                let result = try await cloud.call("POST", "/api/w/\(id)/push", body: ["changes": batch]) as? JSONRecord ?? [:]
                for outcome in result["results"] as? [JSONRecord] ?? [] {
                    guard let key = outcome["key"] as? String else { continue }
                    cache.editedAt[key] = nil
                    if outcome["outcome"] as? String == "kept_newer" {
                        message = "Someone changed the same thing more recently. Their version was kept; yours is under Replaced changes."
                        continue
                    }
                    cache.revs[key] = (outcome["rev"] as? NSNumber)?.intValue ?? cache.revs[key]
                    cache.synced[key] = before[key]
                }
            }

            let result = try await cloud.call("GET", "/api/w/\(id)/changes?since=\(cache.seq)") as? JSONRecord ?? [:]
            var incoming: [String: String?] = [:]
            for record in result["records"] as? [JSONRecord] ?? [] {
                guard let key = record["key"] as? String else { continue }
                let rev = (record["rev"] as? NSNumber)?.intValue ?? 0
                cache.revs[key] = rev
                let text = record["deleted"] as? Bool == true ? nil : record["data"] as? String
                if cache.synced[key] != text { incoming[key] = text }
            }
            cache.seq = (result["seq"] as? NSNumber)?.intValue ?? cache.seq
            if !incoming.isEmpty {
                // Keep anything edited here while the network call was running; it goes out next time.
                let now = try WorkspaceRecords.make(from: store.session)
                var wanted = now
                for (key, text) in incoming where now[key] == before[key] {
                    if let text { wanted[key] = text } else { wanted.removeValue(forKey: key) }
                }
                do {
                    try applyRecords(wanted)
                    let after = try WorkspaceRecords.make(from: store.session)
                    for key in incoming.keys { cache.synced[key] = after[key] }
                } catch {
                    // Keep this computer's version, which goes out on the next sync and settles the difference.
                    message = "A change from another device could not be used here: \(error.localizedDescription)"
                    for (key, text) in incoming { cache.synced[key] = text }
                }
            }
            save()
            let current = try WorkspaceRecords.make(from: store.session)
            pendingCount = current.filter { cache.synced[$0.key] != $0.value }.count
            lastSynced = Date()
            state = .upToDate
            if socket == nil { connect() }
            // Images, videos and audio follow the records that use them.
            CloudMedia.shared.requestSync()
        } catch {
            state = .offline
            message = error.localizedDescription
            scheduleRetry()
        }
    }

    /// Records that may be removed when they disappear from this computer. Show settings and lists are always
    /// sent whole, so a newer version of Screens adding a record never has it removed by an older one.
    private static func deletable(_ key: String) -> Bool {
        ["service:", "presentation:", "theme:", "gallery:", "look:", "output:", "track:"].contains { key.hasPrefix($0) }
    }

    /// `opening` is given when the workspace opens, with where its music files were on this computer.
    private func applyRecords(_ records: [String: String], opening paths: [String: String]? = nil) throws {
        guard let store else { return }
        try store.applyExternalChange { session in
            session = try WorkspaceRecords.apply(records, to: session, trackPaths: paths ?? [:])
            if paths != nil, records["order:track"] == nil { WorkspaceRecords.keepUsedMusic(&session) }
        }
    }

    private func save() {
        guard let id = workspaceID else { return }
        if let tracks = store?.showSetup.audio.tracks {
            cache.trackPaths = Dictionary(tracks.filter { !$0.path.isEmpty }.map { ($0.id, $0.path) }) { first, _ in first }
        }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(cache).write(to: cacheURL(id), options: .atomic)
    }

    private func scheduleRetry() {
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard !Task.isCancelled else { return }
            self?.socket = nil
            self?.requestSync()
        }
    }

    // MARK: Replaced changes

    func refreshReplaced() async throws {
        guard let id = workspaceID else { replaced = []; return }
        replaced = try await cloud.call("GET", "/api/w/\(id)/replaced") as? [JSONRecord] ?? []
    }

    /// Brings back a version that another edit replaced, as a new edit everyone receives.
    func restoreReplaced(_ changeID: Int) async throws {
        guard let id = workspaceID else { throw StudioError("Open a cloud workspace first.") }
        try await refreshReplaced()
        guard let entry = replaced.first(where: { ($0["id"] as? NSNumber)?.intValue == changeID }), let key = entry["key"] as? String else {
            throw StudioError("Choose a change from list_replaced_changes.")
        }
        let change: JSONRecord = entry["deleted"] as? Bool == true
            ? ["key": key, "base_rev": cache.revs[key] ?? 0, "deleted": true, "edited_at": Date().timeIntervalSince1970 * 1000]
            : ["key": key, "base_rev": cache.revs[key] ?? 0, "data": entry["data"] as? String ?? "", "edited_at": Date().timeIntervalSince1970 * 1000]
        _ = try await cloud.call("POST", "/api/w/\(id)/push", body: ["changes": [change]])
        _ = try await cloud.call("DELETE", "/api/w/\(id)/replaced/\(changeID)")
        await sync()
        try await refreshReplaced()
    }

    func discardReplaced(_ changeID: Int) async throws {
        guard let id = workspaceID else { throw StudioError("Open a cloud workspace first.") }
        _ = try await cloud.call("DELETE", "/api/w/\(id)/replaced/\(changeID)")
        try await refreshReplaced()
    }

    // MARK: Live connection and remote control

    func reconnect() {
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        connect()
    }

    private func connect() {
        guard let id = workspaceID, let address = cloud.settings.address, let token = cloud.deviceToken else { return }
        var components = URLComponents(string: address.replacingOccurrences(of: "https://", with: "wss://").replacingOccurrences(of: "http://", with: "ws://") + "/api/w/\(id)/socket")
        components?.queryItems = [.init(name: "token", value: token), .init(name: "role", value: cloud.settings.remoteControl ? "host" : "client")]
        guard let url = components?.url else { return }
        let task = URLSession.shared.webSocketTask(with: url)
        socket = task
        lastLive = ""
        CloudMedia.shared.deletionsStale = true
        CloudMedia.shared.listingStale = true
        task.resume()
        receive(task)
        Task { [weak self] in
            while let self, self.socket === task {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if self.socket === task { task.send(.string("{\"type\":\"ping\"}")) { _ in } }
            }
        }
    }

    private func receive(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.socket === task else { return }
                switch result {
                case .success(let message):
                    if case .string(let text) = message, let data = text.data(using: .utf8),
                       let value = try? JSONSerialization.jsonObject(with: data) as? JSONRecord {
                        self.handle(value, on: task)
                    }
                    self.receive(task)
                case .failure:
                    self.socket = nil
                    self.hosts = []
                    if self.state == .upToDate { self.state = .offline }
                    self.scheduleRetry()
                }
            }
        }
    }

    private func handle(_ message: JSONRecord, on task: URLSessionWebSocketTask) {
        switch message["type"] as? String {
        case "hello":
            hosts = message["hosts"] as? [String] ?? []
            if ((message["seq"] as? NSNumber)?.intValue ?? 0) > cache.seq { requestSync() }
            publishLive()
        case "changed":
            if ((message["seq"] as? NSNumber)?.intValue ?? 0) > cache.seq { requestSync() }
        case "media":
            CloudMedia.shared.mediaChangedElsewhere()
        case "hosts":
            hosts = message["hosts"] as? [String] ?? []
        case "command":
            Task { await runRemote(message, on: task) }
        default:
            break
        }
    }

    /// Commands a browser may not run here: cloud setup, leaving or switching the setup, and anything that would
    /// hand out secrets or close Screens.
    /// Commands a browser may not run on this Mac: the cloud setup itself, switching libraries or workspaces, backups,
    /// Show mode's lock and anything that takes a key or token. Matching whole words keeps live commands such as
    /// `step_workspace_playback` or `set_song_key` available.
    static func remoteAllowed(_ name: String) -> Bool {
        let blockedWords: Set<String> = ["cloud", "cloudflare", "token", "backup", "backups", "quit"]
        let blockedNames: Set<String> = [
            "create_workspace", "delete_workspace", "rename_workspace", "open_workspace",
            // Invites, where files are kept and deleting for good are decided at a computer.
            "create_join_code", "list_join_codes", "cancel_join_code", "copy_join_link", "set_device_can_invite",
            "sign_in_to_google_drive", "continue_storage_switch", "cancel_storage_switch", "open_google_storage_page", "delete_media_now",
            "set_remote_control", "move_library", "open_library", "set_show_mode", "set_show_mode_profile",
            "enter_show_mode", "exit_show_mode", "show_mode_exit", "show_exit_code_prompt", "set_praisecharts_developer_key",
        ]
        if blockedNames.contains(name) { return false }
        return name.split(separator: "_").allSatisfy { !blockedWords.contains(String($0)) }
    }

    private func runRemote(_ message: JSONRecord, on task: URLSessionWebSocketTask) async {
        guard let store else { return }
        let name = message["name"] as? String ?? ""
        var reply: JSONRecord = ["type": "result", "id": message["id"] ?? "", "reply_to": message["reply_to"] ?? ""]
        if !cloud.settings.remoteControl {
            reply["ok"] = false; reply["error"] = "Screens Web can't run this computer. Turn on Let Screens Web run this Mac in Settings › Remote Control."
        } else if !Self.remoteAllowed(name) {
            reply["ok"] = false; reply["error"] = "\(name) can only be used on the computer itself."
        } else {
            do {
                let result = try await store.performAsync(name, message["args"] as? JSONRecord ?? [:], source: "remote: \(message["from"] as? String ?? "browser")")
                reply["ok"] = true
                reply["result"] = JSONSerialization.isValidJSONObject(result) ? result : [:]
            } catch {
                reply["ok"] = false
                reply["error"] = error.localizedDescription
            }
        }
        if let data = try? JSONSerialization.data(withJSONObject: reply), let text = String(data: data, encoding: .utf8) {
            task.send(.string(text)) { _ in }
        }
    }

    /// Shares what each display shows, so a browser remote can follow along. Only while Remote control is on.
    private func publishLive() {
        guard cloud.settings.remoteControl, let socket, let store else { return }
        let state: JSONRecord = [
            "service_id": store.service.id,
            "playback_slide_id": store.servicePlaybackSlideID ?? NSNull(),
            "outputs": store.outputs.map { output -> JSONRecord in
                ["id": output.id, "name": output.name, "content_summary": output.contentSummary,
                 "layers": LiveChannel.allCases.filter(output.isActive).map(\.rawValue),
                 "slide_id": output.live?.slide.id ?? NSNull()]
            },
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: ["type": "live", "state": state], options: .sortedKeys),
              let text = String(data: data, encoding: .utf8), text != lastLive else { return }
        lastLive = text
        socket.send(.string(text)) { _ in }
    }
}
