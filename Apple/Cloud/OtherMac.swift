import Combine
import Foundation

/// A Mac in the open workspace that lets others run it.
struct RunnableMac: Identifiable, Equatable {
    let id: String
    let name: String
    let person: String

    init(id: String, name: String, person: String) {
        self.id = id
        self.name = name
        self.person = person
    }

    init?(_ record: JSONRecord) {
        // A Mac with an older Screens can be run from Screens Web only.
        guard let id = record["id"] as? String, record["runs"] as? Bool == true else { return nil }
        self.id = id
        name = record["name"] as? String ?? "Mac"
        person = record["person"] as? String ?? ""
    }
}

/// Runs another Mac's service from this one, as if sitting at it. While it does, the Display panel and the live
/// controls show what is live there, and every command that runs a service goes there. Editing still happens here and
/// syncs through the workspace. This Mac's own displays, music and automation carry on untouched.
///
/// The other Mac decides everything: it answers only while its switch in Settings › Remote Control is on, runs only
/// `ElsewhereCommands`, and can end it at any moment. If the connection drops, it keeps showing what was up.
///
/// A Mac that is off can be chosen too, to prepare its displays: their Looks, layouts and screens save to the workspace as
/// always, and live commands only show a preview here. Nothing is sent to it, and it is never run until the operator says so.
@MainActor
final class OtherMac: ObservableObject, ElsewhereRunner {
    static let shared = OtherMac()

    enum Connection: String, CaseIterable { case connecting, running, lost, off }

    /// What the menu says about a Mac.
    enum Presence: String, CaseIterable {
        /// It can be run from here now.
        case on
        /// It has this workspace open, but can't be run from here: its switch is off, or its Screens is older.
        case closed
        case off
    }

    /// Macs that can be run from here now.
    @Published private(set) var available: [RunnableMac] = []
    /// Every computer with this workspace open now.
    @Published private(set) var here: Set<String> = []
    /// The Mac being run, or nil while this one is.
    @Published private(set) var mac: RunnableMac?
    @Published private(set) var connection = Connection.connecting
    @Published private(set) var report: OtherMacReport?
    /// Others running the same Mac now.
    @Published private(set) var others: [String] = []

    private weak var store: StudioStore?
    private var answers: [String: (Result<JSONRecord, Error>) -> Void] = [:]
    private var sending: Task<Void, Never>?
    private var heard = Date.distantPast
    private var heartbeat: Task<Void, Never>?
    /// Images and videos in this Mac's library by ID, to fill in what is live there, and the edit they were read at.
    private var library: (edits: Int, media: [String: MediaAsset])?
    private var sync: WorkspaceSync { .shared }

    private static let quiet: TimeInterval = 25
    private static let patience: UInt64 = 20_000_000_000

    func start(store: StudioStore) {
        self.store = store
        store.elsewhereRunner = self
    }

    // MARK: Choosing

    /// Every other Mac in the organization, on or off, as the menu at the top of the Display panel lists them.
    var choices: [RunnableMac] {
        guard MacDisplays.shared.applies else { return [] }
        let own = CloudAccount.shared.settings.computerID
        var all = available
        let known = KnownScreens.shared.computers.map { RunnableMac(id: $0.id, name: $0.name, person: $0.person ?? "") }
        for choice in known + [mac].compactMap({ $0 }) where choice.id != own && !all.contains(where: { $0.id == choice.id }) { all.append(choice) }
        return all.sorted { ($0.name.localizedLowercase, $0.id) < ($1.name.localizedLowercase, $1.id) }
    }

    func presence(_ id: String) -> Presence {
        available.contains { $0.id == id } ? .on : here.contains(id) ? .closed : .off
    }

    /// Chooses a Mac: runs it while it can be run, or prepares its displays while it can't or when asked to only prepare.
    func run(_ id: String, preparing: Bool = false) throws {
        guard let chosen = choices.first(where: { $0.id == id }) else { throw StudioError("Choose a Mac from get_running_mac.") }
        let runs = presence(id) == .on && !preparing
        if chosen.id == mac?.id, runs == (connection != .off) { return }
        stop()
        mac = chosen
        connection = runs ? .connecting : .off
        // Its displays, with nothing on them until it says what is live.
        store?.showElsewhere(ElsewhereShow(), preparing: !runs)
        MacDisplays.shared.update()
        guard runs else { return }
        heard = Date()
        send(["kind": "join"])
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard let self, !Task.isCancelled else { return }
                self.beat()
            }
        }
    }

    /// Goes back to this Mac. The other one keeps showing what is up.
    func stop() {
        guard let mac else { return }
        if connection != .off, presence(mac.id) == .on { send(["kind": "leave"]) }
        leave()
    }

    private func leave() {
        heartbeat?.cancel()
        heartbeat = nil
        mac = nil
        report = nil
        others = []
        OtherMacVideo.shared.stop()
        store?.showElsewhere(nil)
        MacDisplays.shared.update()
        fail("This Mac stopped running the other one.")
    }

    private func fail(_ reason: String) {
        let waiting = answers
        answers = [:]
        for done in waiting.values { done(.failure(StudioError(reason))) }
    }

    private func beat() {
        guard let mac else { return }
        if connection != .lost, Date().timeIntervalSince(heard) > Self.quiet { lose() }
        // Nothing is sent to a Mac that is off. The cloud says when it is back.
        guard presence(mac.id) == .on else { return }
        send(["kind": connection == .running ? "here" : "join"])
        // A picture may have downloaded since the last report.
        if connection == .running, let report { show(report) }
    }

    private func lose() {
        guard let mac else { return }
        connection = .lost
        OtherMacVideo.shared.stop()
        fail("The connection to \(mac.name) was lost. It keeps showing what was up.")
    }

    // MARK: Messages

    /// The Macs that can be run changed, or the connection to the cloud did.
    func takeComputers(_ records: [JSONRecord], here ids: [String]?) {
        let found = records.compactMap(RunnableMac.init).filter { $0.id != CloudAccount.shared.settings.computerID }
        if found != available { available = found }
        let now = Set(ids ?? found.map(\.id))
        if now != here { here = now }
        let known = Set(KnownScreens.shared.computers.map(\.id))
        if !now.isSubset(of: known) { Task { try? await KnownScreens.shared.refresh() } }
        guard let mac, connection != .off else { return }
        let on = found.contains { $0.id == mac.id }
        // One that was being run when the connection dropped carries on by itself. One being prepared waits for Run It.
        if on, connection != .running { heard = Date(); send(["kind": "join"]) }
        if !on, connection != .lost { lose() }
    }

    func disconnected() {
        available = []
        here = []
        if mac != nil, connection != .lost, connection != .off { lose() }
    }

    func send(_ body: JSONRecord) {
        guard let mac else { return }
        sync.send(body, to: mac.id)
    }

    /// The Mac being run isn't connected.
    func gone(_ id: String) { if id == mac?.id, connection != .lost, connection != .off { lose() } }

    func take(_ body: JSONRecord, from id: String) {
        guard let mac, mac.id == id, connection != .off else { return }
        heard = Date()
        switch body["kind"] as? String {
        case "report":
            do {
                let next = try OtherMacReport.unpack(body["report"] as? String ?? "")
                connection = .running
                follow(next, after: report)
                report = next
                show(next)
                OtherMacVideo.shared.refresh()
            } catch {
                send(["kind": "leave"])
                leave()
                ServiceFiles.shared.issue = "\(mac.name) has a different version of Screens. Update Screens on both Macs, then try again."
            }
        case "here":
            let names = body["others"] as? [String] ?? []
            if names != others { others = names }
        case "done":
            guard let answer = answers.removeValue(forKey: body["id"] as? String ?? "") else { return }
            if body["ok"] as? Bool == true { answer(.success(body["result"] as? JSONRecord ?? [:])) }
            else { answer(.failure(StudioError(body["error"] as? String ?? "\(mac.name) couldn't do that."))) }
        case "ended":
            leave()
            ServiceFiles.shared.issue = body["reason"] as? String ?? "\(mac.name) stopped being run from here."
        case "video":
            OtherMacVideo.shared.take(body)
        default: break
        }
    }

    /// Opens the service that Mac has open and moves to the slide it took, as its own window does. The operator's own
    /// place is left alone while they edit.
    private func follow(_ next: OtherMacReport, after last: OtherMacReport?) {
        guard let store, last == nil || [.run, .show].contains(DeskNavigation.shared.destination) else { return }
        ThisMac.$only.withValue(true) {
            if next.serviceID != last?.serviceID, next.serviceID != store.service.id { _ = try? store.perform("open_library_service", ["service_id": next.serviceID]) }
            if let place = next.show.servicePlayback, place.takeID != last?.show.servicePlayback?.takeID, place.serviceID == store.service.id {
                _ = try? store.perform("select_slide", ["slide_id": place.slideID])
            }
        }
    }

    private func show(_ report: OtherMacReport) {
        guard let store else { return }
        if library?.edits != store.editsMade || report.show.missesMedia(in: library?.media ?? [:]) {
            library = (store.editsMade, store.session.mediaByID)
        }
        let media = library?.media ?? [:]
        var show = report.show
        show.changeMedia { asset in
            if let own = media[asset.id] {
                asset.data = own.data
                asset.path = own.path
                asset.cloudMissing = own.cloudMissing
            } else {
                asset.cloudMissing = true
            }
        }
        store.showElsewhere(show)
    }

    // MARK: Commands

    func handles(_ name: String, _ args: JSONRecord) -> Bool {
        guard mac != nil, ElsewhereCommands.names.contains(name) else { return false }
        // Settings › Inputs is this Mac's own.
        if connection == .off, ElsewhereCommands.alwaysHere.contains(name) { return false }
        if name == "update_audio_input" { return report?.audioInputs.contains { $0.id == args["audio_input_id"] as? String } == true }
        return true
    }

    func send(_ name: String, _ args: JSONRecord) throws {
        if connection == .off { try rehearse(name, args); return }
        try begin(name, args) { if case .failure(let error) = $0 { ServiceFiles.shared.issue = error.localizedDescription } }
    }

    func run(_ name: String, _ args: JSONRecord) async throws -> JSONRecord {
        if connection == .off { return try rehearse(name, args) }
        return try await withCheckedThrowingContinuation { done in
            do { try begin(name, args) { done.resume(with: $0) } } catch { done.resume(throwing: error) }
        }
    }

    /// The chosen Mac is off, so the command shows a preview here and nothing is sent.
    @discardableResult
    private func rehearse(_ name: String, _ args: JSONRecord) throws -> JSONRecord {
        guard let mac, let store else { throw StudioError("Choose a Mac to run.") }
        guard PresentationCommands.named[name] != nil, !ElsewhereCommands.needEquipment.contains(name) else {
            throw StudioError(presence(mac.id) == .off ? "\(mac.name) is off. This works when it's on." : "This works while you run \(mac.name). You're only preparing its displays.")
        }
        return try store.rehearse(name, args)
    }

    /// Sends a command at once, or straight after the edits it may depend on have gone out, keeping the order.
    private func begin(_ name: String, _ args: JSONRecord, done: @escaping (Result<JSONRecord, Error>) -> Void) throws {
        guard let mac, let store else { throw StudioError("Choose a Mac to run.") }
        switch connection {
        case .running: break
        case .connecting: throw StudioError("Still connecting to \(mac.name). Try again in a moment.")
        case .lost: throw StudioError("The connection to \(mac.name) was lost. It keeps showing what was up.")
        case .off: return done(.failure(StudioError("\(mac.name) is off.")))
        }
        guard JSONSerialization.isValidJSONObject(args) else { throw StudioError("\(name) can't be sent to another Mac.") }
        let id = UUID().uuidString
        answers[id] = done
        var message: JSONRecord = ["kind": "do", "id": id, "name": name, "args": args]
        if ElsewhereCommands.inService.contains(name) { message["service_id"] = store.service.id }
        if sending == nil, !sync.hasUnsentEdits {
            message["seq"] = sync.seq
            send(message)
        } else {
            let before = sending
            sending = Task { [weak self] in
                await before?.value
                guard let self else { return }
                await self.sync.sendEdits()
                message["seq"] = self.sync.seq
                // Only to the Mac it was meant for, if the operator has moved on since.
                if self.answers[id] != nil, self.mac?.id == mac.id { self.send(message) }
            }
            let latest = sending
            Task { await latest?.value; if sending == latest { sending = nil } }
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.patience)
            self?.answers.removeValue(forKey: id)?(.failure(StudioError("\(mac.name) didn't answer. Check the display before trying again.")))
        }
    }

    // MARK: State

    /// What the Display panel shows about which Mac is being run, for get_running_mac.
    var statusRecord: JSONRecord {
        var record: JSONRecord = ["available": available.map { ["computer_id": $0.id, "name": $0.name, "person": $0.person] }, "others": others,
                                  "computers": choices.map { ["computer_id": $0.id, "name": $0.name, "person": $0.person, "presence": presence($0.id).rawValue] },
                                  "display_ids": store?.outputs.map(\.id) ?? [], "messages_sent": sync.messagesSent]
        record["preview_display_id"] = store?.standInOutputID
        guard let mac else { return record }
        record["computer_id"] = mac.id
        record["name"] = mac.name
        record["connection"] = connection.rawValue
        guard let report else { return record }
        record["service_id"] = report.serviceID
        record["open_displays"] = report.routes
        record["music_playing"] = report.music.playing
        record["track"] = report.music.trackName
        record["music_level"] = report.musicLevel
        record["streaming"] = report.broadcast.streaming
        record["recording"] = report.broadcast.recording
        record["shares_video"] = report.sharesVideo
        record["video"] = OtherMacVideo.shared.state.rawValue
        record["video_notice"] = OtherMacVideo.shared.notice
        record["video_inputs"] = report.videoInputs.map { input -> JSONRecord in
            ["video_input_id": input.id, "name": input.name, "connected": report.connectedInputIDs.contains(input.id), "on": report.inputsShowing[input.id] ?? []]
        }
        record["audio_inputs"] = report.audioInputs.map { input -> JSONRecord in
            ["audio_input_id": input.id, "name": input.name, "mode": input.mode.rawValue, "level_db": input.sound.levelDB, "playing": report.inputStates[input.id]?.on ?? false]
        }
        return record
    }
}

private extension ElsewhereShow {
    /// Something live there isn't among the images and videos read from this library.
    func missesMedia(in library: [String: MediaAsset]) -> Bool {
        var missing = false
        var copy = self
        copy.changeMedia { if library[$0.id].map({ $0.cloudMissing == true }) ?? true { missing = true } }
        return missing
    }
}

private extension StudioSession {
    /// Every image and video in the library by ID, with its bytes.
    var mediaByID: [String: MediaAsset] {
        var found: [String: MediaAsset] = [:]
        func add(_ media: [MediaAsset]) { for asset in media where found[asset.id] == nil || found[asset.id]?.cloudMissing == true { found[asset.id] = asset } }
        add(service.media)
        for plan in archivedServices ?? [] { add(plan.media) }
        for saved in savedPresentations ?? [] { add(saved.media) }
        for theme in presentationThemeLibrary ?? [] { add(theme.media) }
        add([showSetup.logo, ShowSetup.defaultLogo].compactMap { $0 })
        return found
    }
}
