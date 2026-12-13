import AVFoundation
import Combine
import CryptoKit

/// A service-wide cue shares one audio clock and plays once through Screens' sound engine, at the Clips level.
@MainActor
final class OutputAudio: NSObject, ObservableObject {
    static let shared = OutputAudio()
    struct Clip: Identifiable, Sendable {
        var id: String
        var name: String
        var url: URL
    }
    @Published private(set) var clips: [Clip] = []
    private struct Playback {
        let clip: Clip
        let player: ClipPlayer
        let volume: Float
        var outputIDs: Set<String>
        var audibleIDs: Set<String> = []
    }
    private var playbacks: [Playback] = []
    private var observation: AnyCancellable?
    private weak var store: StudioStore?

    static var importFields: [CommandField] {
        [CommandField("name", "string", "Clip name."), CommandField("data", "string", "Base64-encoded audio, up to 32 MiB before encoding.")]
    }

    func register(in store: StudioStore) {
        self.store = store
        store.registerNativeAsyncTool(
            name: "import_audio_clip",
            description:
                "Load a local audio clip for this session. Accepts MP3, AAC, WAV or other system-supported audio, up to 32 MiB.",
            inputs: CommandField.structure(Self.importFields), outputSchema: CommandField.structure([
                CommandField("audio_id", "string", "ID of the imported clip.")
            ])
        ) { [self] args in
            let payload = args["data"] as? String ?? ""
            let name = args["name"] as? String ?? ""
            let clip = try await Task.detached(priority: .utility) { try Self.prepare(payload, name: name) }.value
            if !clips.contains(where: { $0.id == clip.id }) { clips.append(clip) }
            return ["audio_id": clip.id]
        }
        store.registerNativeTool(
            name: "list_audio_clips", description: "List the audio clips available in this session.",
            inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                CommandField("clips", "array", "Clips imported for this session.", items: CommandField.structure([
                    CommandField("id", "string", "Audio clip ID."), CommandField("name", "string", "Display name.")
                ]))
            ]), readOnly: true
        ) { [self] _ in
            ["clips": clips.map { ["id": $0.id, "name": $0.name] }]
        }
        let playbackFields = [
            CommandField("audio_id", "string", "ID returned by list_audio_clips."),
            CommandField("volume", "number", "Playback volume from 0 to 1.", required: false, min: 0, max: 1)
        ]
        store.registerNativeTool(
            name: "play_output_audio",
            description:
                "Play a clip through this machine’s audio device. Each display has its own independent playback control.",
            inputs: CommandField.structure([PresentationCommands.outputID] + playbackFields), outputSchema: PresentationCommands.ack
        ) { [weak store, self] args in
            guard let store, let id = args["output_id"] as? String, store.ownOutputs.contains(where: { $0.id == id }) else {
                throw StudioError("Choose an existing display.")
            }
            try play(args, on: [id], in: store)
            return ["ok": true]
        }
        store.registerNativeTool(name: "play_service_audio",
                                 description: "Start a clip in sync on all displays that follow the service. Room playback sounds once. Each display's Audio layer controls its own contribution, including its broadcast feed.",
                                 inputs: CommandField.structure(playbackFields),
                                 outputSchema: CommandField.structure([CommandField("output_ids", "array", "Displays receiving this clip.", items: ["type": "string"])])) { [weak store, self] args in
            guard let store else { throw StudioError("The service has closed.") }
            let ids = store.ownOutputs.filter { $0.displayLook.followsService }.map(\.id)
            guard !ids.isEmpty else { throw StudioError("No displays follow the service. Send the clip to an individual display or turn on Follow service.") }
            try play(args, on: ids, in: store)
            return ["output_ids": ids]
        }
        store.registerNativeTool(name: "get_output_audio_playback", description: "Read the playing clip, its position and gain, and the displays sharing its audio clock.",
                                 inputs: CommandField.structure([PresentationCommands.outputID]), outputSchema: CommandField.structure([
                                    CommandField("playing", "boolean", "True while the clip is running, even if this display mutes it."),
                                    CommandField("audio_id", "string", "Current clip.", required: false),
                                    CommandField("position_seconds", "number", "Playhead in seconds.", required: false),
                                    CommandField("volume", "number", "Requested playback gain.", required: false),
                                    CommandField("effective_volume", "number", "Gain delivered to this output after its Look.", required: false),
                                    CommandField("linked_output_ids", "array", "Displays sharing this clip player.", required: false, items: ["type":"string"])
                                 ]), readOnly: true) { [weak store, self] args in
            guard let id = args["output_id"] as? String, store?.ownOutputs.contains(where: { $0.id == id }) == true else {
                throw StudioError("Choose an existing display.")
            }
            guard let group = playbacks.first(where: { $0.outputIDs.contains(id) }), let signal = playback(id) else { return ["playing": false] }
            return ["playing": true, "audio_id": group.clip.id, "position_seconds": signal.seconds, "volume": group.volume,
                    "effective_volume": signal.volume, "linked_output_ids": group.outputIDs.sorted()]
        }
        observation = store.rawOutputChanges.sink { [weak self] outputs in
            self?.sync(with: outputs)
        }
    }

    private func play(_ args: JSONRecord, on outputIDs: [String], in store: StudioStore) throws {
        guard let clip = clips.first(where: { $0.id == args["audio_id"] as? String }) else { throw StudioError("Choose an imported audio clip.") }
        let player = try ClipPlayer(url: clip.url)
        player.volume = 0
        player.onFinish = { [weak self, weak player] in
            guard let self, let player, let i = self.playbacks.firstIndex(where: { $0.player === player }) else { return }
            let completed = self.playbacks.remove(at: i)
            try? self.store?.markPlayingAudio(nil, outputIDs: Array(completed.outputIDs))
        }
        try player.play()
        let ids = Set(outputIDs)
        let previous = playbacks
        for index in playbacks.indices { playbacks[index].outputIDs.subtract(ids) }
        let volume = (args["volume"] as? NSNumber)?.floatValue ?? 1
        playbacks.append(Playback(clip: clip, player: player, volume: volume, outputIDs: ids))
        do {
            // One store publication updates every membership and unmutes the new player.
            try store.markPlayingAudio(clip.id, outputIDs: outputIDs)
        } catch {
            playbacks = previous
            player.stop()
            throw error
        }
    }

    private func sync(with outputs: [StudioOutput]) {
        playbacks = playbacks.compactMap { playback in
            var group = playback
            let members = outputs.filter { group.outputIDs.contains($0.id) && $0.channels?.audio == group.clip.id }
            guard !members.isEmpty else { group.player.stop(); return nil }
            group.outputIDs = Set(members.map(\.id))
            group.audibleIDs = Set(members.filter { $0.displayLook.visibleLayers.contains(.audio) }.map(\.id))
            group.player.volume = group.audibleIDs.isEmpty ? 0 : group.volume * clipLevel
            return group
        }
    }
    /// The Clips level from Settings › Audio.
    private var clipLevel: Float { Float(AudioRouting.loudness(store?.showSetup.audio.clipLevel ?? 1)) }

    /// Applies a change of the Clips level to clips already playing.
    func refreshLevels() {
        for group in playbacks { group.player.volume = group.audibleIDs.isEmpty ? 0 : group.volume * clipLevel }
    }

    private nonisolated static func prepare(_ payload: String, name: String) throws -> Clip {
        try StudioValidation.name(name, "Clip name")
        guard payload.utf8.count <= 44_739_244, let bytes = Data(base64Encoded: payload),
            !bytes.isEmpty, bytes.count <= 32 * 1024 * 1024
        else { throw StudioError("Choose an audio file up to 32 MiB.") }
        guard (try? AVAudioPlayer(data: bytes)) != nil else { throw StudioError("This audio format could not be decoded.") }
        let id = "audio-" + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Screens Audio Clips", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(id)
        try bytes.write(to: url, options: .atomic)
        return Clip(id: id, name: name, url: url)
    }

    func playback(_ outputID: String) -> (clip: Clip, seconds: Double, volume: Float)? {
        guard let group = playbacks.first(where: { $0.outputIDs.contains(outputID) }), group.player.isPlaying else { return nil }
        return (group.clip, group.player.currentTime, group.audibleIDs.contains(outputID) ? group.volume : 0)
    }
}

/// One clip playing on its own node of Screens' sound engine.
@MainActor
final class ClipPlayer {
    private let node = AVAudioPlayerNode()
    private let file: AVAudioFile
    private var stopped = false
    var onFinish: (() -> Void)?

    init(url: URL) throws {
        file = try AVAudioFile(forReading: url)
    }

    var volume: Float {
        get { node.volume }
        set { node.volume = newValue }
    }

    func play() throws {
        try ScreensAudio.shared.start()
        let engine = ScreensAudio.shared.engine
        engine.attach(node)
        engine.connect(node, to: ScreensAudio.shared.ownMix, format: file.processingFormat)
        node.scheduleFile(file, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.stopped else { return }
                self.stopped = true
                self.detach()
                self.onFinish?()
            }
        }
        node.play()
        guard node.isPlaying else { throw StudioError("Audio playback could not start.") }
    }

    var isPlaying: Bool { !stopped && node.isPlaying }

    /// Seconds into the clip.
    var currentTime: Double {
        guard let last = node.lastRenderTime, let time = node.playerTime(forNodeTime: last), time.sampleRate > 0 else { return 0 }
        return max(0, Double(time.sampleTime) / time.sampleRate)
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        node.stop()
        detach()
    }

    private func detach() {
        if node.engine != nil { ScreensAudio.shared.engine.detach(node) }
    }
}
