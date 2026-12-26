import AppKit
import AVFoundation
import SwiftUI
@testable import Screens

/// Checks the sound meters over the selected display's picture and their commands. Nothing is heard: the tone it makes
/// goes only to the stream mix. Run with Scripts/check-display-meters.sh, which can also save a picture.
@main
@MainActor
struct DisplayMetersChecks {
    static var failures = 0
    static func check(_ passed: Bool, _ what: String) {
        print(passed ? "ok" : "FAILED", what)
        if !passed { failures += 1 }
    }
    static func wait(_ seconds: Double = 0.5) async throws { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    static func main() async throws {
        guard CommandLine.arguments.contains("--screens-ui-test") else { throw StudioError("Run this check with its script, which keeps it away from the real library.") }
        _ = NSApplication.shared
        let store = ScreensSession.store
        let window = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 1300, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = NSHostingView(rootView: WorkspaceView(store: store))
        window.orderFront(nil)
        try await wait(1.5)
        func meters() -> [SoundMeterView] {
            func all(_ view: NSView) -> [SoundMeterView] { (view as? SoundMeterView).map { [$0] } ?? view.subviews.flatMap(all) }
            return window.contentView.map(all) ?? []
        }
        func read(_ args: JSONRecord? = nil) throws -> JSONRecord { try store.perform(args == nil ? "get_audio_meters" : "set_audio_meters", args ?? [:]) }
        func top(_ state: JSONRecord, _ key: String) -> Double { (state[key] as? [Double])?.max() ?? -999 }

        var state = try read()
        let count = ScreensAudio.shared.channelCount
        check(state["visible"] as? Bool == true && state["source"] as? String == "everything", "the meters start on, showing everything")
        check(meters().count == count, "one display has a meter for each channel")
        check(state["output_id"] as? String == store.selectedOutput?.id && state["audible"] as? Bool == false, "the command names the selected display and reads silence")
        if let other = store.outputs.first(where: { $0.id != store.selectedOutput?.id }) {
            _ = try store.perform("select_output", ["output_id": other.id])
            try await wait()
            check(try read()["output_id"] as? String == other.id && meters().count == count, "they follow the selected display")
        }

        picture(window, "silent")
        let sound = ScreensAudio.shared
        try sound.start()
        var phase = 0.0
        let step = 2 * Double.pi * 500 / sound.format.sampleRate
        let tone = AVAudioSourceNode(format: sound.format) { _, _, frames, data in
            for frame in 0..<Int(frames) {
                phase += step
                for buffer in UnsafeMutableAudioBufferListPointer(data) { buffer.mData!.assumingMemoryBound(to: Float.self)[frame] = Float(sin(phase)) * 0.5 }
            }
            return noErr
        }
        sound.engine.attach(tone)
        sound.engine.connect(tone, to: sound.streamMix, format: sound.format)
        try await wait(1)
        state = try read()
        // The level falls a little between buffers, so the held peak is the exact one.
        check(abs(top(state, "held_peaks") + 6) < 0.3 && abs(top(state, "levels") + 6) < 4 && state["audible"] as? Bool == true, "a tone at -6 dBFS peaks at \(top(state, "held_peaks"))")
        check(top(state, "room_levels") < -100, "it stays out of the room")
        check((meters().first?.accessibilityValue() as? String)?.contains("dB") == true, "the meters on screen show it")
        picture(window, "playing")
        if let slide = store.selectedSlide, let id = store.selectedOutput?.id {
            _ = try? store.perform("edit_slide", ["slide_id": slide.id, "background_color": "#F4F1E8"])
            _ = try store.perform("show_slide", ["slide_id": slide.id, "output_id": id])
            try await wait(1.5)
            picture(window, "bright")
            // BACKDROP names a picture to see the meters over, since they let some of it through.
            if let file = ProcessInfo.processInfo.environment["BACKDROP"], let data = FileManager.default.contents(atPath: file) {
                let media = try store.perform("import_media", ["name": "Backdrop", "mime_type": "image/png", "data": data.base64EncodedString()])
                _ = try store.perform("edit_slide", ["slide_id": slide.id, "background_color": ""])
                _ = try store.perform("show_slide", ["slide_id": slide.id, "output_id": id])
                _ = try store.perform("show_media", ["media_id": media["media_id"] ?? "", "output_id": id])
                try await wait(2.5)
                picture(window, "backdrop")
            }
        }
        check(top(try read(["source": "room"]), "levels") < -100, "Room only leaves out the stream's sound")
        check(top(try read(["source": "stream"]), "levels") > -10, "Stream only shows it")

        state = try read(["visible": false])
        try await wait()
        check(meters().isEmpty && state["visible"] as? Bool == false && state["output_id"] == nil, "hiding them takes them away")
        check(top(state, "stream_levels") > -10, "the levels can still be read while they are hidden")
        check((try? read([:])) == nil && (try? read(["source": "nothing"])) == nil, "an empty or unknown choice is refused")
        _ = try read(["visible": true, "source": "everything"])
        try await wait()
        check(meters().count == count, "showing them brings them back")
        sound.engine.disconnectNodeOutput(tone)
        sound.engine.stop()
        guard failures == 0 else { exit(1) }
        print("Verified the sound meters and their commands.")
        exit(0)
    }

    static func picture(_ window: NSWindow, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["PICTURES"], let view = window.contentView,
              let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("meters-\(name).png"))
    }
}
