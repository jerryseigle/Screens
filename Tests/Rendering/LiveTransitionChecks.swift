import AppKit
import SwiftUI
@testable import Screens

@main
struct LiveTransitionChecks {
    static let size = CGSize(width: 160, height: 90)

    @MainActor static func main() throws {
        _ = NSApplication.shared
        let suite = "com.churchpolished.screens.transitions-test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = StudioStore(storageURL: nil)
        let preferences = TransitionSettings(defaults: defaults)
        preferences.register(in: store)
        try store.perform("set_transition", ["channel": "slide", "kind": "fade", "duration": 1.25])
        try store.perform("set_transition", ["channel": "media", "kind": "wipe", "duration": 2])
        let catalog = try store.perform("list_transitions")
        precondition((catalog["media"] as? JSONRecord)?["kind"] as? String == "wipe")
        let reloaded = TransitionSettings(defaults: defaults)
        precondition(reloaded.slide == TransitionSpec(kind: .fade, duration: 1.25))
        precondition(reloaded.media == TransitionSpec(kind: .wipe, duration: 2))
        try store.perform("set_transition_favorite", ["kind": "wipe", "duration": 2.0, "favorite": true])
        try store.perform("set_transition_favorite", ["kind": "wipe", "duration": 2.0, "favorite": true])
        let saved = try store.perform("list_transition_presets")
        precondition((saved["favorites"] as? [JSONRecord])?.count == 1)
        let nextLaunch = TransitionSettings(defaults: defaults)
        precondition(nextLaunch.favorites == [TransitionSpec(kind: .wipe, duration: 2)])
        precondition(nextLaunch.recent.map(\.kind) == [.wipe, .fade])
        try store.perform("set_transition_favorite", ["kind": "wipe", "duration": 2, "favorite": false])
        precondition(preferences.favorites.isEmpty)
        let legacy = Data(#"[{"kind":"push","duration":0.75}]"#.utf8)
        defaults.set(legacy, forKey: "screens.transition.favorites")
        let migrated = TransitionSettings(defaults: defaults)
        let favoritesStore = StudioStore(storageURL: nil)
        migrated.register(in: favoritesStore)
        precondition(migrated.savedFavorites.first?.spec == TransitionSpec(kind: .push, duration: 0.75))
        var named: JSONRecord = ["kind": "push", "duration": 0.75, "favorite": true, "name": "Fast lyric push"]
        try favoritesStore.perform("set_transition_favorite", named)
        named["duration"] = 2.5
        named["direction"] = "top_left"
        named["name"] = "Sermon entrance"
        try favoritesStore.perform("set_transition_favorite", named)
        named["name"] = "Reading entrance"
        try favoritesStore.perform("set_transition_favorite", named)
        named.removeValue(forKey: "name")
        try favoritesStore.perform("set_transition_favorite", named)
        named["direction"] = "bottom"
        named["name"] = "Bottom entrance"
        try favoritesStore.perform("set_transition_favorite", named)
        let found = try favoritesStore.perform("list_transition_presets", ["query": "READING"])
        let matches = found["favorites"] as! [JSONRecord]
        precondition(matches.count == 1 && matches[0]["name"] as? String == "Reading entrance" && matches[0]["direction"] as? String == "top_left")
        let restored = TransitionSettings(defaults: defaults)
        precondition(restored.savedFavorites.count == 3 && restored.favorite(for: TransitionSpec(kind: .push, duration: 2.5, direction: .topLeft))?.name == "Reading entrance")
        named["name"] = ""
        try favoritesStore.perform("set_transition_favorite", named)
        precondition(migrated.savedFavorites.last?.name == nil)
        try favoritesStore.perform("set_transition", ["channel": "media", "kind": "push", "duration": 2.5, "direction": "bottom"])
        precondition(migrated.media.direction == .bottom && migrated.recent.first?.direction == .bottom)
        do {
            try store.perform("set_transition", ["channel": "media", "kind": "push", "duration": 6])
            fatalError("Duration exceeded five seconds.")
        } catch is StudioError {}

        let red = cue(color: "#FF0000"), blue = cue(color: "#0000FF"), green = cue(color: "#00FF00")
        try checkDirections(red: red, blue: blue, in: store)
        var output = StudioOutput(id: "primary", name: "Primary", live: red)
        output.channels = OutputChannels(media: red)
        var live = CaptureMoment()
        live.update(output, size: size, at: 1)
        var blueWithOverrides = blue
        var override = CueTransitionOverrides()
        override.slide = TransitionSpec(kind: .cut, duration: 0)
        override.media = TransitionSpec(kind: .wipe, duration: 2.75)
        blueWithOverrides.transitionOverrides = override
        output.live = blueWithOverrides
        output.channels?.media = blueWithOverrides
        live.update(output, size: size, at: 2)
        precondition(live.slide.settings == override.slide && live.media.settings == override.media)
        output.live = green
        live.update(output, size: size, at: 3)
        precondition(live.slide.settings == TransitionSettings.shared.slide)
        precondition(live.media.changedAt == 2 && live.media.settings == override.media)
        output.channels?.announcement = blueWithOverrides
        live.update(output, size: size, at: 4)
        precondition(live.announcement.settings == override.slide)
        for effect in CueTransition.allCases {
            let spec = TransitionSpec(kind: effect, duration: 2)
            var frame = CaptureChannelFrame(.slide)
            frame.update(red, settings: spec, at: 0, size: size)
            frame.update(blue, settings: spec, at: 10, size: size)
            if effect == .cut {
                precondition(pixel(frame, at: 10).blue > 245)
            } else {
                precondition(pixel(frame, at: 10).red > 245)
            }
            let middle = pixel(frame, at: 11)
            switch effect {
            case .cut: precondition(middle.blue > 245)
            case .dissolve:
                precondition(middle.red > 85 && middle.blue > 85 && middle.alpha > 247, "Dissolve should preserve luminance and alpha: \(middle)")
            case .fade:
                precondition(middle.alpha < 5, "Slide fade should expose underlying media at its midpoint: \(middle)")
            case .push, .reveal, .moveIn:
                precondition(pixel(frame, at: 11, x: 24).red > 245)
                precondition(pixel(frame, at: 11, x: 130).blue > 245)
            case .wipe, .waveDissolve:
                precondition(pixel(frame, at: 11, x: 24).blue > 245)
                precondition(pixel(frame, at: 11, x: 130).red > 245)
            case .door, .doorWipe, .squareWipe, .iris:
                precondition(middle.blue > 245 && pixel(frame, at: 11, x: 5).red > 245, effect.rawValue)
            case .flip:
                precondition(middle.alpha < 5, "Flip edge should be transparent.")
            case .fadeBlack, .fadeGray, .fadeWhite:
                let target = effect == .fadeBlack ? 0 : effect == .fadeWhite ? 255 : 128
                precondition(abs(middle.red - target) < 5 && abs(middle.blue - target) < 5
                             && abs(middle.green - target) < 5 && middle.alpha > 250, "\(effect): \(middle)")
            case .flyIn, .zoomIn:
                let overlap = pixel(frame, at: 11, x: effect == .flyIn ? 120 : 80)
                precondition(overlap.red > 80 && overlap.blue > 80 && overlap.alpha > 245, "\(effect): \(overlap)")
                precondition(pixel(frame, at: 11, x: 5).blue < 5)
            case .randomSquares, .randomPixels, .kaleidoscopeWipe:
                let samples = [18, 40, 73].flatMap { y in
                    [10, 30, 58, 80, 115, 145].map { x in pixel(frame, at: 11, x: x, y: y) }
                }
                precondition(samples.contains { $0.blue > 235 } && samples.contains { $0.red > 235 }, effect.rawValue)
            }
            precondition(pixel(frame, at: 12).blue > 245)
        }

        var lane = CaptureChannelFrame(.slide)
        let dissolve = TransitionSpec(kind: .dissolve, duration: 2)
        lane.update(red, settings: dissolve, at: 5, size: size)
        lane.update(blue, settings: dissolve, at: 6, size: size)
        let midway = pixel(lane, at: 7)
        lane.update(green, settings: dissolve, at: 7, size: size)
        let firstInterruptedFrame = pixel(lane, at: 7)
        precondition(abs(firstInterruptedFrame.red - midway.red) < 4 && abs(firstInterruptedFrame.blue - midway.blue) < 4)
        let continuing = pixel(lane, at: 8)
        precondition(continuing.red > 20 && continuing.blue > 20 && continuing.green > 85)
        lane.update(nil, settings: dissolve, at: 8, size: size)
        precondition(pixel(lane, at: 8).alpha == 0)
        lane.update(red, settings: dissolve, at: 9, size: size)
        precondition(pixel(lane, at: 9).alpha == 0 && pixel(lane, at: 10).alpha > 100)
        print("\(CueTransition.allCases.count) transition effects, nine directions on five effects, rendered frames, exact timing, favorites and recents, local cue overrides, continuing media transitions, interrupted takes and immediate clears passed.")
    }

    @MainActor private static func checkDirections(red: LiveCue, blue: LiveCue, in store: StudioStore) throws {
        let directional = CueTransition.allCases.filter(\.supportsDirection)
        precondition(directional.count == 5)
        let old = try JSONDecoder().decode(TransitionSpec.self, from: Data(#"{"kind":"wipe","duration":1}"#.utf8))
        precondition(old.direction == nil && old.effectiveDirection == .left)
        for effect in directional {
            for direction in TransitionDirection.allCases {
                let spec = TransitionSpec(kind: effect, duration: 2, direction: direction)
                let decoded = try JSONDecoder().decode(TransitionSpec.self, from: JSONEncoder().encode(spec))
                precondition(decoded == spec)
                var frame = CaptureChannelFrame(.slide)
                frame.update(red, settings: spec, at: 1, size: size)
                frame.update(blue, settings: spec, at: 2, size: size)
                if direction == .center {
                    let center = pixel(frame, at: 3)
                    let edge = pixel(frame, at: 3, x: 5)
                    if effect == .reveal { precondition(center.red > 245 && edge.blue > 245) }
                    else { precondition(center.blue > 100 && edge.blue < 10) }
                } else {
                    let vector = direction.offset(in: CGSize(width: 1, height: 1))
                    // Bitmap row zero is at the bottom while SwiftUI lays out from the top.
                    let x = Int(80 + 50 * vector.width)
                    let y = Int(45 - 28 * vector.height)
                    let entering = pixel(frame, at: 3, x: x, y: y)
                    let opposite = pixel(frame, at: 3, x: 160 - x, y: 90 - y)
                    precondition(entering.blue > 95 && opposite.blue < 10, "\(effect) \(direction): \(entering) vs \(opposite)")
                    precondition(opposite.red > 95 && entering.alpha > 245)
                }
                precondition(pixel(frame, at: 4).blue > 245)
            }
        }
        let override: JSONRecord = ["scope": "slide", "target_id": store.selectedItem!.slides[0].id,
                                    "channel": "slide", "kind": "wipe", "duration": 1.5, "direction": "bottom_left"]
        let result = try store.perform("set_transition_override", override)
        precondition((result["override"] as? JSONRecord)?["direction"] as? String == "bottom_left")
        let stored = try JSONDecoder().decode(ServicePlan.self, from: JSONEncoder().encode(store.service))
        precondition(stored.items.first(where: { $0.id == store.selectedItem!.id })?.slides.first?.transitionOverrides?.slide?.direction == .bottomLeft)
    }

    private static func cue(color: String) -> LiveCue {
        var shape = SlideObject(text: "")
        shape.kind = .rectangle
        shape.width = 1
        shape.height = 1
        shape.color = color
        let slide = StudioSlide(label: "Frame", theme: .ink, objects: [shape])
        return LiveCue(itemID: "check", itemTitle: "Test", slide: slide, backgroundOnly: false)
    }

    @MainActor private static func pixel(_ channel: CaptureChannelFrame, at time: Double, x: Int = 80, y: Int = 45) -> (red: Int, green: Int, blue: Int, alpha: Int) {
        let renderer = ImageRenderer(content: channel.content(at: time).frame(width: size.width, height: size.height))
        renderer.proposedSize = ProposedViewSize(size)
        var bytes = [UInt8](repeating: 0, count: 4)
        bytes.withUnsafeMutableBytes { storage in
            let context = CGContext(data: storage.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.clear(CGRect(x: 0, y: 0, width: 1, height: 1))
            context.translateBy(x: -CGFloat(x), y: -CGFloat(y))
            renderer.render { _, draw in draw(context) }
        }
        return (Int(bytes[0]), Int(bytes[1]), Int(bytes[2]), Int(bytes[3]))
    }
}
