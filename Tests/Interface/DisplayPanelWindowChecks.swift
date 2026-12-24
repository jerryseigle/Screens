import AppKit
import SwiftUI
@testable import Screens

/// Checks that the Display panel can be dragged into a window of its own and back, and that its commands do the same.
/// Run with Scripts/check-display-panel-window.sh, which can also save pictures.
@main
@MainActor
struct DisplayPanelWindowChecks {
    static let panel = DisplayPanelWindow.shared
    static var mouse = (place: CGPoint.zero, down: false)
    static var failures = 0

    static func check(_ passed: Bool, _ what: String) {
        print(passed ? "ok" : "FAILED", what)
        if !passed { failures += 1 }
    }
    static func wait(_ seconds: Double = 0.4) async throws { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    static func main() async throws {
        // Previews draw from the app's own session. Without this flag that is the church's real library and its services.
        guard CommandLine.arguments.contains("--screens-ui-test") else { throw StudioError("Run this check with its script, which keeps it away from the real library.") }
        _ = NSApplication.shared
        panel.pointer = { mouse }
        let store = ScreensSession.store
        guard let area = NSScreen.main?.visibleFrame else { throw StudioError("This check needs a screen.") }
        // Clear windows on the real screen, since the panel refuses to open where nobody could reach it.
        let main = NSWindow(contentRect: CGRect(x: area.minX + 20, y: area.minY + 20, width: min(1300, area.width - 40), height: min(760, area.height - 40)),
                            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        main.alphaValue = 0
        main.contentView = NSHostingView(rootView: WorkspaceView(store: store))
        main.orderFront(nil)
        try await wait(1.5)
        func handle() -> DisplayPanelHandle.Handle? {
            func find(_ view: NSView) -> DisplayPanelHandle.Handle? {
                if let found = view as? DisplayPanelHandle.Handle { return found }
                for child in view.subviews { if let found = find(child) { return found } }
                return nil
            }
            return main.contentView.flatMap(find)
        }
        func panels() throws -> [String] { try store.perform("get_workspace_view")["visible_panels"] as? [String] ?? [] }
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: main.convertPoint(fromScreen: mouse.place), modifierFlags: [], timestamp: 0, windowNumber: main.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func dragOut(to place: CGPoint) async throws {
            guard let grip = handle() else { return check(false, "the panel's heading can be dragged") }
            let frame = main.convertToScreen(grip.convert(grip.bounds, to: nil))
            mouse = (CGPoint(x: frame.midX, y: frame.midY), true)
            grip.mouseDown(with: event(.leftMouseDown))
            mouse.place.x -= 4
            grip.mouseDragged(with: event(.leftMouseDragged))
            check(!panel.detached, "a click that moves a little leaves the panel in place")
            mouse.place.x -= 20
            grip.mouseDragged(with: event(.leftMouseDragged))
            panel.window?.alphaValue = 0
            try await wait()
            check(panel.detached && panel.overPlace, "dragging the heading detaches the panel and marks its place")
            picture(main, "place")
            mouse.place = place
            try await wait()
            check(!panel.overPlace, "the mark goes away from its place")
        }

        check(try panels().contains("displays") && handle() != nil, "the panel starts in the main window")
        let size = panel.placeSize
        try await dragOut(to: CGPoint(x: main.frame.midX, y: main.frame.maxY - 120))
        if let window = panel.window {
            check(abs(window.frame.width - size.width) < 1 && window.frame.contains(CGPoint(x: mouse.place.x, y: mouse.place.y)), "the window keeps the panel's size and stays under the pointer")
            check(!window.canBecomeKey, "the window leaves the keyboard with the slides")
        }
        mouse.down = false
        try await wait()
        check(try panel.detached && !panels().contains("displays") && handle() == nil, "letting go away from its place leaves it detached, and gone from the main window")
        if let window = panel.window { picture(window, "detached") }
        picture(main, "main")

        // Dragging the window by its title bar moves it without Screens' help, then the pointer comes up over its place.
        mouse = (CGPoint(x: main.frame.maxX - 60, y: main.frame.midY), true)
        panel.window?.setFrameOrigin(CGPoint(x: main.frame.maxX - 250, y: main.frame.minY + 30))
        try await wait()
        check(panel.overPlace, "dragging the window over its place marks it")
        mouse.down = false
        try await wait()
        check(try !panel.detached && panel.window == nil && panels().contains("displays"), "letting go there attaches it")

        try await dragOut(to: CGPoint(x: main.frame.minX + 300, y: main.frame.midY))
        mouse.place = CGPoint(x: main.frame.maxX - 40, y: main.frame.midY)
        mouse.down = false
        try await wait()
        check(!panel.detached, "one drag can go out and back")

        func detach(_ args: JSONRecord = [:]) throws -> JSONRecord { let state = try store.perform("detach_display_panel", args); panel.window?.alphaValue = 0; return state }
        let placed = try detach(["x": area.minX + 100, "y": area.minY + 60, "width": 300, "height": 500])
        check(placed["detached"] as? Bool == true && (placed["x"] as? CGFloat) == area.minX + 100 && (placed["height"] as? CGFloat) == 500, "the command detaches it where asked")
        check((try? detach(["x": 90_000])) == nil, "a position off every monitor is refused")
        if let id = OutputRouter.screenID(NSScreen.main!) { check((try detach(["screen_id": id]))["screen_id"] as? String == id, "the command puts it on a monitor by its ID") }
        _ = try store.perform("set_app_window", ["window": "display_panel", "x": area.minX + 80])
        check((try store.perform("get_display_panel"))["x"] as? CGFloat == area.minX + 80, "set_app_window moves it")
        _ = try store.perform("open_workspace_view", ["view": "show"])
        check((try store.perform("get_display_panel"))["visible"] as? Bool == false, "Show mode hides it")
        _ = try store.perform("open_workspace_view", ["view": "edit"])
        panel.window?.alphaValue = 0
        check((try store.perform("get_display_panel"))["visible"] as? Bool == true, "it comes back, and stays while editing slides")
        try await wait()
        if let window = panel.window { _ = panel.windowShouldClose(window) }
        check(try !panel.detached && panels().contains("displays"), "closing it attaches it, beside the editor too")
        check((try store.perform("attach_display_panel"))["detached"] as? Bool == false, "attaching an attached panel changes nothing")

        _ = try detach()
        check((try store.perform("get_display_panel"))["x"] as? CGFloat == area.minX + 80, "it opens where it last was")
        _ = try store.perform("attach_display_panel")
        ScreensPreferences.current.set(true, forKey: "studio.workspace.display_panel_detached")
        panel.restore()
        panel.window?.alphaValue = 0
        check(panel.detached, "a detached panel comes back when Screens opens")
        _ = try store.perform("attach_display_panel")
        guard failures == 0 else { exit(1) }
        print("Verified dragging the Display panel out and back, closing it, and its commands.")
    }

    static func picture(_ window: NSWindow, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["PICTURES"], let view = window.contentView,
              let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("panel-\(name).png"))
    }
}
