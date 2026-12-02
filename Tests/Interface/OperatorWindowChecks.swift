import AppKit
@testable import Screens

/// Exercises native Window > Zoom and Show/Hide Toolbar in a separate accessory process.
@main
struct OperatorWindowChecks {
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let store = StudioStore(storageURL: nil)
        OperatorWindowCommands.register(in: store)
        let window = NSWindow(contentRect: CGRect(x: 60, y: 70, width: 620, height: 420),
                              styleMask: [.titled, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.toolbar = NSToolbar(identifier: "Screens.WindowParityTest")
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        OperatorInterface.record(.wide, for: window)
        let initial = try store.perform("get_operator_window")
        precondition(initial["can_zoom"] as? Bool == true && initial["zoomed"] as? Bool == false)
        for visible in [false, false, true] {
            let changed = try await store.performAsync("set_operator_window", ["toolbar_visible": visible])
            precondition(changed["toolbar_visible"] as? Bool == visible && window.toolbar?.isVisible == visible)
        }
        let original = window.frame
        for zoomed in [true, true, false] {
            let changed = try await store.performAsync("set_operator_window", ["zoomed": zoomed])
            precondition(changed["zoomed"] as? Bool == zoomed && window.isZoomed == zoomed)
        }
        precondition(window.frame == original)
        window.zoom(nil)
        let manual = try store.perform("get_operator_window")
        precondition(manual["zoomed"] as? Bool == true)
        window.toolbar = nil
        do {
            try await store.performAsync("set_operator_window", ["toolbar_visible": true])
            preconditionFailure("A window without a toolbar cannot change its toolbar visibility.")
        } catch is StudioError {}
        print("Verified native Zoom, restore, Show/Hide Toolbar, repeat requests and operator state readback.")
    }
}
