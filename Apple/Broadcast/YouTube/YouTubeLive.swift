import Foundation

/// A live stream on YouTube from Start stream to End stream: the details viewers see, the broadcast made on the
/// channel, sending the picture to it, how many are watching, the chat, and ending it.
@MainActor
final class YouTubeLive: ObservableObject {
    static let shared = YouTubeLive()

    enum Phase: String, CaseIterable {
        case idle, preparing, starting, live, ending
        var title: String {
            switch self {
            case .idle: "Off"
            case .preparing: "Getting YouTube ready"
            case .starting: "Waiting for YouTube to go live"
            case .live: "Live on YouTube"
            case .ending: "Ending on YouTube"
            }
        }
    }

    /// What is open over the Live page: the details asked for before a stream starts, or the question before one ends.
    enum Sheet: String, CaseIterable { case none, start, end }

    /// A broadcast that is, or may still be, open on YouTube. It is kept until YouTube says it ended, so a crash or a
    /// lost connection never leaves one running unnoticed.
    struct Running: Codable, Equatable {
        var broadcast: YouTubeAPI.Broadcast
        /// Screens made it, so one that never went live is removed rather than left on the channel.
        var madeHere: Bool
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var running: Running? { didSet { remember(running, Self.runningKey) } }
    /// The details the next stream uses. They stay from one week to the next.
    @Published private(set) var details: StreamDetails { didSet { remember(details, Self.detailsKey) } }
    /// Broadcasts already on the channel, read when the start sheet opens.
    @Published private(set) var waiting: [YouTubeAPI.Broadcast] = []
    @Published private(set) var loadingWaiting = false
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
        details = saved(Self.detailsKey, StreamDetails.self) ?? StreamDetails()
        running = saved(Self.runningKey, Running.self)
    }

    private func remember<T: Encodable>(_ value: T?, _ key: String) {
        if let value, let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    /// A broadcast from an earlier stream that YouTube may still have open.
    var unfinished: Running? { phase == .idle ? running : nil }
    var chatID: String? { phase == .live || phase == .starting ? running?.broadcast.chatID : nil }

    // MARK: Starting and ending

    /// Makes or reuses the broadcast, points it at Screens' stream key and starts sending. YouTube goes live when the
    /// picture arrives.
    func start(setupID: String? = nil, broadcastID: String? = nil) async throws -> JSONRecord {
        guard let broadcast, let store else { throw StudioError("Screens is still starting. Try again.") }
        guard !broadcast.streaming, phase != .preparing else { throw StudioError("A stream is already starting or running.") }
        guard account.signedIn else { throw StudioError("Sign in to YouTube in Settings › Streaming.") }
        if let setupID { try use(setupID, in: store) }
        // A setup asked for by name means a new broadcast, whatever was picked on screen before.
        let existing = broadcastID ?? (setupID == nil ? chosenBroadcastID : nil)
        let ready = existing == nil ? try details.ready() : details
        let id = UUID()
        attempt = id
        phase = .preparing
        note = ""
        viewers = nil
        var made: YouTubeAPI.Broadcast?
        do {
            let next: YouTubeAPI.Broadcast
            let ingest: YouTubeAPI.Ingest
            if let existing {
                guard let found = try await api.broadcast(existing), !["complete", "revoked"].contains(found.status) else {
                    throw StudioError("That broadcast has ended. Choose another, or make a new one.")
                }
                next = found
                ingest = try await destination(for: found)
            } else {
                next = try await api.makeBroadcast(ready)
                made = next
                // The stream works without its category, so a refusal here only leaves a note.
                do { try await api.setCategory(ready, of: next.id) }
                catch { note = "YouTube didn't take the category. You can change it in YouTube Studio." }
                ingest = try await ownIngest()
                try await api.bind(next.id, to: ingest.id)
            }
            guard attempt == id else { throw StudioError("The stream was ended before it started.") }
            let result = try await broadcast.startStream(to: (ingest.server, ingest.key))
            running = Running(broadcast: next, madeHere: made != nil || (running?.madeHere == true && running?.broadcast.id == next.id))
            phase = .starting
            chosenBroadcastID = nil
            sheet = .none
            watch(next.id, id)
            return result
        } catch {
            if let made { Task { try? await api.delete(made.id) } }
            if attempt == id { phase = .idle }
            throw error
        }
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
    private func watch(_ id: String, _ attempt: UUID) {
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
                guard self.broadcast?.state == .onAir || self.broadcast?.state == .warning, let found = try? await self.api.broadcast(id), self.attempt == attempt else { continue }
                sending += 1
                self.running?.broadcast = found
                if found.status == "live" {
                    self.phase = .live
                    if let seen = try? await self.api.viewers(id), self.attempt == attempt { self.viewers = seen.count }
                } else if ["complete", "revoked"].contains(found.status) {
                    self.note = "This broadcast was ended on YouTube. End the stream here and start a new one."
                } else if sending > 3, found.status == "ready" || found.status == "testing" {
                    // A broadcast made on YouTube may be set to wait for someone to press Go live.
                    do { try await self.api.move(id, to: "live") } catch {
                        if found.status == "ready" { try? await self.api.move(id, to: "testing") }
                    }
                }
            }
        }
    }

    private func streamEnded() {
        attempt = UUID()
        watching?.cancel()
        watching = nil
        viewers = nil
        sheet = .none
        guard running != nil, phase == .starting || phase == .live else {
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

    private func use(_ setupID: String, in store: StudioStore) throws {
        guard let setup = store.showSetup.streamSetups.first(where: { $0.id == setupID }) else { throw StudioError("Choose a setup from list_stream_setups.") }
        details = setup.details
        chosenBroadcastID = nil
    }

    private func refreshWaiting() async throws {
        loadingWaiting = true
        defer { loadingWaiting = false }
        waiting = try await api.waiting()
        if let chosen = chosenBroadcastID, !waiting.contains(where: { $0.id == chosen }) { chosenBroadcastID = nil }
    }

    private func show(_ next: Sheet) {
        sheet = next
        guard next == .start else { return }
        chosenBroadcastID = nil
        broadcast?.controlIssue = nil
        if account.signedIn { Task { try? await refreshWaiting() } }
    }

    func chatWindowAppeared(_ open: Bool) { chatWindowOpen = open }

    // MARK: Commands

    var statusRecord: JSONRecord {
        var record: JSONRecord = [
            "available": account.available, "signed_in": account.signedIn, "sign_in_ended": account.expired, "signing_in": account.signingIn,
            "phase": phase.rawValue, "status_text": phase.title, "details": details.record, "sheet": sheet.rawValue, "note": note,
            "chat_available": chatID != nil, "chat_window_open": chatWindowOpen
        ]
        record["channel"] = account.channel?.title
        record["broadcast"] = running?.broadcast.record
        record["unfinished"] = unfinished != nil
        record["chosen_broadcast_id"] = chosenBroadcastID
        record["viewers"] = viewers
        record["problem"] = account.problem
        return record
    }

    func register(in store: StudioStore, broadcast: BroadcastCoordinator) {
        self.store = store
        self.broadcast = broadcast
        broadcast.onStreamEnded = { [weak self] in self?.streamEnded() }
        let none = CommandField.structure([])
        let ack = PresentationCommands.ack
        let broadcastFields = CommandField.structure([
            CommandField("id", "string", "Broadcast ID."), CommandField("title", "string", "Its title."), CommandField("status", "string", "Where it is: created, ready, testing, live or complete."),
            CommandField("privacy", "string", "Who can watch."), CommandField("made_for_kids", "boolean", "It is made for kids, so it has no chat."),
            CommandField("watch_url", "string", "Where viewers watch it."), CommandField("starts", "string", "When it is scheduled.", required: false)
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
            CommandField("chosen_broadcast_id", "string", "The broadcast on YouTube picked in the start sheet.", required: false),
            CommandField("sheet", "string", "The sheet open on the Live page.", choices: Sheet.allCases.map(\.rawValue)),
            CommandField("viewers", "integer", "How many are watching, as of the last two minutes.", required: false),
            CommandField("problem", "string", "Why signing in or out from Settings failed, while its alert is open (dismiss_youtube_problem).", required: false),
            CommandField("note", "string", "Something that went wrong without stopping the stream, or empty."),
            CommandField("chat_available", "boolean", "The stream has a chat."),
            CommandField("chat_window_open", "boolean", "The chat is open in its own window.")
        ])
        store.registerNativeTool(name: "get_youtube_status", description: "Read the YouTube side of streaming: the channel signed in, the details the next stream uses, the broadcast that is running, how many are watching and what is open on the Live page.",
                                 inputs: none, outputSchema: status, readOnly: true) { [self] _ in statusRecord }
        store.registerNativeAsyncTool(name: "sign_in_youtube", description: "Open Google's sign-in page in the operator's browser to connect a YouTube channel, as Sign In does in Settings › Streaming. The operator signs in there, and Screens stays signed in afterward.",
                                      inputs: none, outputSchema: status) { [self] _ in
            if try await account.signIn() { try broadcast.configure(["destination": StreamService.youTube.rawValue]) }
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
            waiting = []
            chosenBroadcastID = nil
            running = nil
            return ["ok": true]
        }
        store.registerNativeTool(name: "set_stream_details", description: "Fill in what YouTube is told about the next stream, as the start sheet does. setup_id starts from a saved setup; the other fields then change it. They stay for the next stream. save_stream_setup keeps them as a setup.",
                                 inputs: CommandField.structure([CommandField("setup_id", "string", "Saved stream setup to start from.", required: false)] + StreamDetails.fields), outputSchema: status) { [self] args in
            if let id = args["setup_id"] as? String { try use(id, in: store) }
            var next = details
            try next.apply(CommandValues(raw: args))
            if next != details { details = next }
            return statusRecord
        }
        store.registerNativeAsyncTool(name: "list_youtube_broadcasts", description: "Read the broadcasts already on the YouTube channel that can still be streamed to: ones that are live and ones that are scheduled.",
                                      inputs: none, outputSchema: CommandField.structure([CommandField("broadcasts", "array", "Live ones first, then scheduled ones.", items: broadcastFields)])) { [self] _ in
            try await refreshWaiting()
            return ["broadcasts": waiting.map(\.record)]
        }
        store.registerNativeTool(name: "set_stream_sheet", description: "Open or close the sheet on the Live page: start asks for the YouTube details before a stream, end asks before ending one. broadcast_id picks a broadcast already on YouTube in the start sheet, and an empty one goes back to making a new one.",
                                 inputs: CommandField.structure([
                                     CommandField("sheet", "string", "The sheet to show.", required: false, choices: Sheet.allCases.map(\.rawValue)),
                                     CommandField("broadcast_id", "string", "A broadcast from list_youtube_broadcasts, or empty.", required: false)
                                 ]), outputSchema: status) { [self] args in
            if let next = (args["sheet"] as? String).flatMap(Sheet.init(rawValue:)) {
                guard next != .start || (!broadcast.streaming && phase != .preparing) else { throw StudioError("A stream is already starting or running.") }
                guard next != .end || broadcast.streaming else { throw StudioError("No stream is running.") }
                show(next)
            }
            if let id = args["broadcast_id"] as? String {
                guard id.isEmpty || waiting.contains(where: { $0.id == id }) else { throw StudioError("Choose a broadcast from list_youtube_broadcasts.") }
                chosenBroadcastID = id.isEmpty ? nil : id
            }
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
        store.registerNativeTool(name: "open_youtube_page", description: "Open the stream's page in the browser: where viewers watch, YouTube Studio, or the chat.",
                                 inputs: CommandField.structure([CommandField("page", "string", "The page.", choices: ["watch", "studio", "chat"])]), outputSchema: ack) { [self] args in
            guard let running else { throw StudioError("Start a stream on YouTube first.") }
            let url = switch args["page"] as? String {
            case "studio": running.broadcast.manage
            case "chat": YouTubeChatPage.url(for: running.broadcast.id)
            default: running.broadcast.watch
            }
            YouTubeChatPage.openInBrowser(url)
            return ["ok": true]
        }
    }
}
