import AVFoundation

/// Uses generated silence and an isolated store, with no audience windows or broadcast sessions.
@main
struct ServiceAudioChecks {
    @MainActor static func main() async throws {
        let store = StudioStore(storageURL: nil)
        let audio = OutputAudio()
        audio.register(in: store)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16000)!
        buffer.frameLength = buffer.frameCapacity
        buffer.floatChannelData![0].initialize(repeating: 0, count: Int(buffer.frameLength))
        do { try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer) }
        let clip = try await store.performAsync("import_audio_clip", ["name": "Silence", "data": try Data(contentsOf: url).base64EncodedString()])
        let id = clip["audio_id"] as! String
        let roomVolume = 0.67
        func status(_ output: String) throws -> JSONRecord { try store.perform("get_output_audio_playback", ["output_id": output]) }
        try store.perform("play_service_audio", ["audio_id": id, "volume": roomVolume])
        let all = ["main", "stage"]
        let shared = try status("main")["linked_output_ids"] as? [String]
        precondition(shared == all)
        try store.perform("set_output_look", ["output_id": "stage", "visible_layers": ["slide"]])
        precondition(audio.playback("main")?.volume == Float(roomVolume) && audio.playback("stage")?.volume == 0)
        try store.perform("set_output_look", ["output_id": "main", "visible_layers": []])
        precondition(audio.playback("main")?.volume == 0 && audio.playback("stage")?.volume == 0)
        try store.perform("reset_output_look", ["output_id": "stage"])
        precondition(audio.playback("stage")?.volume == Float(roomVolume))
        try store.perform("play_output_audio", ["output_id": "main", "audio_id": id, "volume": 0.25])
        let separate = try status("main")["linked_output_ids"] as? [String]
        let retained = try status("stage")["linked_output_ids"] as? [String]
        precondition(separate == ["main"] && retained == ["stage"])
        try store.perform("clear_output_channel", ["output_id": "main", "channel": "audio"])
        precondition(audio.playback("main") == nil && audio.playback("stage") != nil)
        try store.perform("set_output_look", ["output_id": "main", "follows_service": false])
        let result = try store.perform("play_service_audio", ["audio_id": id])
        precondition(result["output_ids"] as? [String] == ["stage"] && audio.playback("main") == nil)
        do {
            _ = try store.perform("play_service_audio", ["audio_id": "missing"])
            preconditionFailure("A missing clip was accepted.")
        } catch { precondition(audio.playback("stage") != nil) }
        for _ in 0..<60 where store.outputs[1].isActive(.audio) {
            try await Task.sleep(for: .milliseconds(100))
        }
        precondition(audio.playback("stage") == nil && !store.outputs[1].isActive(.audio))
        print("Shared audio, per-output gain, independent replacement, clear and playback completion passed.")
    }
}
