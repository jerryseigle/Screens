import AppKit
import SwiftUI
@testable import Screens

/// Clicks the Display panel's cards while they show a picture much taller than the display, such as a flyer. The part
/// trimmed off the preview must never take a click meant for a button near it, on its own card or the one above.
/// Run with Scripts/check-display-clicks.sh after building the Mac app.
@main
@MainActor
struct DisplayCardClickChecks {
    static let size = CGSize(width: 300, height: 620)
    static var asked: [String] = []
    static var perform: (String, JSONRecord) -> Void = { _, _ in }
    static var window: NSWindow!

    static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let store = ScreensSession.store
        let media = try store.perform("import_media", ["name": "Flyer", "mime_type": "image/png", "data": flyer().base64EncodedString()])["media_id"] as! String
        let slide = store.service.items[0].slides[0].id
        try store.perform("set_slide_media", ["slide_id": slide, "media_id": media])
        let first = store.outputs[0].id, second = store.outputs[1].id
        try store.perform("set_display_role", ["output_id": second, "role": "stage"])
        for id in [first, second] { try store.perform("show_slide", ["slide_id": slide, "output_id": id, "background_only": true]) }

        let panel = DisplayPanel(store: store, run: { name, args in asked.append("\(name) \(args["output_id"] as? String ?? "")"); perform(name, args) }, show: { _ in }) { _, _ in }
        let host = NSHostingView(rootView: panel.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        if let name = ProcessInfo.processInfo.environment["PICTURE"] {
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: name))
        }
        // The name, Send and Clear on each card, where the panel draws them at this size.
        var missed: [String] = []
        for (id, name, buttons) in [(first, 61.0, 248.0), (second, 295.0, 482.0)] {
            for (x, y, command) in [(60.0, name, "select_output"), (206, buttons, "show_slide"), (233, buttons, "clear_output")] {
                asked = []
                try await click(x, y)
                if asked != ["\(command) \(id)"] { missed.append("\(command) on \(id) did \(asked)") }
            }
        }
        // The picture selects its display too.
        for (id, y) in [(first, 150.0), (second, 380.0)] {
            asked = []
            try await click(80, y)
            if asked != ["select_output \(id)"] { missed.append("the picture of \(id) did \(asked)") }
        }
        guard missed.isEmpty else { fatalError("Clicks were lost: " + missed.joined(separator: "; ")) }

        // Choosing a display and Clear All, over and over, with the picture up on both.
        perform = { name, args in _ = try? store.perform(name, args) }
        for id in [second, first, second] {
            for output in [first, second] { try store.perform("show_slide", ["slide_id": slide, "output_id": output, "background_only": true]) }
            try store.perform("select_output", ["output_id": id == first ? second : first])
            try await Task.sleep(nanoseconds: 300_000_000)
            try await click(60, id == first ? 61 : 295)
            precondition(store.selectedOutput?.id == id, "A click on \(id) selects it.")
            try store.perform("clear_output", ["output_id": store.selectedOutput!.id])
            precondition(store.outputs.filter(\.hasContent).map(\.id) == [id == first ? second : first], "Clear All clears only the display chosen.")
            try await Task.sleep(nanoseconds: 300_000_000)
            // The other display still has the picture, and can be chosen and cleared from its card.
            try await click(60, id == first ? 295 : 61)
            precondition(store.selectedOutput?.id != id, "The other display can be chosen after Clear All.")
            try await click(233, id == first ? 482 : 248)
            precondition(!store.outputs.contains(where: \.hasContent), "The red button clears the display on its card.")
        }
        print("Verified that a tall picture on a display never takes a click from the buttons around it.")
    }

    static func click(_ x: CGFloat, _ y: CGFloat) async throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: size.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
            window.sendEvent(event)
            try await Task.sleep(nanoseconds: 15_000_000)
        }
    }

    /// A picture three times as tall as it is wide.
    static func flyer() -> Data {
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: 900, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        NSColor.orange.setFill()
        NSRect(x: 0, y: 0, width: 300, height: 900).fill()
        NSGraphicsContext.current = nil
        return image.representation(using: .png, properties: [:])!
    }
}
