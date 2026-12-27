import AppKit
import SwiftUI
@testable import Screens

/// Checks that Ask AI sits left or right of the Display panel at the same height, swaps sides by dragging, and moves
/// into a window of its own and back. Run with Scripts/check-display-panel-window.sh.
@main
@MainActor
struct AskAIPlaceChecks {
    static let place = AskAIPlace.shared
    static var mouse = (place: CGPoint.zero, down: false)
    static var failures = 0

    static func check(_ passed: Bool, _ what: String) { print(passed ? "ok" : "FAILED", what); if !passed { failures += 1 } }
    static func wait() async throws { try await Task.sleep(nanoseconds: 400_000_000) }

    static func main() async throws {
        guard CommandLine.arguments.contains("--screens-ui-test") else { throw StudioError("Run this check with its script, which keeps it away from the real library.") }
        _ = NSApplication.shared
        place.pointer = { mouse }
        let store = ScreensSession.store
        guard let area = NSScreen.main?.visibleFrame else { throw StudioError("This check needs a screen.") }
        let main = NSWindow(contentRect: CGRect(x: area.minX + 20, y: area.minY + 20, width: min(1300, area.width - 40), height: min(760, area.height - 40)),
                            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        main.alphaValue = 0
        main.contentView = NSHostingView(rootView: WorkspaceView(store: store))
        main.orderFront(nil)
        try await wait()
        func find<V: NSView>(_ type: V.Type) -> V? {
            func look(_ view: NSView) -> V? { view as? V ?? view.subviews.lazy.compactMap(look).first }
            return main.contentView.flatMap(look)
        }
        func frame(_ view: NSView?) -> CGRect { view.map { main.convertToScreen($0.convert($0.bounds, to: nil)) } ?? .zero }
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: main.convertPoint(fromScreen: mouse.place), modifierFlags: [], timestamp: 0, windowNumber: main.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func dragOut(to point: CGPoint) async throws {
            guard let grip = find(AskAIHandle.Handle.self) else { return check(false, "the heading can be dragged") }
            let at = frame(grip)
            mouse = (CGPoint(x: at.midX, y: at.midY), true)
            grip.mouseDown(with: event(.leftMouseDown))
            mouse.place.x -= 20
            grip.mouseDragged(with: event(.leftMouseDragged))
            place.window?.alphaValue = 0
            mouse.place = point
            try await wait()
        }

        try store.perform("set_ask_ai_place", ["place": "left"])
        try await wait()
        let left = frame(find(AskAIHandle.Handle.self)), display = frame(find(DisplayPanelHandle.Handle.self))
        check(AskAI.shared.visible && left.maxX < display.minX, "it opens on the left of Display")
        check(abs(left.midY - display.midY) < 6 && abs(place.placeSize.height - DisplayPanelWindow.shared.placeSize.height) < 1, "it is as tall as Display (\(Int(place.placeSize.height)) and \(Int(DisplayPanelWindow.shared.placeSize.height)))")
        picture(main, "left")

        try await dragOut(to: CGPoint(x: main.frame.maxX - 30, y: main.frame.midY))
        check(place.detached && place.over == .right, "dragging it over the right side marks that side")
        picture(main, "swapping")
        mouse.down = false
        try await wait()
        check(!place.detached && place.side == .right && place.window == nil && frame(find(AskAIHandle.Handle.self)).minX > frame(find(DisplayPanelHandle.Handle.self)).maxX, "letting go there swaps it with Display")
        picture(main, "right")

        try await dragOut(to: CGPoint(x: main.frame.minX + 300, y: main.frame.midY))
        mouse.down = false
        try await wait()
        check(place.detached && place.window?.isVisible == true && find(AskAIHandle.Handle.self) == nil, "letting go elsewhere leaves it in its own window")
        check(place.window?.canBecomeKey == true && place.window?.canBecomeMain == false, "its window can be typed in")
        if let window = place.window { picture(window, "window"); _ = place.windowShouldClose(window) }
        check(!AskAI.shared.visible && place.window == nil && place.detached, "its close button closes Ask AI")
        try store.perform("show_ask_ai", ["visible": true])
        place.window?.alphaValue = 0
        check(place.window != nil, "and it opens in its window again")
        check((try? store.perform("set_ask_ai_place", ["place": "window", "x": 90_000])) == nil, "a position off every monitor is refused")
        let moved = try store.perform("set_ask_ai_place", ["place": "window", "x": area.minX + 90, "width": 400])
        check(moved["x"] as? CGFloat == area.minX + 90 && moved["width"] as? CGFloat == 400, "the command places the window")
        _ = try store.perform("open_workspace_view", ["view": "show"])
        try await wait()
        check(place.window?.isVisible != true, "Show mode hides it")
        _ = try store.perform("open_workspace_view", ["view": "run"])
        try await wait()
        place.window?.alphaValue = 0
        check(place.window?.isVisible == true, "and it comes back")
        try store.perform("set_ask_ai_place", ["place": "left"])
        check(!place.detached && place.window == nil && place.side == .left, "the command puts it back")
        try store.perform("show_ask_ai", ["visible": false])
        guard failures == 0 else { exit(1) }
        print("Verified Ask AI beside Display, swapped, and in its own window.")
        exit(0)
    }

    static func picture(_ window: NSWindow, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["PICTURES"], let view = window.contentView, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("ask-\(name).png"))
    }
}
