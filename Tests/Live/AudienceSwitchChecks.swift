import AppKit
import SwiftUI
@testable import Screens

/// The Audience button: which display goes on which screen, the X and Escape over the operator's own screen, and off and
/// on again. On a Mac with one screen it fills that screen, unseen, for a moment.
@main struct AudienceSwitchChecks {
    @MainActor static func main() async throws {
        if CommandLine.arguments.contains("--output-guardian") { while true { try await Task.sleep(for: .seconds(60)) } }
        precondition(CommandLine.arguments.contains("--screens-ui-test"))
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        checkPlan()
        checkCover()
        try checkFill()
        try checkRouter()
        print("Verified the Audience screens plan, the X over the operator's screen, pictures that fill screens of other shapes, and off, on and Escape.")
    }

    @MainActor static func checkPlan() {
        typealias Display = AudienceSwitch.Display
        let laptop = (key: "laptop", id: "1"), projector = (key: "projector", id: "2"), side = (key: "side", id: "3")
        func plan(_ displays: [Display], selected: String? = "main", _ screens: [(key: String, id: String)], taken: Set<String> = []) -> [String: String] {
            Dictionary(uniqueKeysWithValues: AudienceSwitch.plan(displays: displays, selected: selected, screens: screens, operatorScreen: "1", taken: taken))
        }
        let main = Display(id: "main"), lobby = Display(id: "lobby")
        precondition(plan([main, lobby], [laptop]) == ["main": "1"], "One screen shows the selected display.")
        precondition(plan([main, lobby], selected: "lobby", [laptop]) == ["lobby": "1"])
        precondition(plan([main, lobby], [laptop, projector, side]) == ["main": "2"], "Another screen comes before the operator's, and only one opens by itself.")
        precondition(plan([main], [laptop, projector], taken: ["2"]) == ["main": "1"], "The stage screen is left alone.")
        precondition(plan([main], [laptop], taken: ["1"]).isEmpty)
        precondition(plan([Display(id: "main", chosen: "laptop")], [laptop, projector]) == ["main": "1"], "A chosen screen is used, even the operator's.")
        precondition(plan([Display(id: "main", last: "laptop")], [laptop, projector]) == ["main": "2"], "Practice on the laptop never covers it at church.")
        precondition(plan([Display(id: "main", chosen: "projector")], [laptop]) == ["main": "1"], "With its projector away, it uses the only screen.")
        precondition(plan([Display(id: "main", last: "side"), Display(id: "lobby", last: "projector")], [laptop, projector, side]) == ["main": "3", "lobby": "2"], "Each returns to its last screen.")
        precondition(plan([Display(id: "lobby", last: "side"), Display(id: "main", chosen: "side")], [laptop, projector, side]) == ["main": "3"], "A choice in Settings wins over the last screen.")
    }

    /// Moves and clicks a pointer over the cover in a window no one sees.
    @MainActor static func checkCover() {
        var left = 0
        let window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 800, height: 450), styleMask: .borderless, backing: .buffered, defer: false)
        let cover = OperatorScreenCover(frame: NSRect(x: 0, y: 0, width: 800, height: 450)) { left += 1 }
        window.contentView?.addSubview(cover)
        cover.layoutSubtreeIfNeeded()
        func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let x = cover.subviews[0].frame
        cover.mouseDown(with: event(.leftMouseDown, 100, 100))
        precondition(left == 0 && cover.showsExit, "A click elsewhere only shows the X.")
        cover.mouseMoved(with: event(.mouseMoved, 300, 200))
        cover.mouseMoved(with: event(.mouseMoved, 320, 220))
        precondition(cover.showsExit && cover.hitTest(NSPoint(x: 100, y: 100)) === cover, "Clicks never reach the window underneath.")
        cover.mouseDown(with: event(.leftMouseDown, x.midX, x.midY))
        precondition(left == 1, "The X leaves.")
        precondition(cover.accessibilityPerformPress() && left == 2)
        window.close()
    }

    /// A MacBook's screen is taller than 16:9. Media and background colors reach its top and bottom edges, at rest and
    /// halfway through a transition, while a preview or stream keeps its 16:9 picture.
    @MainActor static func checkFill() throws {
        let photo = NSImage(size: NSSize(width: 320, height: 180), flipped: false) { NSColor.systemRed.setFill(); $0.fill(); return true }
        let png = NSBitmapImageRep(data: photo.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        let asset = MediaAsset(id: "fill-check", name: "Red", mimeType: "image/png", data: png)
        func drawn(_ output: StudioOutput, _ size: CGSize, aspect: CGFloat?, moment: CaptureMoment? = nil) -> NSBitmapImageRep {
            let view = OutputSurface(output: output, animate: false, captureMoment: moment, screenAspect: aspect)
                .frame(width: size.width, height: size.height).background(.black)
                .environment(\.showsThisMac, true).environment(\.capturesDeskMedia, true)
            let renderer = ImageRenderer(content: view)
            renderer.proposedSize = ProposedViewSize(size)
            return NSBitmapImageRep(cgImage: renderer.cgImage!)
        }
        func red(_ picture: NSBitmapImageRep, _ x: CGFloat, _ y: CGFloat) -> CGFloat {
            picture.colorAt(x: Int(CGFloat(picture.pixelsWide - 1) * x), y: Int(CGFloat(picture.pixelsHigh - 1) * y))!.usingColorSpace(.sRGB)!.redComponent
        }
        let store = ScreensSession.store
        let slide = store.service.items.flatMap(\.slides).first { !$0.text.isEmpty }!
        var output = store.selectedOutput!
        var cue = LiveCue(itemID: "check", itemTitle: "Check", slide: slide, backgroundOnly: false)
        cue.slide.backgroundColor = "#FF0000"
        cue.slide.backgroundOpacity = 1
        output.channels = OutputChannels(announcement: cue)
        let laptop = CGSize(width: 756, height: 491), wide = CGSize(width: 800, height: 450)
        for (size, aspect) in [(laptop, laptop.width / laptop.height), (CGSize(width: 640, height: 480), 4.0 / 3), (CGSize(width: 1050, height: 450), 21.0 / 9)] {
            let picture = drawn(output, size, aspect: aspect)
            for (x, y) in [(0.01, 0.01), (0.99, 0.01), (0.01, 0.99), (0.99, 0.99)] { precondition(red(picture, x, y) > 0.9, "A background color fills \(size).") }
        }
        precondition(red(drawn(output, laptop, aspect: nil), 0.5, 0.01) < 0.1, "A preview keeps its 16:9 picture.")
        precondition(red(drawn(output, wide, aspect: 16.0 / 9), 0.01, 0.01) > 0.9)

        var media = cue
        media.slide.backgroundColor = nil
        media.backgroundMedia = asset
        output.channels = OutputChannels(media: media)
        precondition(red(drawn(output, laptop, aspect: laptop.width / laptop.height), 0.5, 0.01) > 0.6, "A photo fills the screen.")
        var moment = CaptureMoment()
        var empty = output
        empty.channels = OutputChannels()
        moment.update(empty, size: laptop, screenAspect: laptop.width / laptop.height, at: 100)
        moment.update(output, size: laptop, screenAspect: laptop.width / laptop.height, at: 101)
        let settings = moment.media.settings
        if settings.seconds > 0 { moment.time = 101 + settings.seconds * 0.9 }
        let halfway = drawn(output, laptop, aspect: laptop.width / laptop.height, moment: moment)
        precondition(red(halfway, 0.5, 0.01) > 0.1 && red(halfway, 0.5, 0.99) > 0.1, "A transition fills the screen too.")
    }

    @MainActor static func checkRouter() throws {
        guard NSScreen.screens.count == 1 else { print("Skipped the one-screen check: this Mac has more screens."); return }
        let store = ScreensSession.store
        let router = OutputRouter.shared
        func set(_ on: Bool) throws -> JSONRecord { try store.perform("set_audience_screens", ["on": on]) }
        func status() throws -> JSONRecord { try store.perform("list_output_destinations", [:]) }
        func unseen() { for window in NSApp.windows where window is AudienceWindow { window.alphaValue = 0 } }
        precondition(try! status()["audience_on"] as? Bool == false)
        let on = try set(true); unseen()
        let id = store.selectedOutput!.id
        precondition(on["on"] as? Bool == true && on["output_ids"] as? [String] == [id] && router.operatorCoverID == id)
        precondition(try! status()["audience_on"] as? Bool == true && status()["operator_covered_by"] as? String == id)
        let window = NSApp.windows.first { $0 is AudienceWindow && $0.isVisible }!
        precondition(!window.ignoresMouseEvents && window.contentView!.subviews.contains { $0 is OperatorScreenCover })
        try store.perform("close_main_display_output", [:])
        precondition(try! status()["audience_on"] as? Bool == false && router.routes.isEmpty && !window.isVisible, "Escape brings the operator back.")
        _ = try set(true); unseen()
        let off = try set(false)
        precondition(off["on"] as? Bool == false && off["output_ids"] as? [String] == [id] && router.routes.isEmpty && AudienceSwitch.shared.heldOff)
    }
}
