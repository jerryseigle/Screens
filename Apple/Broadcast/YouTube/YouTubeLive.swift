import Foundation

/// A live stream on YouTube from Start stream to End stream: the details viewers see, the broadcast made on the
/// channel, sending the picture to it, how many are watching, the chat, and ending it.
@MainActor
final class YouTubeLive: ObservableObject {
    static let shared = YouTubeLive()

    enum Phase: String, CaseIterable {
        case idle, preparing, starting, ready, live, ending
        var title: String {
            switch self {
            case .idle: "Off"
            case .preparing: "Getting YouTube ready"
            case .starting: "Waiting for YouTube to go live"
            case .ready: "Ready to go live"
            case .live: "Live on YouTube"
            case .ending: "Ending on YouTube"
            }
        }
    }

    /// What is open over the Live page: the details of a new broadcast, the details of one already scheduled, or the
    /// question before a stream ends or a scheduled broadcast is deleted.
    enum Sheet: String, CaseIterable { case none, start, edit, end, delete }

    /// A broadcast that is, or may still be, open on YouTube. It is kept until YouTube says it ended, so a crash or a
    /// lost connection never leaves one running unnoticed.
    struct Running: Codable, Equatable {
        var broadcast: YouTubeAPI.Broadcast
        /// Screens made it, so one that never went live is removed rather than left on the channel.
        var madeHere: Bool
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var running: Running? { didSet { remember(running, Self.runningKey) } }
    /// The title, description and other details every stream starts from, set in Settings › Streaming.
    @Published private(set) var usual: StreamDetails { didSet { remember(usual, Self.detailsKey) } }
    /// What the open sheet, or the next stream, will use. It goes back to the usual details afterward, so a special
    /// service's title never turns up the week after.
    @Published private(set) var details: StreamDetails
    /// The day and time chosen in the sheet for a broadcast that starts later. Nil starts now.
    @Published private(set) var starts: Date?
    /// Broadcasts already on the channel, read when the start sheet opens.
    @Published private(set) var waiting: [YouTubeAPI.Broadcast] = []
    @Published private(set) var loadingWaiting = false
    /// A broadcast is being scheduled, changed or deleted on YouTube.
    @Published private(set) var working = false
    /// The broadcast already on YouTube to stream to. Nil makes a new one from the details.
    @Published private(set) var chosenBroadcastID: String?
    @Published private(set) var sheet = Sheet.none
    @Published private(set) var viewers: Int?
    /// Something worth knowing that didn't stop the stream.
    @Published private(set) var note = ""
    @Published private(set) var chatWindowOpen = false
    @Published private(set) var sendingMessage = false

    var api: YouTubeAPI
    var account: YouTubeAccount { api.account }
    /// Set by the operator window, which can open other windows.
    var openChatWindow: (() -> Void)?
    var closeChatWindow: (() -> Void)?
    private let defaults: UserDefaults
    private weak var broadcast: BroadcastCoordinator?
    private weak var store: StudioStore?
    private var attempt = UUID()
    private var watching: Task<Void, Never>?

    private static let detailsKey = "broadcast.youtube.details"
    private static let runningKey = "broadcast.youtube.running"
    private static let ingestKey = "broadcast.youtube.stream"

    init(account: YouTubeAccount = .shared, defaults: UserDefaults = ScreensPreferences.current) {
        api = YouTubeAPI(account: account)
        self.defaults = defaults
        func saved<T: Decodable>(_ key: String, _ type: T.Type) -> T? { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) } }
        let usual = saved(Self.detailsKey, StreamDetails.self) ?? StreamDetails()
        self.usual = usual
        details = usual
        running = saved(Self.runningKey, Running.self)
    }

    private func remember<T: Encodable>(_ value: T?, _ key: String) {
        if let value, let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    /// A broadcast from an earlier stream that YouTube may still have open.
    var unfinished: Running? { phase == .idle ? running : nil }
    var chatID: String? { phase == .live || phase == .starting || phase == .ready ? running?.broadcast.chatID : nil }

    // MARK: Starting and ending

    /// A broadcast on the channel and where to send its picture.
    struct Prepared {
        var broadcast: YouTubeAPI.Broadcast
        var ingest: YouTubeAPI.Ingest
        var made: Bool
        fileprivate var attempt: UUID
    }

    /// The broadcast scheduled for about now, which Start stream uses without being asked: from three hours before it
    /// starts until two hours after.
    var due: YouTubeAPI.Broadcast? {
        waiting.first { broadcast in
            guard !broadcast.isLive, let starts = broadcast.starts else { return false }
            return (-3 * 3600.0 ... 2 * 3600.0).contains(Date().timeIntervalSince(starts))
        }
    }

    /// Makes the broadcast, or finds the one chosen, and points it at Screens' stream key. Nothing is sent yet. With no
    /// sheet to choose in, a broadcast scheduled for about now is the one used.
    func prepare(broadcastID: String?, findingDue: Bool) async throws -> Prepared {
        guard phase == .idle else { throw StudioError("A stream is already starting or running.") }
        guard account.signedIn else { throw StudioError("Sign in to YouTube in Settings › Streaming, or turn YouTube off.") }
        let id = UUID()
        attempt = id
        phase = .preparing
        note = ""
        viewers = nil
        var made: YouTubeAPI.Broadcast?
        do {
            var existing = broadcastID ?? chosenBroadcastID
            if existing == nil, findingDue {
                try await refreshWaiting()
                existing = due?.id
            }
            let next: YouTubeAPI.Broadcast
            let ingest: YouTubeAPI.Ingest
            if let existing {
                guard let found = try await api.broadcast(existing), !["complete", "revoked"].contains(found.status) else {
                    throw StudioError("That broadcast has ended. Choose another, or make a new one.")
                }
                next = found
                ingest = try await destination(for: found)
            } else {
                let ready = try details.ready()
                next = try await api.makeBroadcast(ready)
                made = next
                await finishDetails(ready, of: next.id)
                ingest = try await ownIngest()
                try await api.bind(next.id, to: ingest.id)
            }
            guard attempt == id else { throw StudioError("The stream was ended before it started.") }
            return Prepared(broadcast: next, ingest: ingest, made: made != nil || (running?.madeHere == true && running?.broadcast.id == next.id), attempt: id)
        } catch {
            if let made { Task { try? await api.delete(made.id) } }
            if attempt == id { phase = .idle }
            throw error
        }
    }

    /// The stream works without its category and picture, so a refusal of either only leaves a note.
    private func finishDetails(_ details: StreamDetails, of id: String, category: Bool = true) async {
        note = ""
        if category {
            do { try await api.setCategory(details, of: id) } catch { note = "YouTube didn't take the category. You can change it in YouTube Studio." }
        }
        guard let picture = details.picture else { return }
        guard let file = StreamPictures.file(picture) else { note = "The picture isn't on this Mac, so YouTube chose its own. Choose it again in Settings › Streaming."; return }
        do { try await api.setPicture(file, of: id) }
        catch { note = "YouTube didn't take the picture. It asks channels to verify a phone number first, at youtube.com/verify." }
    }

    /// The picture is on its way, so follow the broadcast until it is live.
    func began(_ prepared: Prepared) {
        running = Running(broadcast: prepared.broadcast, madeHere: prepared.made)
        phase = .starting
        chosenBroadcastID = nil
        sheet = .none
        watch(prepared.broadcast.id, prepared.attempt, automatically: details.goLiveAutomatically && !waitsForSomeone.contains(prepared.broadcast.id))
        details = usual
    }

    /// Broadcasts scheduled with Go live as soon as the picture arrives turned off, which is remembered until their day.
    private var waitsForSomeone: [String] {
        get { defaults.stringArray(forKey: "broadcast.youtube.waits_for_someone") ?? [] }
        set { defaults.set(Array(newValue.suffix(50)), forKey: "broadcast.youtube.waits_for_someone") }
    }

    /// Something else stopped the stream from starting, so a broadcast made for it isn't left on the channel.
    func abandon(_ prepared: Prepared) {
        if prepared.made, running?.broadcast.id != prepared.broadcast.id { Task { try? await api.delete(prepared.broadcast.id) } }
        if attempt == prepared.attempt { phase = .idle }
    }

    /// A stream that YouTube had no part in has started.
    func startedElsewhere() {
        sheet = .none
        details = usual
    }

    /// A broadcast made on YouTube keeps the stream key it was given. One without a key gets Screens' own.
    private func destination(for broadcast: YouTubeAPI.Broadcast) async throws -> YouTubeAPI.Ingest {
        if let bound = broadcast.streamID, let ingest = try await api.ingest(bound) { return ingest }
        let ingest = try await ownIngest()
        try await api.bind(broadcast.id, to: ingest.id)
        return ingest
    }

    /// The same stream key every time, made once for this computer on each channel.
    private func ownIngest() async throws -> YouTubeAPI.Ingest {
        let key = Self.ingestKey + "." + (account.channel?.id ?? "")
        if let id = defaults.string(forKey: key), let ingest = try await api.ingest(id) { return ingest }
        let ingest = try await api.makeIngest()
        defaults.set(ingest.id, forKey: key)
        return ingest
    }

    /// Follows the broadcast until it is live, then checks how many are watching every two minutes.
    private func watch(_ id: String, _ attempt: UUID, automatically: Bool) {
        watching?.cancel()
        watching = Task { [weak self] in
            var sending = 0
            while !Task.isCancelled {
                guard let self, self.attempt == attempt else { return }
                try? await Task.sleep(for: self.phase == .live ? .seconds(120) : sending < 24 ? .seconds(5) : .seconds(30))
                guard !Task.isCancelled, self.attempt == attempt else { return }
                if self.phase == .live {
                    if let seen = try? await self.api.viewers(id), self.attempt == attempt { self.viewers = seen.ended ? nil : seen.count }
                    continue
                }
                guard self.sending, let found = try? await self.api.broadcast(id), self.attempt == attempt else { continue }
                sending += 1
                self.running?.broadcast = found
                if found.status == "live" {
                    self.phase = .live
                    if let seen = try? await self.api.viewers(id), self.attempt == attempt { self.viewers = seen.count }
                } else if ["complete", "revoked"].contains(found.status) {
                    self.note = "This broadcast was ended on YouTube. End the stream here and start a new one."
                } else if !automatically {
                    if self.phase == .starting { self.phase = .ready }
                } else if sending > 3, found.status == "ready" || found.status == "testing" {
                    // A broadcast made on YouTube may be set to wait for someone to press Go live.
                    do { try await self.api.move(id, to: "live") } catch {
                        if found.status == "ready" { try? await self.api.move(id, to: "testing") }
                    }
                }
            }
        }
    }

    /// The picture is reaching YouTube.
    private var sending: Bool {
        guard let destination = StreamDestinations.shared.signedIn(.youTube) else { return false }
        return broadcast?.connection(destination.id)?.isSending == true
    }

    /// Takes the broadcast live when it was set to wait for someone.
    private func goLive() async throws {
        guard let running, phase == .ready || phase == .starting else { throw StudioError("Start a stream on YouTube first.") }
        guard sending else { throw StudioError("Wait for the picture to reach YouTube, then try again.") }
        // Some broadcasts made on YouTube have a preview step that comes first.
        do { try await api.move(running.broadcast.id, to: "live") }
        catch let refused as YouTubeAPI.Refused where refused.reason == "invalidTransition" {
            try await api.move(running.broadcast.id, to: "testing")
            try await Task.sleep(for: .seconds(6))
            try await api.move(running.broadcast.id, to: "live")
        }
        phase = .live
    }

    /// Every connection stopped for good. The broadcast stays open, and the Live page offers to go on with it or end it.
    private func streamLost() {
        attempt = UUID()
        watching?.cancel()
        watching = nil
        viewers = nil
        if phase != .ending { phase = .idle }
    }

    private func streamEnded() {
        attempt = UUID()
        watching?.cancel()
        watching = nil
        viewers = nil
        sheet = .none
        guard running != nil, phase == .starting || phase == .ready || phase == .live else {
            if phase != .ending { phase = .idle }
            return
        }
        Task { try? await finish() }
    }

    /// Ends the broadcast on YouTube. Without the internet it stays in `running`, and the Live page offers to end it later.
    func finish() async throws {
        guard let ending = running, phase != .ending else { return }
        guard broadcast?.streaming != true else { throw StudioError("End the stream first.") }
        phase = .ending
        defer { phase = .idle }
        do {
            // Going live takes YouTube a few seconds, and it can't end until that is done.
            for _ in 0..<12 {
                guard let now = try await api.broadcast(ending.broadcast.id), !["complete", "revoked"].contains(now.status) else { break }
                if now.status == "live" || now.status == "testing" { try await api.move(now.id, to: "complete"); break }
                if now.status == "liveStarting" || now.status == "testStarting" { try await Task.sleep(for: .seconds(5)); continue }
                if ending.madeHere { try await api.delete(now.id) }
                break
            }
            if running == ending { running = nil }
            note = ""
        } catch {
            note = "YouTube may still show this stream. " + error.localizedDescription
            throw error
        }
    }

    // MARK: Choices before starting

    func use(_ setupID: String, in store: StudioStore) throws {
        guard let setup = store.showSetup.streamSetups.first(where: { $0.id == setupID }) else { throw StudioError("Choose a setup from list_stream_setups.") }
        details = setup.details
        chosenBroadcastID = nil
    }

    /// Details changed in the sheet. Whether streams are made for kids is the same every week, so the first answer is kept.
    private func change(_ next: StreamDetails) {
        if next != details { details = next }
        if usual.madeForKids == nil, let answer = next.madeForKids { usual.madeForKids = answer }
    }

    private func refreshWaiting() async throws {
        loadingWaiting = true
        defer { loadingWaiting = false }
        waiting = try await api.waiting()
        if let chosen = chosenBroadcastID, !waiting.contains(where: { $0.id == chosen }) { chosenBroadcastID = nil }
    }

    private func show(_ next: Sheet, _ id: String?) throws {
        let chosen = try id.flatMap { $0.isEmpty ? nil : $0 }.map { id in
            guard let found = waiting.first(where: { $0.id == id }) else { throw StudioError("Choose a broadcast from list_youtube_broadcasts.") }
            return found
        }
        switch next {
        case .none, .end: break
        case .start:
            details = usual
            starts = nil
            chosenBroadcastID = chosen?.id
            // One scheduled for about now is already picked when the sheet opens.
            if account.signedIn { Task { if (try? await refreshWaiting()) != nil, sheet == .start, id == nil, chosenBroadcastID == nil, details == usual, starts == nil { chosenBroadcastID = due?.id } } }
        case .edit, .delete:
            guard let chosen else { throw StudioError("Choose the broadcast with broadcast_id.") }
            guard next == .delete || !chosen.isLive else { throw StudioError("That broadcast is live. Change it in YouTube Studio.") }
            chosenBroadcastID = chosen.id
            details = usual
            details.title = chosen.title
            details.description = chosen.description ?? ""
            details.privacy = .init(rawValue: chosen.privacy) ?? .everyone
            details.madeForKids = chosen.madeForKids
            details.picture = nil
            starts = chosen.starts ?? Self.nextHour
        }
        broadcast?.controlIssue = nil
        sheet = next
        if next == .none { chosenBroadcastID = nil; starts = nil; details = usual }
    }

    /// The time a new scheduled broadcast starts with: the next full hour, at least half an hour away.
    static var nextHour: Date { Date(timeIntervalSince1970: ((Date().timeIntervalSince1970 + 1800) / 3600).rounded(.up) * 3600) }

    private static func date(_ text: String) throws -> Date {
        guard let date = (try? Date(text, strategy: .iso8601)) ?? ISO8601DateFormatter().date(from: text) else { throw StudioError("Give the time in ISO 8601, such as 2026-12-20T10:00:00-05:00.") }
        return date
    }

    private func ahead(_ date: Date?) throws -> Date {
        guard let date, date > Date() else { throw StudioError("Choose a time that hasn't passed.") }
        return date
    }

    private func schedule() async throws {
        guard account.signedIn else { throw StudioError("Sign in to YouTube in Settings › Streaming to schedule a broadcast.") }
        let starts = try ahead(starts)
        let ready = try details.ready(on: starts)
        working = true
        defer { working = false }
        let made = try await api.makeBroadcast(ready, starts: starts)
        if !ready.goLiveAutomatically { waitsForSomeone.append(made.id) }
        await finishDetails(ready, of: made.id)
        waiting = (waiting + [made]).sorted { ($0.starts ?? .distantFuture) < ($1.starts ?? .distantFuture) }
        try show(.none, nil)
    }

    private func saveEdit(_ id: String) async throws {
        guard let old = waiting.first(where: { $0.id == id }) else { throw StudioError("Choose a broadcast from list_youtube_broadcasts.") }
        // A time that was already there can stay, even when the broadcast is running late.
        let starts = starts == old.starts ? starts ?? Self.nextHour : try ahead(starts)
        let ready = try details.ready(on: starts)
        working = true
        defer { working = false }
        let changed = try await api.change(id, ready, starts: starts)
        await finishDetails(ready, of: id, category: false)
        waiting = waiting.map { $0.id == id ? changed : $0 }
        try show(.none, nil)
    }

    func chatWindowAppeared(_ open: Bool) { chatWindowOpen = open }

    // MARK: Commands

    var statusRecord: JSONRecord {
        var record: JSONRecord = [
            "available": account.available, "signed_in": account.signedIn, "sign_in_ended": account.expired, "signing_in": account.signingIn,
            "phase": phase.rawValue, "status_text": phase.title, "details": details.record, "usual_details": usual.record, "working": working, "sheet": sheet.rawValue, "note": note,
            "chat_available": chatID != nil, "chat_window_open": chatWindowOpen
        ]
        record["channel"] = account.channel?.title
        record["broadcast"] = running?.broadcast.record
        record["unfinished"] = unfinished != nil
        record["chosen_broadcast_id"] = chosenBroadcastID
        record["viewers"] = viewers
        record["starts"] = starts.map { ISO8601DateFormatter().string(from: $0) }
        record["problem"] = account.problem
        return record
    }

    func register(in store: StudioStore, broadcast: BroadcastCoordinator) {
        self.store = store
        self.broadcast = broadcast
        broadcast.onStreamEnded = { [weak self] in self?.streamEnded() }
        broadcast.onStreamLost = { [weak self] in self?.streamLost() }
        let none = CommandField.structure([])
        let ack = PresentationCommands.ack
        let broadcastFields = CommandField.structure([
            CommandField("id", "string", "Broadcast ID."), CommandField("title", "string", "Its title."), CommandField("status", "string", "Where it is: created, ready, testing, live or complete."),
            CommandField("privacy", "string", "Who can watch."), CommandField("made_for_kids", "boolean", "It is made for kids, so it has no chat."),
            CommandField("watch_url", "string", "Where viewers watch it."), CommandField("starts", "string", "When it is scheduled.", required: false),
            CommandField("description", "string", "The description under it.")
        ])
        let status = CommandField.structure([
            CommandField("available", "boolean", "This copy of Screens can sign in to YouTube."),
            CommandField("signed_in", "boolean", "A channel is signed in."),
            CommandField("sign_in_ended", "boolean", "Google no longer accepts the sign-in, so someone signs in again."),
            CommandField("signing_in", "boolean", "A sign-in page is open in the browser."),
            CommandField("channel", "string", "The channel's name.", required: false),
            CommandField("phase", "string", "Where the stream is on YouTube.", choices: Phase.allCases.map(\.rawValue)),
            CommandField("status_text", "string", "The same, as the Live page says it."),
            CommandField("broadcast", schema: broadcastFields, required: false),
            CommandField("unfinished", "boolean", "The broadcast is from an earlier stream and may still be open on YouTube."),
            CommandField("details", schema: StreamDetails.schema),
            CommandField("usual_details", schema: StreamDetails.schema),
            CommandField("starts", "string", "The day and time chosen in the sheet for a broadcast that starts later.", required: false),
            CommandField("working", "boolean", "A broadcast is being scheduled, changed or deleted on YouTube."),
            CommandField("chosen_broadcast_id", "string", "The broadcast on YouTube picked in the start sheet.", required: false),
            CommandField("sheet", "string", "The sheet open on the Live page.", choices: Sheet.allCases.map(\.rawValue)),
            CommandField("viewers", "integer", "How many are watching, as of the last two minutes.", required: false),
            CommandField("problem", "string", "Why signing in or out from Settings failed, while its alert is open (dismiss_youtube_problem).", required: false),
            CommandField("note", "string", "Something that went wrong without stopping the stream, or empty."),
            CommandField("chat_available", "boolean", "The stream has a chat."),
            CommandField("chat_window_open", "boolean", "The chat is open in its own window.")
        ])
        store.registerNativeTool(name: "get_youtube_status", description: "Read the YouTube side of streaming: the channel signed in, the usual details and the ones the next stream uses, the broadcast that is running, how many are watching and what is open on the Live page.",
                                 inputs: none, outputSchema: status, readOnly: true) { [self] _ in statusRecord }
        store.registerNativeAsyncTool(name: "sign_in_youtube", description: "Open Google's sign-in page in the operator's browser to connect a YouTube channel, as Sign In does in Settings › Streaming. The operator signs in there, and Screens stays signed in afterward.",
                                      inputs: none, outputSchema: status) { [self] _ in
            if try await account.signIn() { StreamDestinations.shared.addSignedIn(.youTube) }
            return statusRecord
        }
        store.registerNativeTool(name: "cancel_youtube_sign_in", description: "Close the YouTube sign-in page that is open.", inputs: none, outputSchema: ack) { [self] _ in
            account.cancelSignIn()
            return ["ok": true]
        }
        store.registerNativeTool(name: "dismiss_youtube_problem", description: "Close the Couldn't sign in alert in Settings › Streaming, as its OK does.", inputs: none, outputSchema: ack) { [self] _ in
            account.dismissProblem()
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "sign_out_youtube", description: "Sign this computer out of YouTube and take away Screens' access to the channel. Broadcasts already on YouTube stay.",
                                      inputs: none, outputSchema: ack) { [self] _ in
            guard phase == .idle else { throw StudioError("End the stream before signing out.") }
            await account.signOut()
            StreamDestinations.shared.removeSignedIn(.youTube)
            waiting = []
            chosenBroadcastID = nil
            running = nil
            return ["ok": true]
        }
        store.registerNativeTool(name: "set_stream_details", description: "Change what viewers are told about the next stream only, as the sheet on the Live page does. setup_id starts from a saved setup; the other fields then change it. Afterward the usual details come back (set_usual_stream_details).",
                                 inputs: CommandField.structure([CommandField("setup_id", "string", "Saved stream setup to start from.", required: false)] + StreamDetails.fields), outputSchema: status) { [self] args in
            if let id = args["setup_id"] as? String { try use(id, in: store) }
            var next = details
            try next.apply(CommandValues(raw: args))
            change(next)
            return statusRecord
        }
        store.registerNativeTool(name: "set_usual_stream_details", description: "Change the title, description and other details every stream starts from, as Settings › Streaming does. from_sheet takes everything from the open sheet, as Use Every Time does.",
                                 inputs: CommandField.structure([CommandField("from_sheet", "boolean", "Use the details in the open sheet.", required: false)] + StreamDetails.fields), outputSchema: status) { [self] args in
            let same = details == usual
            var next = args["from_sheet"] as? Bool == true ? details : usual
            try next.apply(CommandValues(raw: args))
            if next != usual { usual = next }
            if same, sheet == .none || sheet == .end { details = next }
            return statusRecord
        }
        store.registerNativeAsyncTool(name: "list_youtube_broadcasts", description: "Read the broadcasts already on the YouTube channel that can still be streamed to: ones that are live and ones that are scheduled.",
                                      inputs: none, outputSchema: CommandField.structure([CommandField("broadcasts", "array", "Live ones first, then scheduled ones.", items: broadcastFields)])) { [self] _ in
            try await refreshWaiting()
            return ["broadcasts": waiting.map(\.record)]
        }
        store.registerNativeTool(name: "set_stream_sheet", description: "Open or close the sheet on the Live page: start asks for the details of a new broadcast, edit changes one that is scheduled, end asks before ending a stream and delete asks before deleting a scheduled broadcast. broadcast_id picks a broadcast already on YouTube, and an empty one goes back to making a new one. starts schedules the new broadcast instead of starting now.",
                                 inputs: CommandField.structure([
                                     CommandField("sheet", "string", "The sheet to show.", required: false, choices: Sheet.allCases.map(\.rawValue)),
                                     CommandField("broadcast_id", "string", "A broadcast from list_youtube_broadcasts, or empty.", required: false),
                                     CommandField("starts", "string", "When the broadcast starts, in ISO 8601, or empty to start now.", required: false)
                                 ]), outputSchema: status) { [self] args in
            let id = args["broadcast_id"] as? String
            if let next = (args["sheet"] as? String).flatMap(Sheet.init(rawValue:)) {
                guard next != .end || broadcast.streaming else { throw StudioError("No stream is running.") }
                try show(next, id)
            } else if let id {
                guard id.isEmpty || waiting.contains(where: { $0.id == id }) else { throw StudioError("Choose a broadcast from list_youtube_broadcasts.") }
                chosenBroadcastID = id.isEmpty ? nil : id
                starts = nil
            }
            if let text = args["starts"] as? String { starts = text.isEmpty ? nil : try Self.date(text) }
            return statusRecord
        }
        store.registerNativeAsyncTool(name: "schedule_youtube_broadcast", description: "Make a broadcast on YouTube for a day to come, so viewers can see it and set a reminder, as Schedule does in the sheet on the Live page. Start stream uses it by itself when its time is near. The details are the ones in get_youtube_status, with any given here.",
                                      inputs: CommandField.structure([CommandField("starts", "string", "When it starts, in ISO 8601. The sheet's own time when left out.", required: false),
                                                                      CommandField("setup_id", "string", "Saved stream setup to use.", required: false)] + StreamDetails.fields), outputSchema: status) { [self] args in
            if let id = args["setup_id"] as? String { try use(id, in: store) }
            var next = details
            try next.apply(CommandValues(raw: args))
            change(next)
            if let text = args["starts"] as? String { starts = try Self.date(text) }
            try await schedule()
            return statusRecord
        }
        store.registerNativeAsyncTool(name: "update_youtube_broadcast", description: "Change a scheduled broadcast's title, description, picture, audience or time on YouTube, as Save does in the edit sheet.",
                                      inputs: CommandField.structure([CommandField("broadcast_id", "string", "A broadcast from list_youtube_broadcasts."), CommandField("starts", "string", "When it starts, in ISO 8601.", required: false)]
                                                                     + StreamDetails.fields.filter { ["title", "description", "privacy", "made_for_kids", "picture_path"].contains($0.name) }), outputSchema: status) { [self] args in
            let id = args["broadcast_id"] as? String ?? ""
            if !waiting.contains(where: { $0.id == id }) { try await refreshWaiting() }
            if sheet != .edit || chosenBroadcastID != id { try show(.edit, id) }
            var next = details
            try next.apply(CommandValues(raw: args))
            details = next
            if let text = args["starts"] as? String { starts = try Self.date(text) }
            try await saveEdit(id)
            return statusRecord
        }
        store.registerNativeAsyncTool(name: "delete_youtube_broadcast", description: "Delete a scheduled broadcast from YouTube. It can't be undone, and people who set a reminder lose it. The Live page asks first.",
                                      inputs: CommandField.structure([CommandField("broadcast_id", "string", "A broadcast from list_youtube_broadcasts.")]), outputSchema: status) { [self] args in
            let id = args["broadcast_id"] as? String ?? ""
            guard running?.broadcast.id != id || phase == .idle else { throw StudioError("End the stream first.") }
            if sheet == .delete { try show(.none, nil) }
            working = true
            defer { working = false }
            try await api.delete(id)
            waiting.removeAll { $0.id == id }
            if running?.broadcast.id == id { running = nil }
            return statusRecord
        }
        store.registerNativeAsyncTool(name: "go_live_on_youtube", description: "Take the stream live on YouTube when it is set to wait for someone (go_live_automatically off), as Go Live on YouTube does on the Live page.",
                                      inputs: none, outputSchema: status) { [self] _ in
            try await goLive()
            return statusRecord
        }
        store.registerNativeAsyncTool(name: "finish_youtube_broadcast", description: "End a broadcast that an earlier stream left open on YouTube, as End on YouTube does on the Live page. stop_stream already does this for the stream that is running.",
                                      inputs: none, outputSchema: ack) { [self] _ in
            try await finish()
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "get_stream_chat", description: "Read recent messages in the live stream's YouTube chat, or none when no stream with a chat is running. Each read uses part of YouTube's daily allowance, so read it when asked rather than over and over.",
                                      inputs: none, outputSchema: CommandField.structure([CommandField("messages", "array", "Oldest first.", items: CommandField.structure([
                                          CommandField("author", "string", "Who wrote it."), CommandField("text", "string", "What they wrote."), CommandField("sent", "string", "When, in ISO 8601.")
                                      ]))]), readOnly: true) { [self] _ in
            guard let chatID else { return ["messages": [JSONRecord]()] }
            return ["messages": try await api.messages(chatID).map(\.record)]
        }
        store.registerNativeAsyncTool(name: "send_stream_chat_message", description: "Write a message in the live stream's YouTube chat as the signed-in channel.",
                                      inputs: CommandField.structure([CommandField("text", "string", "Up to 200 characters.")]), outputSchema: ack) { [self] args in
            guard let chatID else { throw StudioError("There is no chat. It opens with a stream that isn't made for kids.") }
            let text = (args["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...200).contains(text.count) else { throw StudioError("Write a message of up to 200 characters.") }
            sendingMessage = true
            defer { sendingMessage = false }
            try await api.say(text, in: chatID)
            return ["ok": true]
        }
        store.registerNativeTool(name: "set_stream_chat_window", description: "Open the live stream's chat in its own window, to keep beside the slides, or close it.",
                                 inputs: CommandField.structure([CommandField("open", "boolean", "Open or close it.")]), outputSchema: ack) { [self] args in
            if args["open"] as? Bool == true {
                guard chatID != nil else { throw StudioError("The chat opens once a stream has started.") }
                guard let openChatWindow else { throw StudioError("Open Screens' main window first.") }
                openChatWindow()
            } else { closeChatWindow?() }
            return ["ok": true]
        }
        store.registerNativeTool(name: "open_youtube_page", description: "Open a broadcast's page in the browser: where viewers watch, YouTube Studio, or the chat. It is the one streaming now unless broadcast_id gives another.",
                                 inputs: CommandField.structure([CommandField("page", "string", "The page.", choices: ["watch", "studio", "chat"]),
                                                                  CommandField("broadcast_id", "string", "A broadcast from list_youtube_broadcasts.", required: false)]), outputSchema: ack) { [self] args in
            guard let shown = (args["broadcast_id"] as? String).map({ id in waiting.first { $0.id == id } }) ?? running?.broadcast else { throw StudioError("Start a stream on YouTube first.") }
            let url = switch args["page"] as? String {
            case "studio": shown.manage
            case "chat": YouTubeChatPage.url(for: shown.id)
            default: shown.watch
            }
            YouTubeChatPage.openInBrowser(url)
            return ["ok": true]
        }
    }
}
