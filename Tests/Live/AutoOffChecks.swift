import AppKit
import SwiftUI
@testable import Screens

/// A mixer on Auto Off steps aside only while a video can really be heard: not for a silent video, not after a video
/// stops on its last frame, and not once it is cleared. Needs a video with sound and one without, about 4 seconds long.
@main
struct AutoOffChecks {
    private struct Display: View {
        @ObservedObject var store: StudioStore
        var body: some View { if let output = store.outputs.first(where: { $0.id == "main" }) { LiveProgramView(output: output) } }
    }

    @MainActor static func main() {
        if CommandLine.arguments.contains("--output-guardian") { RunLoop.main.run(); return }
        precondition(CommandLine.arguments.contains("--screens-ui-test"))
        setvbuf(stdout, nil, _IONBF, 0)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task {
            do { try await check() } catch { fatalError(error.localizedDescription) }
            exit(0)
        }
        app.run()
    }

    @MainActor static func check() async throws {
        let store = ScreensSession.store
        // The operator window starts this; nothing else of the app is needed here.
        InputAudio.shared.start(store)
        try store.perform("set_audio_routing", ["master_level": 0])
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 64, height: 36), styleMask: .borderless, backing: .buffered, defer: false)
        window.level = .floating
        window.contentView = NSHostingView(rootView: Display(store: store))
        window.orderFrontRegardless()

        func add(_ path: String) throws -> String {
            try store.perform("link_media", ["path": path])["media_id"] as! String
        }
        let loud = try add(CommandLine.arguments[1]), silent = try add(CommandLine.arguments[2])
        let mixer = try store.perform("create_audio_input", ["name": "Mixer", "audio_device_uid": "not-connected"])["audio_input_id"] as! String
        precondition(store.showSetup.inputs.audioInputs.first?.mode == .autoOff, "A new mixer steps aside for videos without being told.")
        func mixerOn() throws -> Bool {
            (try store.perform("get_input_audio_status", [:])["inputs"] as! [JSONRecord]).first { $0["input_id"] as? String == mixer }!["on"] as! Bool
        }
        /// Seconds until the mixer is on or off as asked, or nil if it never is.
        func wait(on: Bool, upTo seconds: Double) async throws -> Double? {
            let start = Date()
            while Date().timeIntervalSince(start) < seconds {
                if try mixerOn() == on { return Date().timeIntervalSince(start) }
                try await Task.sleep(for: .milliseconds(20))
            }
            return nil
        }
        func play(_ id: String) throws { try store.perform("play_service_media", ["media_id": id]) }
        func clear() throws { try store.perform("clear_output", ["output_id": "main"]) }
        let first = try mixerOn()
        precondition(first, "The mixer is heard with nothing playing.")

        try store.perform("set_media_adjustments", ["media_id": loud, "volume": 1, "ending": "loop"])
        try play(loud)
        let off = try await wait(on: false, upTo: 2)
        precondition(off != nil, "The mixer steps aside when a video with sound starts.")
        let early = try await wait(on: true, upTo: 6)
        precondition(early == nil, "It stays aside while the video loops, not back after \(early ?? 0) seconds.")
        try clear()
        let back = try await wait(on: true, upTo: 8)
        print("Off \(off!) s after the video starts, back \(back ?? -1) s after it is cleared.")
        precondition(back != nil && back! < 1.5, "The mixer comes back soon after the video is cleared.")

        try store.perform("set_media_adjustments", ["media_id": loud, "ending": "hold"])
        try play(loud)
        let seen1 = try await wait(on: false, upTo: 2)
        precondition(seen1 != nil, "It steps aside for a video that plays once.")
        let held = try await wait(on: true, upTo: 6)
        precondition(held != nil, "It comes back when the video stops on its last frame.")
        try clear()

        try store.perform("set_media_adjustments", ["media_id": silent, "volume": 1])
        try play(silent)
        let seen2 = try await wait(on: false, upTo: 2)
        precondition(seen2 == nil, "A video with no sound in it doesn't cut the mixer.")
        try clear()
        try store.perform("set_media_adjustments", ["media_id": loud, "volume": -1, "ending": "loop"])
        try play(loud)
        let seen3 = try await wait(on: false, upTo: 2)
        precondition(seen3 == nil, "A video played silently doesn't cut the mixer.")
        try store.perform("set_media_adjustments", ["media_id": loud, "volume": 1])
        let seen4 = try await wait(on: false, upTo: 2)
        precondition(seen4 != nil, "Turning its sound up while it plays does.")
        try clear()
        let seen5 = try await wait(on: true, upTo: 2)
        precondition(seen5 != nil)

        let slide = store.service.items.flatMap(\.slides).first { !$0.text.isEmpty }!
        // Words with no media of their own, so the video stays up behind them.
        try store.perform("clear_slide_media", ["slide_id": slide.id])
        func videoIsUp() -> Bool { store.outputs.first { $0.id == "main" }?.visibleMedia?.backgroundMedia?.id == loud }
        // With nothing chosen for it, a video by itself is heard and one behind words isn't.
        try store.perform("set_media_adjustments", ["media_id": loud, "reset": true])
        try play(loud)
        let alone = try await wait(on: false, upTo: 2)
        precondition(alone != nil, "A movie nobody has changed is heard, and the mixer steps aside.")
        try store.perform("show_slide", ["output_id": "main", "slide_id": slide.id])
        let behind = try await wait(on: true, upTo: 2)
        precondition(behind != nil && videoIsUp(), "Words over it turn it off, and the mixer comes back.")
        try store.perform("clear_service_layers", ["output_id": "main", "channels": ["slide"]])
        let after = try await wait(on: false, upTo: 2)
        precondition(after == nil && videoIsUp(), "Clearing the words doesn't bring its sound back in the middle of a song.")
        // By itself it plays once and stops, and words over it start it looping again.
        func position() -> Double {
            guard let cue = store.outputs.first(where: { $0.id == "main" })?.visibleMedia, let asset = cue.backgroundMedia else { return -1 }
            return MovieFrames.shared.time(asset: asset, playbackID: cue.takeID)?.elapsed ?? -1
        }
        try clear()
        try play(loud)
        let started = try await wait(on: false, upTo: 2)
        let finished = try await wait(on: true, upTo: 7)
        precondition(started != nil && finished != nil, "A movie plays once, and the mixer comes back when it stops.")
        let stopped = position()
        try await Task.sleep(for: .seconds(1))
        precondition(videoIsUp() && stopped > 3 && abs(position() - stopped) < 0.05, "It holds its last frame, at \(stopped) then \(position()).")
        try store.perform("show_slide", ["output_id": "main", "slide_id": slide.id])
        try await Task.sleep(for: .seconds(1.5))
        let running = position()
        precondition(running > 0.3 && running < 3, "Behind words it plays again, at \(running).")
        try await Task.sleep(for: .seconds(4))
        let around = position()
        try await Task.sleep(for: .milliseconds(500))
        precondition(position() != around, "It keeps looping behind words.")
        try store.perform("set_media_adjustments", ["media_id": loud, "sound": "on"])
        try store.perform("show_slide", ["output_id": "main", "slide_id": slide.id])
        let always = try await wait(on: false, upTo: 2)
        precondition(always != nil, "Always on plays behind words too.")
        try clear()
        let quiet = try await wait(on: true, upTo: 2)
        precondition(quiet != nil)
        try play(silent)
        let soundless = try await wait(on: false, upTo: 2)
        precondition(soundless == nil, "A movie with no sound in it leaves the mixer alone.")
        try clear()

        let object = try store.perform("insert_slide_object", ["slide_id": slide.id, "kind": "video", "media_id": loud])["object_id"] as! String
        try store.perform("edit_slide_object", ["object_id": object, "video_sound": true])
        try store.perform("show_slide", ["output_id": "main", "slide_id": slide.id])
        let seen6 = try await wait(on: false, upTo: 2)
        precondition(seen6 != nil, "It steps aside for a video on a slide.")
        try clear()
        let seen7 = try await wait(on: true, upTo: 2)
        precondition(seen7 != nil, "It comes back when the slide is cleared.")
        print("Verified Auto Off with a looping, finished, silent and cleared video, and a video on a slide.")
    }
}
