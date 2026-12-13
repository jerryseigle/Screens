import Foundation

/// What a Mac running a service tells someone running it from another Mac: what is live, and the parts of its window
/// that don't sync with the workspace, such as its cameras, its music and which displays are open.
struct OtherMacReport: Codable, Equatable {
    struct InputState: Codable, Equatable {
        var on: Bool
        var reason: String
    }

    struct Macro: Codable, Equatable {
        var id: String
        var macroID: String?
    }

    /// Something that will happen there on its own, for the Coming up list.
    struct Coming: Codable, Equatable {
        var id: String
        var title: String
        var detail: String
        var symbol: String
        var certainty: String
        var date: Date?
        var cancel: String?
        var cancelArguments: [String: String]?
    }

    struct Broadcast: Codable, Equatable {
        var state = BroadcastState.offline.rawValue
        var recording = false
        var recordingStartedAt: Date?
        var streaming = false
        var streamStartedAt: Date?
        var onAirOutputID: String?
        /// The display it streams and records.
        var outputID: String?
    }

    var show = ElsewhereShow()
    var serviceID = ""
    /// Cameras and mixers belong to each Mac, so they come from there.
    var videoInputs: [VideoInput] = []
    var audioInputs: [AudioInput] = []
    var connectedInputIDs: [String] = []
    var inputStates: [String: InputState] = [:]
    /// The audience displays showing each video input.
    var inputsShowing: [String: [String]] = [:]
    /// Open displays, with what each is open on: preview, or a screen there.
    var routes: [String: String] = [:]
    var routeLabels: [String: String] = [:]
    var music = MusicStatus()
    var musicLevel = 1.0
    var timeline = TimelineStatus()
    var macros: [Macro] = []
    var coming: [Coming] = []
    var broadcast = Broadcast()
    /// Someone there turned on live video, in Settings › Remote Control.
    var sharesVideo = false
}

/// The music player's state, read from this Mac's player or the one being run.
struct MusicStatus: Codable, Equatable {
    var playlistID: String?
    var trackID: String?
    var trackName: String?
    var playing = false
    var fadingOut = false
    var issue: String?
    var duration = 0.0
    /// The moment the track would have begun to be where it is now, so its time runs on its own between reports.
    var startedAt: Date?
    var pausedAt = 0.0

    var elapsed: Double { min(duration, max(0, startedAt.map { Date().timeIntervalSince($0) } ?? pausedAt)) }
}

/// The timeline player's state, read from this Mac's player or the one being run.
struct TimelineStatus: Codable, Equatable {
    var itemID: String?
    var playing = false
    var recording = false
    var issue: String?
    var startedAt: Date?
    var pausedAt = 0.0

    func position(in item: ServiceItem) -> Double {
        guard item.id == itemID else { return 0 }
        return max(0, startedAt.map { Date().timeIntervalSince($0) } ?? pausedAt)
    }
}

extension MusicPlayer {
    var status: MusicStatus {
        MusicStatus(playlistID: playlistID, trackID: trackID, trackName: trackName, playing: playing, fadingOut: fadingOut, issue: issue,
                    duration: trackID == nil ? 0 : duration, startedAt: playing ? Date().addingTimeInterval(-elapsed) : nil, pausedAt: playing || trackID == nil ? 0 : elapsed)
    }
}

extension TimelinePlayer {
    var status: TimelineStatus {
        TimelineStatus(itemID: itemID, playing: playing, recording: recording, issue: issue,
                       startedAt: playing ? Date().addingTimeInterval(-position) : nil, pausedAt: playing ? 0 : position)
    }
}

extension OtherMacReport {
    /// What this Mac reports now. Times that only run on keep the value last sent, so a report goes out only when
    /// something changed.
    @MainActor init(of store: StudioStore, after last: OtherMacReport?, sharesVideo: Bool) {
        func steady(_ date: Date?, _ before: Date?) -> Date? {
            guard let date, let before, abs(date.timeIntervalSince(before)) < 0.4 else { return date }
            return before
        }
        let session = store.session
        let setup = store.showSetup.inputs
        let comingBefore = Dictionary((last?.coming ?? []).map { ($0.id, $0.date) }, uniquingKeysWith: { a, _ in a })
        let advancesBefore = Dictionary((last?.show.advances ?? []).map { ($0.slideID + $0.outputIDs.joined(), $0.date) }, uniquingKeysWith: { a, _ in a })
        show = session.elsewhereShow(advances: store.ownSlideAdvanceDeadlines.map {
            .init(outputIDs: $0.outputIDs, slideID: $0.slideID, date: steady($0.date, advancesBefore[$0.slideID + $0.outputIDs.joined()]) ?? $0.date)
        }.sorted { $0.slideID < $1.slideID })
        serviceID = session.service.id
        videoInputs = setup.videoInputs
        audioInputs = setup.audioInputs
        connectedInputIDs = setup.videoInputs.filter { LiveSources.shared.isConnected($0.source.fillID) }.map(\.id)
        inputStates = InputAudio.shared.states.mapValues { .init(on: $0.on, reason: $0.reason) }
        inputsShowing = InputAudio.shared.showing
        let router = OutputRouter.shared
        routes = router.routes
        let destinations = router.destinations
        routeLabels = router.routes.compactMapValues { route in destinations.first { $0.contains(route: route) }?.label(for: route) }
        music = MusicPlayer.shared.status
        music.startedAt = steady(music.startedAt, last?.music.startedAt)
        musicLevel = store.showSetup.audio.musicLevel
        timeline = TimelinePlayer.shared.status
        timeline.startedAt = steady(timeline.startedAt, last?.timeline.startedAt)
        macros = ShowAutomation.shared.running.map { .init(id: $0.id.uuidString, macroID: $0.macroID) }
        coming = ShowAutomation.shared.upcoming.map {
            .init(id: $0.id, title: $0.title, detail: $0.detail, symbol: $0.symbol, certainty: $0.certainty.rawValue,
                  date: steady($0.date, comingBefore[$0.id] ?? nil), cancel: $0.cancel?.name, cancelArguments: $0.cancel?.args)
        }
        let live = BroadcastCoordinator.shared
        broadcast = .init(state: live.state.rawValue, recording: live.recording, recordingStartedAt: live.recordingStartedAt,
                          streaming: live.streaming, streamStartedAt: live.streamStartedAt, onAirOutputID: live.onAirOutputID, outputID: live.current.outputID)
        self.sharesVideo = sharesVideo
    }

    /// Small enough to send many times a minute: a service's words and timers, with no pictures in it.
    func packed() throws -> String {
        try (JSONEncoder().encode(self) as NSData).compressed(using: .zlib).base64EncodedString()
    }

    static func unpack(_ text: String) throws -> OtherMacReport {
        guard let data = Data(base64Encoded: text) else { throw StudioError("The report from the other Mac could not be read.") }
        return try JSONDecoder().decode(OtherMacReport.self, from: (data as NSData).decompressed(using: .zlib) as Data)
    }
}

extension ShowAutomation.Upcoming {
    init?(_ coming: OtherMacReport.Coming) {
        guard let certainty = Certainty(rawValue: coming.certainty) else { return nil }
        self.init(id: coming.id, date: coming.date, title: coming.title, detail: coming.detail, symbol: coming.symbol, certainty: certainty,
                  cancel: coming.cancel.map { ($0, coming.cancelArguments ?? [:]) })
    }
}
