import AVFoundation
import AppKit

@testable import Screens

/// Pass an optional loopback RTMP receiver address as the second argument.
@main struct BroadcastChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try verifyAudio(directory)
        let store = StudioStore(storageURL: nil)
        let defaults = UserDefaults(suiteName: "screens-broadcast-check-" + UUID().uuidString)!
        let coordinator = BroadcastCoordinator(defaults: defaults, recordingDirectory: directory)
        coordinator.register(in: store)
        DeskNavigation.shared.register(in: store)
        let catalog = Dictionary(uniqueKeysWithValues: store.tools.map { ($0["name"] as! String, $0) })
        func checked(_ name: String, _ arguments: JSONRecord = [:]) async throws -> JSONRecord {
            let schema = catalog[name]!["outputSchema"] as! JSONRecord
            precondition(!(schema["required"] as? [String] ?? []).isEmpty, "\(name) must describe its result.")
            let result = try await store.performAsync(name, arguments)
            try CommandValidation.validate(result, schema: schema, key: name)
            return result
        }
        let configInput = catalog["set_broadcast_settings"]!["inputSchema"] as! JSONRecord
        let configFields = configInput["properties"] as! [String: JSONRecord]
        precondition(configFields["fps"]?["enum"] as? [Int] == [24, 30, 60])
        do {
            try CommandValidation.validate(["fps": 25], schema: configInput, key: "set_broadcast_settings")
            fatalError("An unsupported frame rate passed command validation.")
        } catch is StudioError {}
        _ = try await checked("get_broadcast_settings")
        let idle = try await checked("get_broadcast_status")
        precondition(idle["microphone_access"] as? String == BroadcastMicrophone.access.rawValue)
        precondition(catalog["request_broadcast_microphone_access"] != nil)
        if BroadcastMicrophone.access != .notDetermined {
            let permission = try await checked("request_broadcast_microphone_access")
            precondition(permission["microphone_access"] as? String == idle["microphone_access"] as? String)
        }
        let toneURL = directory.appendingPathComponent("silent-test-driver.wav")
        let audioBytes = try Data(contentsOf: toneURL).base64EncodedString()
        let imported = try await checked("import_audio_clip", ["name": "Offline tone", "data": audioBytes])
        let audioClips = try await checked("list_audio_clips")["clips"] as? [[String: String]]
        precondition(audioClips?.contains { $0["id"] == imported["audio_id"] as? String } == true)
        _ = try await checked("open_live_controls", ["channel": "audio", "output_id": "main"])
        do {
            _ = try await checked("import_live_audio_clip", ["name": "Unreadable clip", "data": "invalid!"])
            fatalError("Invalid audio was accepted.")
        } catch is StudioError {}
        let failed = try await checked("get_live_draft")
        precondition((failed["audio_import_issue"] as? String)?.isEmpty == false)
        let audioDraft = try await checked("import_live_audio_clip", ["name": "Offline tone", "data": audioBytes])
        precondition(audioDraft["audio_id"] as? String == imported["audio_id"] as? String)
        precondition(audioDraft["audio_import_issue"] as? String == "" && audioDraft["can_send_to_following"] as? Bool == true)
        precondition(Set(audioDraft["following_output_ids"] as! [String]) == Set(store.outputs.filter { $0.displayLook.followsService }.map(\.id)))
        precondition((audioDraft["available_items"] as! [[String: String]]).contains { $0["id"] == imported["audio_id"] as? String })
        precondition(store.outputs.allSatisfy { !$0.isActive(.audio) })
        let slides = store.service.items.flatMap(\.slides)
        let source = slides.first(where: { !$0.text.isEmpty && $0.theme != .aurora })!
        try verifyClearControls(store, slideID: source.id, audioID: imported["audio_id"] as! String)
        try store.perform("show_slide", ["output_id": "main", "slide_id": source.id])
        try store.perform("show_slide", ["output_id": "stage", "slide_id": slides[0].id, "background_only": true])
        for channel in ["overlay", "message", "stage"] {
            try store.perform("show_output_text", ["output_id": "main", "channel": channel, "text": channel])
        }
        try store.perform(
            "show_output_slide_channel", ["channel": "announcement", "output_id": "main", "slide_id": slides[0].id])
        try store.perform("clear_output_channel", ["channel": "media", "output_id": "main"])
        func mainOutput() -> StudioOutput { store.outputs.first(where: { $0.id == "main" })! }
        precondition(mainOutput().isActive(.slide) && !mainOutput().isActive(.media) && mainOutput().isActive(.announcement))
        precondition(store.outputs.first(where: { $0.id == "stage" })!.isActive(.media))
        for channel in ["announcement", "stage", "overlay", "message"] {
            try store.perform("clear_output_channel", ["channel": channel, "output_id": "main"])
        }
        try store.perform("show_output_slide_channel", ["channel": "media", "slide_id": source.id, "output_id": "main"])
        try store.perform("clear_output_channel", ["channel": "slide", "output_id": "main"])
        precondition(!mainOutput().isActive(.slide) && mainOutput().isActive(.media))
        try store.perform("show_slide", ["slide_id": source.id, "output_id": "main"])
        try verifyPixels(store)
        for preset in FeedSize.allCases {
            _ = try await checked(
                "set_broadcast_settings", ["output_id": "main", "resolution": preset.rawValue, "fps": 24, "bitrate_kbps": 5000])
            _ = try await checked("start_recording")
            try await Task.sleep(for: .milliseconds(650))
            let stopped = try await checked("stop_recording")
            let url = URL(fileURLWithPath: stopped["file"] as! String)
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let dimensions = try await tracks[0].load(.naturalSize)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            precondition(audio.count == 1, "Program audio must travel in the recording.")
            let duration = try await asset.load(.duration)
            precondition(
                Int(dimensions.width) == preset.width && Int(dimensions.height) == preset.height && duration.seconds > 0.3)
            print("Recorded", preset.rawValue, dimensions, "for", duration.seconds, "seconds:", url.path)
        }
        if CommandLine.arguments.count > 2 {
            let address = CommandLine.arguments[2]
            guard let url = URL(string: address), url.host == "127.0.0.1" else {
                throw StudioError("Test receiver must be loopback.")
            }
            let argument = CommandLine.arguments.first { $0.hasPrefix("--resolution=") }
            let resolution = argument.map { String($0.dropFirst("--resolution=".count)) } ?? "720p"
            try store.perform(
                "set_broadcast_settings",
                [
                    "server": address, "stream_key": "local-check", "resolution": resolution,
                    "reconnect": CommandLine.arguments.contains("--reconnect")
                ])
            _ = try await checked("start_stream")
            for _ in 0..<100 {
                if coordinator.onAirOutputID == "main" && coordinator.sentKbps > 0 { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard coordinator.onAirOutputID == "main", coordinator.sentKbps > 0 else {
                throw StudioError("Receiver never accepted video: \(coordinator.statusRecord)")
            }
            if CommandLine.arguments.contains("--reconnect") {
                for _ in 0..<350 {
                    if coordinator.attempts > 0 && coordinator.onAirOutputID == "main" && coordinator.sentKbps > 0 { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                guard coordinator.attempts > 0, coordinator.onAirOutputID == "main", coordinator.sentKbps > 0 else {
                    throw StudioError("The local stream did not recover: \(coordinator.statusRecord)")
                }
                print("Recovered the interrupted local stream.")
            }
            try await Task.sleep(for: .seconds(2))
            print("Local streaming status:", coordinator.statusRecord)
            _ = try await checked("stop_stream")
            try await Task.sleep(for: .milliseconds(300))
        }
        print("Verified independent layers and capture at every resolution.")
    }

    @MainActor private static func verifyClearControls(_ store: StudioStore, slideID: String, audioID: String) throws {
        let item = store.selectedItem!
        try store.perform("add_slide", ["item_id": item.id, "label": "Background only", "theme": "forest"])
        let backdrop = store.selectedSlide!
        try store.perform("show_slide", ["output_id": "main", "slide_id": backdrop.id])
        func mainOutput() -> StudioOutput { store.outputs.first { $0.id == "main" }! }
        precondition(mainOutput().channelRecord["active"] as? [String] == ["media"])
        let original = mainOutput()
        try store.perform("clear_output_channel", ["output_id": "main", "channel": "slide"])
        precondition(mainOutput() == original, "Clearing inactive content must leave the current cue intact.")

        let feed = try FeedCapture(size: .hd)
        for id in ["main", "stage"] {
            try store.perform("show_slide", ["output_id": id, "slide_id": slideID])
            for channel in ["overlay", "message", "stage"] {
                try store.perform("show_output_text", ["output_id": id, "channel": channel, "text": channel])
            }
            try store.perform("show_output_slide_channel", ["output_id": id, "channel": "announcement", "slide_id": slideID])
            try store.perform("play_output_audio", ["output_id": id, "audio_id": audioID, "volume": 0])
            precondition(OutputAudio.shared.playback(id) != nil)
        }
        let stage = store.outputs.first { $0.id == "stage" }!
        precondition(mainOutput().channelRecord["active"] as? [String] == LiveChannel.allCases.map(\.rawValue))
        precondition(feed.image(for: mainOutput()) != nil)
        try store.perform("clear_output_channel", ["output_id": "main", "channel": "audio"])
        precondition(OutputAudio.shared.playback("main") == nil && OutputAudio.shared.playback("stage") != nil)
        try store.perform("play_output_audio", ["output_id": "main", "audio_id": audioID, "volume": 0])
        try store.perform("clear_output", ["output_id": "main"])
        try store.perform("clear_output", ["output_id": "main"])
        precondition(!mainOutput().hasContent && OutputAudio.shared.playback("main") == nil)
        precondition(store.outputs.first { $0.id == "stage" } == stage && OutputAudio.shared.playback("stage") != nil)
        let cleared = feed.image(for: mainOutput())!
        CVPixelBufferLockBaseAddress(cleared, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(cleared, .readOnly) }
        let rowSize = CVPixelBufferGetBytesPerRow(cleared)
        let base = CVPixelBufferGetBaseAddress(cleared)!
        for y in 0..<CVPixelBufferGetHeight(cleared) {
            let row = base.advanced(by: y * rowSize).assumingMemoryBound(to: UInt32.self)
            for x in 0..<CVPixelBufferGetWidth(cleared) { precondition(row[x] & 0x00ffffff == 0, "The first frame after Clear All must be black.") }
        }
        try store.perform("clear_output", ["output_id": "stage"])
        print("Verified seven active channels, background-only status, isolated audio playback and the first cleared frame.")
    }

    @MainActor private static func verifyAudio(_ directory: URL) throws {
        let tone = directory.appendingPathComponent("silent-test-driver.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 88200)!
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][i] = Float(0.25 * sin(Double(i) * 0.07)) }
        do {
            let file = try AVAudioFile(forWriting: tone, settings: format.settings)
            try file.write(from: buffer)
        }
        let capture = ProgramAudioCapture()
        let now = CMTimeAdd(CMClockGetTime(CMClockGetHostTimeClock()), CMTime(value: 1, timescale: 25))
        let sample = capture.next(playing: (OutputAudio.Clip(id: "tone", name: "Tone", url: tone), 0.04, 1), now: now)!
        let (decoded, _) = BroadcastMicrophone.pcm(sample)!
        let capacity = Int(decoded.frameLength)
        let peak = (0..<capacity).map { abs(decoded.floatChannelData![0][$0]) }.max()!
        precondition(peak > 0.1 && peak < 0.35 && decoded.format.sampleRate == 48000)
    }

    @MainActor private static func verifyPixels(_ store: StudioStore) throws {
        try store.perform("clear_output", ["output_id": "stage"])
        try store.perform("show_output_text", ["channel": "stage", "text": "Yellow stage cue", "output_id": "stage"])
        let image = try FeedCapture(size: .hd).image(for: store.outputs.first(where: { $0.id == "stage" })!)!
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        let bytes = CVPixelBufferGetBaseAddress(image)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(image)
        var yellow = 0
        for y in 0..<720 {
            for x in 0..<1280 {
                let i = y * stride + x * 4
                if bytes[i] < 100 && bytes[i + 1] > 145 && bytes[i + 2] > 160 { yellow += 1 }
            }
        }
        precondition(yellow > 60, "The captured audience feed must include the selected display’s stage text.")
        precondition(store.outputs.first(where: { $0.id == "main" })?.channels?.stage == nil)
    }
}
