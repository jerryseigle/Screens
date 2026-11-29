import AVFoundation
import Combine
import CryptoKit

/// Clip players use the system's audio device. Each logical output has its own transport and gain.
@MainActor
final class OutputAudio: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = OutputAudio()
    struct Clip: Identifiable, Sendable {
        var id: String
        var name: String
        var url: URL
    }
    @Published private(set) var clips: [Clip] = []
    private var players: [String: (clip: Clip, player: AVAudioPlayer)] = [:]
    private var observation: AnyCancellable?
    private weak var store: StudioStore?

    func register(in store: StudioStore) {
        self.store = store
        store.registerNativeAsyncTool(
            name: "import_audio_clip",
            description:
                "Load a local audio clip for this session. Accepts MP3, AAC, WAV or other system-supported audio, up to 32 MiB.",
            inputs: CommandField.structure([
                CommandField("name", "string", "Clip name."), CommandField("data", "string", "Base64-encoded audio.")
            ]), outputSchema: CommandField.structure([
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
        store.registerNativeTool(
            name: "play_output_audio",
            description:
                "Play a clip through this machine’s audio device. Each display has its own independent playback control.",
            inputs: CommandField.structure([
                PresentationCommands.outputID, CommandField("audio_id", "string", "ID returned by list_audio_clips."),
                CommandField("volume", "number", "Playback volume from 0 to 1.", required: false, min: 0, max: 1)
            ]), outputSchema: PresentationCommands.ack
        ) { [weak store, self] args in
            guard let store, let id = args["output_id"] as? String, store.outputs.contains(where: { $0.id == id }),
                let clip = clips.first(where: { $0.id == args["audio_id"] as? String })
            else {
                throw StudioError("Choose an existing display and audio clip.")
            }
            let player = try AVAudioPlayer(contentsOf: clip.url)
            player.delegate = self
            player.volume = (args["volume"] as? NSNumber)?.floatValue ?? 1
            guard player.prepareToPlay(), player.play() else { throw StudioError("Audio playback could not start.") }
            players[id]?.player.stop()
            players[id] = (clip, player)
            try store.markPlayingAudio(clip.id, outputID: id)
            return ["ok": true]
        }
        observation = store.outputChanges.sink { [weak self] outputs in
            guard let self else { return }
            for id in self.players.keys where !outputs.contains(where: { $0.id == id && $0.isActive(.audio) }) {
                self.players.removeValue(forKey: id)?.player.stop()
            }
        }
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
        guard let playing = players[outputID], playing.player.isPlaying else { return nil }
        return (playing.clip, playing.player.currentTime, playing.player.volume)
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard let id = self.players.first(where: { $0.value.player === player })?.key else { return }
            self.players.removeValue(forKey: id)
            try? self.store?.markPlayingAudio(nil, outputID: id)
        }
    }
}
