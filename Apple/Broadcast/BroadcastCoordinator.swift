import AVFoundation
import SwiftUI

enum BroadcastAudioSource: String, Codable, CaseIterable {
    case program, microphone, none
    var title: String {
        switch self {
        case .program: return "Selected display’s audio"
        case .microphone: return "System microphone or mixer"
        case .none: return "No audio"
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
    var server = ""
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
    /// The operator can prepare changes without replacing the saved preset or starting capture.
    @Published private var prepared: BroadcastSettings?
    private(set) var preparedKey: String?
    var hasPreparedSettings: Bool { prepared != nil }
    var draft: BroadcastSettings {
        if let prepared { return prepared }
        var preset = settings
        if store?.ownOutputs.contains(where: { $0.id == preset.outputID }) != true { preset.outputID = store?.selectedOutput?.id ?? "" }
        return preset
    }
    var draftKey: String { preparedKey ?? key }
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
    private(set) var key = ""
    let recordingShare = RecordingSharePresenter()
    private let recordingDirectory: URL?
    private let defaults: UserDefaults
    private var capture: FeedCapture?
    private var microphone: BroadcastMicrophone?
    private var programAudio: ProgramAudioCapture?
    private var writer: FeedRecording?
    private var transport: RTMPPublisher?
    private var networkTask: Task<Void, Never>?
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
        ExtraDestinations.shared.register(in: store)
        registerBroadcastCommands(in: store)
    }
    func editDraft(_ args: JSONRecord) throws {
        guard !busy else { throw StudioError("Stop capture before changing the broadcast preset.") }
        let next = try applying(args, to: draft)
        if let value = args["stream_key"] as? String { preparedKey = value }
        prepared = next
    }

    func configure(_ args: JSONRecord) throws {
        guard !busy else { throw StudioError("Stop capture before changing the broadcast preset.") }
        var next = try applying(args, to: settings)
        if let server = args["server"] as? String {
            let trimmed = server.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                guard let url = URLComponents(string: trimmed), ["rtmp", "rtmps"].contains(url.scheme?.lowercased() ?? ""),
                    url.host?.isEmpty == false, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil
                else { throw StudioError("Use your provider’s RTMP or RTMPS server address, with the stream key in its own field.") }
            }
            next.server = trimmed
        }
        let data = try JSONEncoder().encode(next)
        if let value = args["stream_key"] as? String { key = value.trimmingCharacters(in: .whitespacesAndNewlines) }
        else if next.server != settings.server { key = "" }
        defaults.set(data, forKey: "broadcast.settings.v1")
        settings = next
        preparedKey = nil
        prepared = nil
        issue = nil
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
        if let server = args["server"] as? String { next.server = server }
        return next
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
        if settings.source == .microphone {
            let mic = BroadcastMicrophone { [weak self] sample in
                Task { @MainActor in
                    guard let self else { return }
                    _ = self.writer?.append(sample)
                    if let transport = self.transport { await transport.audio(sample) }
                    await ExtraDestinations.shared.audio(sample)
                }
            }
            try await mic.start()
            microphone = mic
        }
        programAudio = settings.source == .program ? ProgramAudioCapture() : nil
        feedingOutput = selected.id
        capture = source
        dropped = 0
        issue = nil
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
            let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            #endif
            let folder = recordingDirectory ?? directory.appendingPathComponent("Screens Recordings", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let date = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let destination = folder.appendingPathComponent("Screens \(date) \(UUID().uuidString.prefix(6)).mp4")
            writer = try FeedRecording(
                file: destination, size: settings.resolution, fps: settings.fps, rate: settings.kbps * 1000,
                microphone: settings.source != .none)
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
    func startStream() async throws -> JSONRecord {
        guard !configuring, !streaming else { throw StudioError("A stream is already starting or running.") }
        guard !settings.server.isEmpty, !key.isEmpty else {
            throw StudioError("Enter the streaming server and its stream key in Broadcast Studio.")
        }
        configuring = true
        defer { configuring = false }
        try await prepare()
        let id = UUID()
        streamID = id
        streamStartedAt = Date()
        attempts = 0
        state = .connecting
        networkTask = Task { [weak self] in await self?.publishLoop(id) }
        ExtraDestinations.shared.startAll()
        runFeed()
        return ["streaming": true, "status": BroadcastState.connecting.rawValue]
    }
    func stopStream() {
        ExtraDestinations.shared.stopAll()
        streamID = nil
        networkTask?.cancel()
        networkTask = nil
        let old = transport
        transport = nil
        Task { await old?.close() }
        state = .offline
        attempts = 0
        sentKbps = 0
        encodedFPS = 0
        cleanupIfIdle()
    }

    private func publishLoop(_ id: UUID) async {
        var failures = 0
        while streamID == id, !Task.isCancelled {
            let publisher = RTMPPublisher()
            state = failures > 0 ? .retrying : .connecting
            do {
                try await publisher.connect(
                    server: settings.server, key: key, size: settings.resolution, fps: settings.fps, rate: settings.kbps * 1000)
                guard streamID == id, !Task.isCancelled else {
                    await publisher.close()
                    return
                }
                transport = publisher
                var low = 0
                var lastDropped = dropped
                while streamID == id, !Task.isCancelled {
                    try await Task.sleep(for: .seconds(1))
                    try Task.checkCancellation()
                    let metrics = await publisher.statistics()
                    guard streamID == id else { break }
                    guard metrics.connected else { throw StudioError("The streaming connection was interrupted.") }
                    sentKbps = metrics.bytesPerSecond * 8 / 1000
                    encodedFPS = metrics.fps
                    let delivering = metrics.fps > 0 && metrics.bytesPerSecond > 0
                    low = delivering ? 0 : low + 1
                    if low >= 10 { throw StudioError("The encoder stopped delivering frames.") }
                    if delivering {
                        failures = 0
                        issue = nil
                    }
                    let slow = delivering && metrics.fps < settings.fps * 7 / 10
                    state =
                        low > 2 || slow || dropped - lastDropped > settings.fps / 5
                        ? .warning : (delivering ? .onAir : .connecting)
                    lastDropped = dropped
                }
            } catch {
                if streamID == id, !Task.isCancelled {
                    // Transport errors may include the ingest URL. Keep credentials out of status and MCP results.
                    issue = "No signal reached the streaming server. Check the server address, key, and connection."
                }
            }
            if streamID == id {
                transport = nil
                sentKbps = 0
                encodedFPS = 0
            }
            await publisher.close()
            guard streamID == id, !Task.isCancelled else { return }
            guard settings.reconnect else {
                streamID = nil
                state = .failed
                cleanupIfIdle()
                return
            }
            failures += 1
            attempts += 1
            state = .retrying
            try? await Task.sleep(for: .seconds(min(30, 1 << min(failures - 1, 5))))
        }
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
                if let audio = self.programAudio?.next(outputID: output.id, now: time) {
                    _ = self.writer?.append(audio)
                    if let transport = self.transport { await transport.audio(audio) }
                    await ExtraDestinations.shared.audio(audio)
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
                if let transport = self.transport { await transport.video(sample) }
                await ExtraDestinations.shared.video(sample)
            }
        }
    }
    private func cleanupIfIdle() {
        guard !recording, !streaming else { return }
        feedTask?.cancel()
        feedTask = nil
        microphone?.stop()
        microphone = nil
        programAudio = nil
        capture = nil
        feedingOutput = ""
    }
    var statusRecord: JSONRecord {
        [
            "state": state.rawValue, "recording": recording, "streaming": streaming, "dropped_frames": dropped,
            "configuring": configuring, "settings_editable": !busy, "studio_issue": displayedIssue ?? "",
            "microphone_access": BroadcastMicrophone.access.rawValue,
            "encoded_fps": encodedFPS, "send_kbps": sentKbps, "reconnect_attempts": attempts, "output_id": feedingOutput,
            "last_recording": lastFile?.path ?? "", "share_picker_open": recordingShare.file != nil, "issue": issue ?? ""
        ]
    }
}
