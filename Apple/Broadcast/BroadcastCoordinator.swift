import AVFoundation
import SwiftUI

enum BroadcastAudioSource: String, Codable, CaseIterable {
    case program, microphone, none
    var title: String {
        switch self {
        case .program: return "Screens' mix"
        case .microphone: return "Mac's microphone"
        case .none: return "No sound"
        }
    }
}

struct BroadcastSettings: Codable, Equatable {
    static let frameRates = [24, 30, 60]
    var outputID = ""
    var resolution = FeedSize.fullHD
    var fps = 30
    var kbps = 6000
    var audioSource: BroadcastAudioSource?
    var source: BroadcastAudioSource { audioSource ?? .program }
    var reconnect = true
    /// Ask about the stream in a sheet each time, rather than starting at once with the usual title and details.
    var askDetails: Bool?
    var asksForDetails: Bool { askDetails ?? true }
    /// The stream's own sound level, delay, and the Screens channels on its left and right.
    var audioLevel: Double?
    var audioDelayMS: Double?
    var audioLeft: Int?
    var audioRight: Int?
}

enum BroadcastState: String, CaseIterable {
    case offline = "Offline"
    case connecting = "Connecting"
    case onAir = "Live"
    case warning = "Warning"
    case retrying = "Reconnecting"
    case failed = "Stopped"
    var tint: Color {
        switch self {
        case .offline: return Desk.quiet
        case .onAir: return Desk.next
        case .connecting, .warning: return .yellow
        case .retrying, .failed: return Desk.live
        }
    }
}

@MainActor
final class BroadcastCoordinator: ObservableObject {
    static let shared = BroadcastCoordinator(defaults: ScreensPreferences.current)
    @Published private(set) var settings: BroadcastSettings
    /// The saved settings, with the selected display in place of one that is gone or was never chosen.
    var current: BroadcastSettings {
        var preset = settings
        if store?.ownOutputs.contains(where: { $0.id == preset.outputID }) != true { preset.outputID = store?.selectedOutput?.id ?? "" }
        return preset
    }
    @Published private(set) var state: BroadcastState = .offline
    @Published private(set) var recording = false
    /// When the recording and the stream started, for stage screens' recording and stream times.
    private(set) var recordingStartedAt: Date?
    private(set) var streamStartedAt: Date?
    @Published private(set) var configuring = false
    @Published private(set) var lastFile: URL?
    @Published private(set) var issue: String?
    @Published var controlIssue: String?
    var displayedIssue: String? { controlIssue ?? issue }
    @Published private(set) var dropped = 0
    @Published private(set) var sentKbps = 0
    @Published private(set) var encodedFPS = 0
    @Published private(set) var attempts = 0
    /// Called when a stream is ended, so the service it went to can finish its broadcast. A dropped connection is not an end.
    var onStreamEnded: (() -> Void)?
    /// Called when every connection stopped and Screens isn't set to reconnect. The broadcast stays open on its service.
    var onStreamLost: (() -> Void)?
    let recordingShare = RecordingSharePresenter()
    private let recordingDirectory: URL?
    private let defaults: UserDefaults
    private var capture: FeedCapture?
    private var microphone: BroadcastMicrophone?
    private var sound: StreamSound?
    private var writer: FeedRecording?
    /// Every place the stream is going now, each with its own connection.
    private var connections: [StreamConnection] = []
    private var feedTask: Task<Void, Never>?
    private var streamID: UUID?
    private var feedingOutput = ""
    private weak var store: StudioStore?

    init(defaults: UserDefaults = .standard, recordingDirectory: URL? = nil) {
        self.recordingDirectory = recordingDirectory
        self.defaults = defaults
        let data = defaults.data(forKey: "broadcast.settings.v1")
        settings = data.flatMap { try? JSONDecoder().decode(BroadcastSettings.self, from: $0) } ?? BroadcastSettings()
    }
    var streaming: Bool { streamID != nil }
    var onAirOutputID: String? {
        guard state == .onAir || state == .warning else { return nil }
        return feedingOutput
    }
    var busy: Bool { configuring || recording || streaming }
    func register(in store: StudioStore) {
        self.store = store
        OutputAudio.shared.register(in: store)
        StreamDestinations.shared.register(in: store, broadcast: self)
        TwitchAccount.shared.register(in: store, broadcast: self)
        YouTubeLive.shared.register(in: store, broadcast: self)
        registerBroadcastCommands(in: store)
    }
    /// Sound can be turned up, down or later while a stream runs. Everything else is fixed until it stops.
    private static let liveFields: Set<String> = ["audio_level", "audio_delay_ms"]

    func configure(_ args: JSONRecord) throws {
        guard !busy || Set(args.keys).isSubset(of: Self.liveFields) else { throw StudioError("Stop the stream and recording before changing these settings.") }
        let next = try applying(args, to: settings)
        let data = try JSONEncoder().encode(next)
        defaults.set(data, forKey: "broadcast.settings.v1")
        settings = next
        configureSound()
        if !busy { issue = nil }
    }

    private func applying(_ args: JSONRecord, to preset: BroadcastSettings) throws -> BroadcastSettings {
        var next = preset
        if let output = args["output_id"] as? String {
            guard output.isEmpty || store?.ownOutputs.contains(where: { $0.id == output }) == true else { throw StudioError("Choose an existing display.") }
            next.outputID = output
        }
        if let value = args["resolution"] as? String, let size = FeedSize(rawValue: value) { next.resolution = size }
        let values = CommandValues(raw: args)
        next.fps = values.integer("fps", default: next.fps)
        guard BroadcastSettings.frameRates.contains(next.fps) else { throw StudioError("Choose 24, 30 or 60 frames per second.") }
        next.kbps = values.integer("bitrate_kbps", default: next.kbps)
        if let raw = args["audio_source"] as? String { next.audioSource = BroadcastAudioSource(rawValue: raw) }
        next.reconnect = args["reconnect"] as? Bool ?? next.reconnect
        if let ask = args["ask_details"] as? Bool { next.askDetails = ask }
        if let value = (args["audio_level"] as? NSNumber)?.doubleValue { next.audioLevel = min(1, max(0, value)) }
        if let value = (args["audio_delay_ms"] as? NSNumber)?.doubleValue {
            guard StreamSound.delayRange.contains(value) else { throw StudioError("Choose a delay from 0 to 2,000 milliseconds.") }
            next.audioDelayMS = value
        }
        for (field, path) in [("audio_left_channel", \BroadcastSettings.audioLeft), ("audio_right_channel", \BroadcastSettings.audioRight)] {
            guard let channel = (args[field] as? NSNumber)?.intValue else { continue }
            guard (0...16).contains(channel) else { throw StudioError("Choose a Screens channel from 1 to 16, or 0 for silence.") }
            next[keyPath: path] = channel
        }
        return next
    }

    /// What the stream or recording's left (1) or right (2) reads now, after its own level.
    func soundMeter(_ side: Int) -> MeterReading {
        let readings = sound?.peaks.read() ?? []
        return readings.indices.contains(side - 1) ? readings[side - 1] : .silent
    }

    private func configureSound() {
        sound?.configure(left: settings.audioLeft ?? 1, right: settings.audioRight ?? 2,
                         level: Float(AudioRouting.loudness(settings.audioLevel ?? 1)), delayMS: settings.audioDelayMS ?? 0)
    }

    private func prepare() async throws {
        guard let store,
            let selected = store.ownOutputs.first(where: { $0.id == settings.outputID })
                ?? (settings.outputID.isEmpty ? store.selectedOutput : nil)
        else {
            throw StudioError("Choose a configured display for the broadcast.")
        }
        guard capture == nil else { return }
        let source = try FeedCapture(size: settings.resolution)
        issue = nil
        switch settings.source {
        case .program:
            // The engine runs for the whole stream, so sound that starts later is already connected.
            do { try ScreensAudio.shared.start() } catch { issue = error.localizedDescription }
            sound = ScreensAudio.shared.streamSound
        case .microphone:
            let mic = BroadcastMicrophone()
            try await mic.start()
            microphone = mic
            sound = mic.sound
        case .none:
            sound = nil
        }
        configureSound()
        sound?.start()
        feedingOutput = selected.id
        capture = source
        dropped = 0
    }
    func startRecording() async throws -> JSONRecord {
        guard !configuring, writer == nil else { throw StudioError("A recording is already starting or running.") }
        configuring = true
        defer { configuring = false }
        do {
            try await prepare()
            #if os(macOS)
            let directory = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
            #else
            // The app's Documents folder, which the Files app shows as Screens.
            let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            #endif
            let folder = recordingDirectory ?? directory.appendingPathComponent("Screens Recordings", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let date = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let destination = folder.appendingPathComponent("Screens \(date) \(UUID().uuidString.prefix(6)).mp4")
            writer = try FeedRecording(
                file: destination, size: settings.resolution, fps: settings.fps, rate: settings.kbps * 1000,
                sound: settings.source != .none)
            lastFile = nil
            recording = true
            recordingStartedAt = Date()
            runFeed()
            return ["recording": true, "file": destination.path]
        } catch {
            cleanupIfIdle()
            throw error
        }
    }
    func stopRecording() async throws -> JSONRecord {
        guard let recordingWriter = writer else { throw StudioError("No recording is running.") }
        writer = nil
        recording = false
        recordingStartedAt = nil
        configuring = true
        defer {
            configuring = false
            cleanupIfIdle()
        }
        do {
            try await recordingWriter.finish()
            lastFile = recordingWriter.file
            return ["recording": false, "file": recordingWriter.file.path]
        } catch {
            issue = error.localizedDescription
            throw error
        }
    }
    /// Sends the picture and sound to every place given. StreamStart works out where those are.
    func startStream(to targets: [StreamConnection.Target]) async throws -> JSONRecord {
        guard !configuring, !streaming else { throw StudioError("A stream is already starting or running.") }
        guard !targets.isEmpty else { throw StudioError("Turn on at least one place to stream to.") }
        configuring = true
        defer { configuring = false }
        try await prepare()
        streamID = UUID()
        streamStartedAt = Date()
        state = .connecting
        connections = targets.map(connect)
        runFeed()
        return ["streaming": true, "status": BroadcastState.connecting.rawValue]
    }
    func stopStream() {
        endConnections()
        state = .offline
        cleanupIfIdle()
        StreamDestinations.shared.streamEnded()
        onStreamEnded?()
    }

    private func endConnections() {
        streamID = nil
        connections.forEach { $0.close() }
        connections = []
        attempts = 0
        sentKbps = 0
        encodedFPS = 0
    }

    private func connect(_ target: StreamConnection.Target) -> StreamConnection {
        StreamConnection(target, .init(size: settings.resolution, fps: settings.fps, kbps: settings.kbps, reconnect: settings.reconnect),
                         missedFrames: { [weak self] in self?.dropped ?? 0 }, changed: { [weak self] in self?.connectionsChanged() })
    }

    func connection(_ destinationID: String) -> StreamConnection? { connections.first { $0.target.destinationID == destinationID } }

    /// Adds a place to a stream that is already running.
    func join(_ target: StreamConnection.Target) {
        guard streaming, connection(target.destinationID) == nil else { return }
        connections.append(connect(target))
        connectionsChanged()
    }

    /// Takes one place out of the stream. The last one is ended with End stream instead.
    func leave(_ destinationID: String) {
        guard let leaving = connection(destinationID) else { return }
        leaving.close()
        connections.removeAll { $0 === leaving }
        if connections.isEmpty { stopStream() } else { connectionsChanged() }
    }

    /// Puts how each connection is doing into one word for the whole stream. One place in trouble is a warning while
    /// another is getting through.
    private func connectionsChanged() {
        guard streaming else { return }
        let states = connections.map(\.state)
        sentKbps = connections.reduce(0) { $0 + $1.kbps }
        encodedFPS = connections.filter(\.isSending).map(\.fps).min() ?? 0
        attempts = connections.reduce(0) { $0 + $1.attempts }
        let troubled = connections.filter { !$0.issue.isEmpty }
        issue = troubled.first.map { first in
            let name = StreamDestinations.shared.all.first { $0.id == first.target.destinationID }?.name ?? "The stream"
            return "\(name): \(first.issue)"
        }
        if states.allSatisfy({ $0 == .failed }) {
            endConnections()
            state = .failed
            cleanupIfIdle()
            onStreamLost?()
        } else if states.allSatisfy({ $0 == .onAir }) { state = .onAir }
        else if states.contains(where: { $0 == .onAir || $0 == .warning }) { state = .warning }
        else { state = states.contains(.connecting) ? .connecting : .retrying }
    }

    private func runFeed() {
        guard feedTask == nil else { return }
        let interval = 1.0 / Double(settings.fps)
        feedTask = Task { [weak self] in
            var due = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                guard let self, let capture = self.capture else { break }
                let now = ProcessInfo.processInfo.systemUptime
                if now < due {
                    try? await Task.sleep(for: .seconds(due - now))
                    continue
                }
                let missed = Int((now - due) / interval)
                if missed > 0 { self.dropped += missed }
                due += Double(missed + 1) * interval
                guard let output = self.store?.ownOutputs.first(where: { $0.id == self.feedingOutput }) else {
                    self.stopStream()
                    if self.recording { _ = try? await self.stopRecording() }
                    self.issue = "Capture stopped because its source display was removed."
                    break
                }
                let time = CMClockGetTime(CMClockGetHostTimeClock())
                for audio in self.sound?.take() ?? [] {
                    _ = self.writer?.append(audio)
                    for connection in self.connections { await connection.audio(audio) }
                }
                guard let image = capture.image(for: output),
                    let sample = capture.videoSample(image, at: time, fps: self.settings.fps)
                else {
                    self.dropped += 1
                    continue
                }
                if let writer = self.writer, !writer.append(sample) {
                    self.dropped += 1
                    if writer.error != nil { _ = try? await self.stopRecording() }
                }
                for connection in self.connections { await connection.video(sample) }
            }
        }
    }
    private func cleanupIfIdle() {
        guard !recording, !streaming else { return }
        feedTask?.cancel()
        feedTask = nil
        microphone?.stop()
        microphone = nil
        sound?.stop()
        sound = nil
        capture = nil
        feedingOutput = ""
    }
    var statusRecord: JSONRecord {
        [
            "state": state.rawValue, "recording": recording, "streaming": streaming, "dropped_frames": dropped,
            "configuring": configuring, "settings_editable": !busy, "studio_issue": displayedIssue ?? "",
            "microphone_access": BroadcastMicrophone.access.rawValue,
            "encoded_fps": encodedFPS, "send_kbps": sentKbps, "reconnect_attempts": attempts, "output_id": feedingOutput,
            "destinations": StreamDestinations.shared.records,
            "sound_levels": [1, 2].map { soundMeter($0).decibels },
            "last_recording": lastFile?.path ?? "", "share_picker_open": recordingShare.file != nil, "issue": issue ?? ""
        ]
    }
}
