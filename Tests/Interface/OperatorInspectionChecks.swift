import AppKit
import SwiftUI
@testable import Screens

/// A separate Mac process tests Screens' own windows and an in-memory service.
@main
struct OperatorInspectionChecks {
    @MainActor final class MenuTarget: NSObject {
        var ran = false
        @objc func inspectExample(_ sender: Any?) { ran = true }
    }

    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let store = ScreensSession.configured(StudioStore(storageURL: nil))
        let window = NSWindow(contentRect: CGRect(x: 40, y: 50, width: 1024, height: 650),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let hidden = UUID().uuidString
        let editable = UUID().uuidString
        let menuTarget = MenuTarget()
        let menuBar = NSMenu()
        let presentation = NSMenu(title: "Presentation")
        let header = NSMenuItem(title: "Presentation", action: nil, keyEquivalent: "")
        header.submenu = presentation
        menuBar.addItem(header)
        presentation.addItem(withTitle: "Review example", action: #selector(MenuTarget.inspectExample(_:)), keyEquivalent: "").target = menuTarget
        app.mainMenu = menuBar
        var done = false
        let view = VStack {
            Text("Display ready")
            SecureField("Test credential", text: .constant(hidden))
            TextField("Test input", text: .constant(editable))
            Button("Done") { done = true }
            Button("Cancel") { fatalError("A disabled navigation action ran.") }.disabled(true)
            ScrollView { VStack { ForEach(0..<100) { n in Text("Example \(n)") } } }
        }
        .background { OperatorWindowAnchor().accessibilityHidden(true) }
        .environment(\.accessibilityEnabled, true)
        window.contentView = NSHostingView(rootView: view)
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.35)) }
        func require(_ condition: Bool, _ issue: String) throws { if !condition { throw StudioError(issue) } }
        settle()
        let state = try store.perform("get_operator_interface")
        let encoded = String(decoding: try JSONSerialization.data(withJSONObject: state), as: UTF8.self)
        try require(!encoded.contains(hidden) && !encoded.contains(editable), "The control snapshot included editable text.")
        try require(state["width"] as? CGFloat == 1024 && state["height"] as? CGFloat == 650, "Window size was inaccurate.")
        let controls = state["controls"] as! [JSONRecord]
        try require(controls.contains(where: { $0["value"] as? String == "Display ready" }), "Missing native SwiftUI status text.")
        try require(controls.contains(where: { $0["label"] as? String == "Cancel" && $0["enabled"] as? Bool == false && $0["action_id"] == nil }), "Disabled controls must remain disabled.")
        let finish = controls.first { $0["label"] as? String == "Done" }
        guard let actionID = finish?["action_id"] as? String else { throw StudioError("Missing enabled navigation button.") }
        _ = try store.perform("activate_operator_control", ["action_id": actionID, "action": "activate"])
        settle()
        try require(done, "The semantic navigation action did not run.")
        guard let menu = controls.first(where: { $0["label"] as? String == "Presentation › Review example" }),
              let menuID = menu["action_id"] as? String else { throw StudioError("Missing app menu item.") }
        _ = try store.perform("activate_operator_control", ["action_id": menuID, "action": "select_menu_item"])
        try require(menuTarget.ran, "The native menu item did not run.")
        let page = try store.perform("get_operator_interface", ["limit": 1])
        try require(page["next_offset"] as? Int == 1, "Missing pagination.")
        guard let scroll = (state["scroll_areas"] as? [JSONRecord])?.first, let area = scroll["id"] as? String else { throw StudioError("Missing scroll area.") }
        let moved = try store.perform("scroll_operator_area", ["id": area, "y": 0.7])
        try require(abs((moved["y"] as? CGFloat ?? 0) - 0.7) < 0.005, "The scroll view did not move to its requested position.")
        window.contentView = NSHostingView(rootView: OperatorRoot(store: store))
        settle()
        let desk = try store.perform("get_operator_interface", ["limit": 500])
        let items = desk["controls"] as? [JSONRecord] ?? []
        let labels = items.compactMap { ($0["label"] ?? $0["value"]) as? String }
        try require(labels.contains(where: { $0.contains("Amazing Grace") || $0.contains("Sunday Worship") }), "The actual Screens operator window did not expose its service or presentation title.")
        do {
            _ = try store.perform("activate_operator_control", ["action_id": actionID, "action": "activate"])
            throw StudioError("A control from the previous workspace was still actionable.")
        } catch let error as StudioError {
            try require(error.localizedDescription.contains("unavailable"), "The old control identifier was accepted.")
        }
        print("Passed native window readouts, editable fields, enabled navigation, pagination, normalized scrolling and \(items.count) real operator controls.")
    }
}
