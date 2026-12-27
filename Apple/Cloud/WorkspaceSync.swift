import Combine
import Foundation

/// Keeps the open cloud workspace the same on every computer. Edits made here are sent as records; edits from other
/// computers and browsers arrive over a live connection and are put into the library. A computer that was off
/// catches up first and then sends only what changed on it, so older work never overwrites newer work.
///
/// With Let others run this Mac on, this computer also shares what is live and runs commands sent from a browser,
/// through the same command layer the buttons and the chatbot connection use. The same connection carries messages
/// between two Macs when one runs the other (`OtherMac` and `MacVisitors`).
@MainActor
final class WorkspaceSync: ObservableObject {
    static let shared = WorkspaceSync()

    enum State: String { case off, syncing, upToDate = "up_to_date", offline, paused, signedOut = "signed_out" }

    /// What this computer knows about one workspace in the cloud, so it catches up from where it left off.
    struct Cache: Codable {
        var seq = 0
        var revs: [String: Int] = [:]
        /// The record text this computer last agreed with the cloud on.
        var synced: [String: String] = [:]
        /// When each unsent edit was first made, in milliseconds. The later of two competing edits wins.
        var editedAt: [String: Double] = [:]
        /// It has read what others set up for each computer. Nil in a copy from before those synced, or just downloaded, and
        /// then everything is read once more.
        var readsComputers: Bool?
    }

    @Published private(set) var state: State = .off
    @Published private(set) var pendingCount = 0
    @Published private(set) var lastSynced: Date?
    @Published private(set) var message: String?
    /// Computers in this workspace that let Screens Web run them.
    @Published private(set) var hosts: [String] = []

    private weak var store: StudioStore?
    private var workspaceID: String?
    private var cache = Cache()
    private var edits: AnyCancellable?
    private var live: AnyCancellable?
    private var socket: URLSessionWebSocketTask?
    private var running: Task<Void, Never>?
    private var runAgain = false
    /// This computer's own settings go out only after what others set up for it has arrived, so work done for it while it was
    /// off always wins over what it had.
    private var ownSetupArrived = false
    private var retry: Task<Void, Never>?
    private var lastLive = ""
    /// The edits this computer had made when it last sent everything.
    private var editsSent = 0

    private var account: CloudAccount { .shared }
    /// The cloud accepts a record up to 1,900,000 characters and works best with a few megabytes at a time.
    private static let largestRecord = 1_900_000
    private static let batchCharacters = 4_000_000

    func start(store: StudioStore) {
        self.store = store
        edits = store.sessionChanges
            .map { $0.persisted() }
            .removeDuplicates()
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.requestSync() }
        live = store.sessionChanges
            .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in self?.publishLive() }
    }

    // MARK: The open workspace

    /// Starts keeping a workspace up to date. One kept only on this computer has nothing to sync.
    func open(_ workspace: Workspace) {
        close()
        ownSetupArrived = false
        ComputerSetups.travels = workspace.isCloud
        guard workspace.isCloud else { return }
        workspaceID = workspace.id
        cache = (try? JSONDecoder().decode(Cache.self, from: Data(contentsOf: Workspaces.file(workspace.id, "sync")))) ?? Cache()
        pendingCount = workspace.unsent
        if account.church != workspace.church { state = .signedOut; return }
        if account.settings.syncPaused { state = .paused; return }
        state = .syncing
        connect()
        requestSync()
    }

    func close() {
        OtherMac.shared.stop()
        MacVisitors.shared.endAll()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        retry?.cancel()
        workspaceID = nil
        lostConnection()
        state = .off
        pendingCount = 0
        message = nil
        lastSynced = nil
    }

    func setPaused(_ paused: Bool) {
        account.update { $0.syncPaused = paused }
        open(Workspaces.shared.open)
    }

    private var syncs: Bool { workspaceID != nil && state != .paused && state != .signedOut }

    func save(_ cache: Cache, for id: String) throws {
        try FileManager.default.createDirectory(at: Workspaces.folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(cache).write(to: Workspaces.file(id, "sync"), options: .atomic)
    }

    // MARK: Sending and receiving

    /// The sound devices and cameras this computer has now, so its microphones can be chosen from anywhere. macOS makes
    /// devices of its own that come and go, and they are left out.
    func noteDevices() {
        ComputerSetups.devicesHere = [
            "audio": AudioDevices.all().filter { !$0.id.hasPrefix("CADefaultDeviceAggregate") }.sorted { $0.id < $1.id }.map(\.record),
            "cameras": VideoInputs.shared.devices.sorted { $0.id < $1.id }.map { ["source_id": $0.id, "name": $0.name] as JSONRecord }
        ]
    }

    func requestSync() {
        guard syncs else { return }
        Task { await sync() }
    }

    /// Sends edits made here, then takes in edits from elsewhere. One run at a time: asking during a run does another
    /// straight after it, and this returns when that is done.
    func sync() async {
        guard syncs else { return }
        runAgain = true
        if let running { return await running.value }
        let run = Task {
            while runAgain {
                runAgain = false
                await pass()
            }
            running = nil
        }
        running = run
        await run.value
    }

    /// Sends the last edits before the workspace closes. Without a connection they wait on this computer.
    func finish() async {
        guard syncs, state != .offline else { return }
        await sync()
    }

    func unsentCount(in records: WorkspaceRecords.Records) -> Int {
        records.filter { cache.synced[$0.key] != $0.value }.count + cache.synced.keys.filter { records[$0] == nil && WorkspaceRecords.deletable($0) }.count
    }

    /// Reads the records off the main thread, so a large library never holds up the service.
    private func records() async throws -> WorkspaceRecords.Records {
        guard let session = store?.session else { return [:] }
        return try await Task.detached(priority: .userInitiated) { try WorkspaceRecords.make(from: session) }.value
    }

    private func pass() async {
        guard let id = workspaceID, let store, syncs else { return }
        // After each wait, the workspace may have been closed or another opened.
        func stillOpen() throws { if workspaceID != id { throw CancellationError() } }
        if state != .upToDate { state = .syncing }
        noteDevices()
        let edits = store.editsMade
        do {
            // Media deleted elsewhere leaves this library before its edits go out, so a computer that was off never sends
            // any of it back.
            try await CloudMedia.shared.settleDeletions(in: id)
            let before = try await records()
            try stillOpen()
            message = nil
            for batch in unsentChanges(in: before) {
                let result = try await account.call("POST", "w/\(id)/push", body: ["changes": batch]) as? JSONRecord ?? [:]
                try stillOpen()
                take(result, sent: before)
            }
            let (incoming, seq) = try await changes(in: id, since: cache.readsComputers == true ? cache.seq : 0)
            try stillOpen()
            var fresh: [String: String?] = [:]
            for record in incoming {
                guard let key = record["key"] as? String else { continue }
                cache.revs[key] = (record["rev"] as? NSNumber)?.intValue ?? 0
                let text = record["deleted"] as? Bool == true ? nil : record["data"] as? String
                if cache.synced[key] != text { fresh[key] = text }
            }
            cache.seq = seq
            cache.readsComputers = true
            if !fresh.isEmpty { try take(fresh, since: before, into: store) }
            if !ownSetupArrived {
                ownSetupArrived = true
                runAgain = true
            }
            try save(cache, for: id)
            let after = try await records()
            try stillOpen()
            pendingCount = unsentCount(in: after)
            lastSynced = Date()
            editsSent = edits
            state = .upToDate
            if socket == nil { connect() }
            CloudMedia.shared.requestSync()
        } catch is CancellationError {
            return
        } catch {
            guard workspaceID == id else { return }
            try? save(cache, for: id)
            if let now = try? await records(), workspaceID == id { pendingCount = unsentCount(in: now) }
            guard workspaceID == id else { return }
            switch error as? CloudError {
            case .signedOut:
                state = .signedOut
                socket?.cancel(with: .goingAway, reason: nil)
                socket = nil
            case .refused(404, _):
                // Deleted elsewhere. The list says so, and settles what stays here.
                try? await Workspaces.shared.refresh()
                if workspaceID == id { wait(for: error) }
            default: wait(for: error)
            }
        }
    }

    private func wait(for error: Error) {
        state = .offline
        message = error.localizedDescription
        scheduleRetry()
    }

    /// Everything changed here since the cloud and this computer last agreed, in batches the cloud accepts.
    private func unsentChanges(in records: WorkspaceRecords.Records) -> [[JSONRecord]] {
        let now = Date().timeIntervalSince1970 * 1000
        var batches: [[JSONRecord]] = []
        var size = Self.batchCharacters
        func add(_ key: String, _ text: String?) {
            let edited = cache.editedAt[key] ?? now
            cache.editedAt[key] = edited
            var change: JSONRecord = ["key": key, "base_rev": cache.revs[key] ?? 0, "edited_at": edited]
            if let text { change["data"] = text } else { change["deleted"] = true }
            let length = text?.utf16.count ?? 0
            if size + length > Self.batchCharacters || (batches.last?.count ?? 0) >= 200 {
                batches.append([])
                size = 0
            }
            batches[batches.count - 1].append(change)
            size += length
        }
        for (key, text) in records where cache.synced[key] != text {
            if !ownSetupArrived, WorkspaceRecords.belongs(key, to: ComputerSetups.thisComputer) { continue }
            // One oversized item never holds up the rest.
            if text.utf16.count > Self.largestRecord { message = "\(Self.title(of: text) ?? "One item") is too large to sync. Split it into smaller presentations."; continue }
            add(key, text)
        }
        for key in cache.synced.keys where records[key] == nil && WorkspaceRecords.deletable(key) { add(key, nil) }
        return batches
    }

    private static func title(of text: String) -> String? {
        let value = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? JSONRecord
        return value?["title"] as? String ?? value?["name"] as? String ?? (value?["item"] as? JSONRecord)?["title"] as? String
    }

    /// Notes what the cloud did with each edit sent.
    private func take(_ result: JSONRecord, sent: WorkspaceRecords.Records) {
        var accepted = 0
        for outcome in result["results"] as? [JSONRecord] ?? [] {
            guard let key = outcome["key"] as? String else { continue }
            cache.editedAt[key] = nil
            let what = outcome["outcome"] as? String
            // Someone changed the same thing more recently, so theirs comes back with the changes below.
            if what == "kept_newer" {
                message = "Someone changed the same thing more recently. Theirs was kept, and yours is under Replaced changes on the website."
                continue
            }
            if what != "unchanged" { accepted += 1 }
            cache.revs[key] = (outcome["rev"] as? NSNumber)?.intValue ?? cache.revs[key]
            cache.synced[key] = sent[key]
        }
        // When nobody else changed anything, what was just sent doesn't need to come back.
        if let seq = (result["seq"] as? NSNumber)?.intValue, seq == cache.seq + accepted { cache.seq = seq }
    }

    /// Puts edits from elsewhere into the library. Anything edited here while they were on their way is kept, and goes
    /// out next.
    private func take(_ fresh: [String: String?], since before: WorkspaceRecords.Records, into store: StudioStore) throws {
        let now = try WorkspaceRecords.make(from: store.session)
        var wanted = now
        for (key, text) in fresh where now[key] == before[key] {
            if let text { wanted[key] = text } else { wanted.removeValue(forKey: key) }
        }
        do {
            try store.applyExternalChange { $0 = try WorkspaceRecords.apply(wanted, to: $0) }
            let after = try WorkspaceRecords.make(from: store.session)
            // What this computer made of its own settings goes back, so everyone sees what was waiting is done.
            for (key, text) in fresh { cache.synced[key] = WorkspaceRecords.belongs(key, to: ComputerSetups.thisComputer) ? text : after[key] }
        } catch {
            // This computer keeps its version, which goes out next and settles the difference.
            message = "A change from another computer could not be used here: \(error.localizedDescription)"
            for (key, text) in fresh { cache.synced[key] = text }
        }
        // An edit made here during the wait still differs from what arrived, so it is sent on the next run.
        if now != before { runAgain = true }
    }

    /// Records changed after a revision. A long library arrives in pages.
    private func changes(in id: String, since: Int) async throws -> ([JSONRecord], Int) {
        var records: [JSONRecord] = [], seq = since, more = true
        while more {
            let page = try await account.call("GET", "w/\(id)/changes?since=\(seq)") as? JSONRecord ?? [:]
            records += page["records"] as? [JSONRecord] ?? []
            seq = (page["seq"] as? NSNumber)?.intValue ?? seq
            more = page["more"] as? Bool ?? false
        }
        return (records, seq)
    }

    /// All of a workspace, for opening it on this computer for the first time.
    func download(_ id: String) async throws -> (WorkspaceRecords.Records, Cache) {
        let (records, seq) = try await changes(in: id, since: 0)
        var cache = Cache(seq: seq)
        for record in records {
            guard let key = record["key"] as? String else { continue }
            cache.revs[key] = (record["rev"] as? NSNumber)?.intValue ?? 0
            // Left for the first sync, which gives this computer what was set up for it.
            if WorkspaceRecords.belongs(key, to: ComputerSetups.thisComputer) { continue }
            cache.synced[key] = record["deleted"] as? Bool == true ? nil : record["data"] as? String
        }
        return (cache.synced, cache)
    }

    private func scheduleRetry() {
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard !Task.isCancelled else { return }
            self?.requestSync()
        }
    }

    // MARK: Replaced changes

    func replaced() async throws -> [JSONRecord] {
        guard let id = workspaceID, syncs else { return [] }
        return try await account.call("GET", "w/\(id)/replaced") as? [JSONRecord] ?? []
    }

    /// Brings back an edit that a later one replaced, for everyone.
    func restoreReplaced(_ change: Int) async throws {
        guard let id = workspaceID else { throw StudioError("Open a cloud workspace first.") }
        _ = try await account.call("POST", "w/\(id)/replaced/\(change)/restore", body: [:])
        await sync()
    }

    func discardReplaced(_ change: Int) async throws {
        guard let id = workspaceID else { throw StudioError("Open a cloud workspace first.") }
        _ = try await account.call("DELETE", "w/\(id)/replaced/\(change)")
    }

    // MARK: Live connection and Screens Web

    func reconnect() {
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        lostConnection()
        if syncs { connect() }
    }

    private func connect() {
        guard let id = workspaceID, var request = try? account.request("GET", "w/\(id)/socket?role=\(account.settings.remoteControl ? "host" : "client")&runs=1", timeout: 60),
              var address = request.url.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }) else { return }
        address.scheme = address.scheme == "http" ? "ws" : "wss"
        request.url = address.url
        let task = URLSession.shared.webSocketTask(with: request)
        // What is live on another Mac arrives whole, with every word on its displays.
        task.maximumMessageSize = 16 * 1024 * 1024
        socket = task
        lastLive = ""
        CloudMedia.shared.checkAgain()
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
                    if case .string(let text) = message, let value = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? JSONRecord { self.handle(value, on: task) }
                    self.receive(task)
                case .failure:
                    self.socket = nil
                    self.lostConnection()
                    // The cloud ended it: this computer was signed out or the workspace deleted. Asking says which.
                    if [4000, 4001].contains(task.closeCode.rawValue) { self.requestSync(); return }
                    if self.state == .upToDate { self.state = .offline }
                    self.scheduleRetry()
                }
            }
        }
    }

    private func handle(_ message: JSONRecord, on task: URLSessionWebSocketTask) {
        switch message["type"] as? String {
        case "hello":
            takeHosts(message)
            if ((message["seq"] as? NSNumber)?.intValue ?? 0) > cache.seq { requestSync() }
            publishLive()
        case "changed":
            if ((message["seq"] as? NSNumber)?.intValue ?? 0) > cache.seq { requestSync() }
        case "media":
            CloudMedia.shared.checkAgain()
            requestSync()
        case "hosts":
            takeHosts(message)
        case "peer":
            guard let from = message["from"] as? String, let body = message["body"] as? JSONRecord else { return }
            OtherMac.shared.take(body, from: from)
            MacVisitors.shared.take(body, from: from, name: message["name"] as? String ?? "Mac", person: message["person"] as? String ?? "")
        case "peer_gone":
            guard let id = message["to"] as? String else { return }
            OtherMac.shared.gone(id)
            MacVisitors.shared.gone(id)
        case "command":
            Task { await runRemote(message, on: task) }
        default:
            break
        }
    }

    private func takeHosts(_ message: JSONRecord) {
        hosts = message["hosts"] as? [String] ?? []
        OtherMac.shared.takeComputers(message["computers"] as? [JSONRecord] ?? [], here: message["here"] as? [String])
    }

    private func lostConnection() {
        hosts = []
        OtherMac.shared.disconnected()
        MacVisitors.shared.disconnected()
    }

    // MARK: Between two Macs

    /// How far through the workspace's edits this computer is.
    var seq: Int { cache.seq }
    /// Edits made here may not have reached the other Mac yet.
    var hasUnsentEdits: Bool { store.map { $0.editsMade != editsSent } ?? false }

    /// Sends any edits that haven't gone out, so a command that follows them finds them there.
    func sendEdits() async { if hasUnsentEdits { await sync() } }

    /// Messages sent to other Macs since Screens opened.
    private(set) var messagesSent = 0

    /// Sends a message to another Mac in this workspace.
    func send(_ body: JSONRecord, to computer: String) {
        guard let socket, let data = try? JSONSerialization.data(withJSONObject: ["type": "peer", "to": computer, "body": body]) else { return }
        messagesSent += 1
        socket.send(.string(String(decoding: data, as: UTF8.self))) { _ in }
    }

    /// Commands a browser may not run on this Mac: the cloud account, switching libraries or workspaces, backups,
    /// Show mode's lock, quitting, macOS permissions and panels, and anything that takes a key or token. Matching whole words keeps live commands such as
    /// `step_workspace_playback` or `set_song_key` available.
    static func remoteAllowed(_ name: String) -> Bool {
        let blockedWords: Set<String> = ["cloud", "token", "backup", "backups", "quit"]
        let blockedNames: Set<String> = [
            "create_workspace", "delete_workspace", "rename_workspace", "open_workspace", "remove_workspace_copy", "set_computer_name",
            "set_remote_control", "set_remote_video", "run_other_mac", "set_sync_paused", "delete_media_now", "move_library", "open_library", "set_show_mode", "set_show_mode_profile",
            "enter_show_mode", "exit_show_mode", "show_mode_exit", "show_exit_code_prompt", "set_praisecharts_developer_key",
            // These open macOS panels or hide windows in front of the person at this Mac.
            "request_permission", "open_privacy_settings", "open_file_chooser", "show_media_in_finder", "set_app_visibility",
        ]
        if blockedNames.contains(name) { return false }
        return name.split(separator: "_").allSatisfy { !blockedWords.contains(String($0)) }
    }

    private func runRemote(_ message: JSONRecord, on task: URLSessionWebSocketTask) async {
        guard let store else { return }
        let name = message["name"] as? String ?? ""
        var reply: JSONRecord = ["type": "result", "id": message["id"] ?? "", "reply_to": message["reply_to"] ?? "", "ok": false]
        if !account.settings.remoteControl {
            reply["error"] = "Screens Web can't run this computer. Turn on Let others run this Mac in Settings › Remote Control."
        } else if !Self.remoteAllowed(name) {
            reply["error"] = "\(name) can only be used on the computer itself."
        } else {
            do {
                // It asked for this Mac, even while the operator here is running another.
                let result = try await ThisMac.$only.withValue(true) {
                    try await store.performAsync(name, message["args"] as? JSONRecord ?? [:], source: "remote: \(message["from"] as? String ?? "browser")")
                }
                reply["ok"] = true
                reply["result"] = JSONSerialization.isValidJSONObject(result) ? result : [:]
            } catch {
                reply["error"] = error.localizedDescription
            }
        }
        if let data = try? JSONSerialization.data(withJSONObject: reply) { task.send(.string(String(decoding: data, as: UTF8.self))) { _ in } }
    }

    /// Shares what each display shows, so Screens Web can follow along. Only while it may run this Mac.
    private func publishLive() {
        guard account.settings.remoteControl, let socket, let store else { return }
        let state: JSONRecord = [
            "service_id": store.service.id,
            "playback_slide_id": store.session.currentServicePlaybackSlideID ?? NSNull(),
            "outputs": MacDisplays.shared.ofThisMac(store.ownOutputs).map { output -> JSONRecord in
                ["id": output.id, "name": output.name, "content_summary": output.contentSummary,
                 "layers": LiveChannel.allCases.filter(output.isActive).map(\.rawValue),
                 "slide_id": output.live?.slide.id ?? NSNull()]
            },
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: ["type": "live", "state": state], options: .sortedKeys) else { return }
        let text = String(decoding: data, as: UTF8.self)
        guard text != lastLive else { return }
        lastLive = text
        socket.send(.string(text)) { _ in }
    }
}
