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
        let edit = NSMenu(title: "Edit")
        let editHeader = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        editHeader.submenu = edit
        menuBar.addItem(editHeader)
        edit.autoenablesItems = false
        let canvasOptions = ["Show Grid", "Snap to Grid", "Show Alignment Guides", "Line Up Centers", "Line Up Edges"]
        for title in canvasOptions {
            let item = edit.addItem(withTitle: title, action: #selector(MenuTarget.inspectExample(_:)), keyEquivalent: "")
            item.target = menuTarget
            item.state = title == "Show Grid" ? .on : .off
            item.isEnabled = !["Line Up Centers", "Line Up Edges"].contains(title)
        }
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
        .background { OperatorWindowAnchor(layout: .wide).accessibilityHidden(true) }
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
        for title in canvasOptions {
            let option = controls.first { $0["label"] as? String == "Edit › " + title }
            let enabled = !["Line Up Centers", "Line Up Edges"].contains(title)
            try require(option?["enabled"] as? Bool == enabled && option?["selected"] as? Bool == (title == "Show Grid"),
                        "Missing or incorrect Edit menu state for " + title)
            try require((option?["action_id"] != nil) == enabled, "Incorrect Edit menu action availability for " + title)
        }
        guard let guide = controls.first(where: { $0["label"] as? String == "Edit › Show Alignment Guides" }),
              let guideID = guide["action_id"] as? String else { throw StudioError("Missing alignment guide action.") }
        _ = try store.perform("activate_operator_control", ["action_id": guideID, "action": "select_menu_item"])
        try require(menuTarget.ran, "The alignment guide menu action did not run.")
        menuTarget.ran = false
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
        window.title = "Screens"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.contentView = NSHostingView(rootView: OperatorRoot(store: store))
        settle()
        let desk = try store.perform("get_operator_interface", ["limit": 500])
        let items = desk["controls"] as? [JSONRecord] ?? []
        let labels = items.compactMap { ($0["label"] ?? $0["value"]) as? String }
        try require(labels.contains(where: { $0.contains("Amazing Grace") || $0.contains("Sunday Worship") }), "The actual Screens operator window did not expose its service or presentation title.")
        try require(["Run", "Edit", "Bible", "Media", "Broadcast", "Ask AI"].allSatisfy(labels.contains),
                    "The native title-bar controls are missing from the operator interface.")
        try require(items.contains { $0["label"] as? String == "More" && $0["action"] as? String == "open_menu" },
                    "An assistant could not open the title bar’s More menu.")
        let initialTitleSize = OperatorAppearance.shared.number(.toolbarBrandSize)
        let initialClockSize = OperatorAppearance.shared.number(.toolbarClockSize)
        for width: CGFloat in [850, 1496] {
            window.setContentSize(CGSize(width: width, height: 650))
            settle()
            let expectsClock = width == 1496
            try checkToolbarAlignment(in: window, expectsClock: expectsClock, titleSize: initialTitleSize, clockSize: initialClockSize)
            let interface = try store.perform("get_operator_interface", ["limit": 500])
            let visible = interface["controls"] as? [JSONRecord] ?? []
            let hasClock = visible.contains { $0["identifier"] as? String == "workspace-clock" }
            try require(hasClock == expectsClock, "The inspected clock does not match the visible toolbar.")
            if expectsClock {
                let recentTimes = (0...2).map { OperatorClock.text(at: Date.now.addingTimeInterval(-Double($0))) }
                try require(visible.contains { recentTimes.contains($0["value"] as? String ?? "") }, "The current local time was missing from the operator interface.")
            }
        }
        let sizes = ["toolbar_brand_size": 27.0, "toolbar_clock_size": 22.0]
        defer {
            _ = try? store.perform("set_operator_appearance", ["dimensions": ["toolbar_brand_size": initialTitleSize, "toolbar_clock_size": initialClockSize]])
        }
        _ = try store.perform("set_operator_appearance", ["dimensions": sizes])
        settle()
        try checkToolbarAlignment(in: window, expectsClock: true, titleSize: 27, clockSize: 22)
        try checkPlaybackMenu(in: store)
        do {
            _ = try store.perform("activate_operator_control", ["action_id": actionID, "action": "activate"])
            throw StudioError("A control from the previous workspace was still actionable.")
        } catch let error as StudioError {
            try require(error.localizedDescription.contains("unavailable"), "The old control identifier was accepted.")
        }
        _ = try store.perform("open_workspace_view", ["view": "edit"])
        settle()
        let editorState = try store.perform("get_workspace_view")
        try require(editorState["top_bar"] as? String == "editor" && editorState["top_bar_visible"] as? Bool == true,
                    "The command did not report the visible editor toolbar.")
        func displayToggleLabel() throws -> String? {
            let controls = try store.perform("get_operator_interface", ["limit": 500])["controls"] as? [JSONRecord] ?? []
            return controls.first { $0["identifier"] as? String == "editor-display-panel" }?["label"] as? String
        }
        let wasVisible = editorState["editor_display_panel_visible"] as! Bool
        let initialLabel = try displayToggleLabel()
        try require(initialLabel == (wasVisible ? "Hide" : "Show") + " the Display panel while editing", "The editor's Displays button disagrees with its initial command state.")
        _ = try store.perform("set_editor_display_panel", ["visible": !wasVisible])
        settle()
        let toggled = try store.perform("get_workspace_view")
        let toggledLabel = try displayToggleLabel()
        try require(toggled["editor_display_panel_visible"] as? Bool == !wasVisible &&
                    toggledLabel == (wasVisible ? "Show" : "Hide") + " the Display panel while editing",
                    "The native editor button did not reflect the new panel setting.")
        _ = try store.perform("set_editor_display_panel", ["visible": wasVisible])
        print("Passed native window readouts, editable fields, enabled navigation, pagination, normalized scrolling and \(items.count) real operator controls.")
    }

    @MainActor private static func checkPlaybackMenu(in store: StudioStore) throws {
        let state = try store.perform("get_operator_interface", ["limit": 500])
        let controls = state["controls"] as? [JSONRecord] ?? []
        guard let button = controls.first(where: { $0["identifier"] as? String == "assign-playback" }),
              button["label"] as? String == "Assign playback button",
              button["action"] as? String == "open_menu", let id = button["action_id"] as? String else {
            throw StudioError("The Next assignment menu is missing its native label or open action.")
        }
        var choices: [String] = []
        let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                guard let menu = note.object as? NSMenu else { return }
                choices = menu.items.map(\.title)
                let close = Timer(timeInterval: 0.1, repeats: false) { _ in menu.cancelTracking() }
                RunLoop.main.add(close, forMode: .common)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        _ = try store.perform("activate_operator_control", ["action_id": id, "action": "open_menu"])
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        guard ["Previous slide", "First slide of next service item"].allSatisfy(choices.contains) else {
            throw StudioError("Opening the Next assignment menu did not show its playback choices.")
        }
    }

    @MainActor private static func checkToolbarAlignment(in window: NSWindow, expectsClock: Bool, titleSize: CGFloat, clockSize: CGFloat) throws {
        guard let toolbar = (window.accessibilityChildren() ?? []).first(where: { ($0 as AnyObject).accessibilityRole?() == .toolbar }) else {
            throw StudioError("The operator window is missing its toolbar.")
        }
        var frames: [String: CGRect] = [:]
        func read(_ raw: Any) {
            let node = raw as AnyObject
            if let label = node.accessibilityLabel?() ?? node.accessibilityTitle?(),
               let frame = node.accessibilityFrame?(), !frame.isEmpty {
                frames[label] = frame
            }
            for child in node.accessibilityChildren?() ?? [] { read(child) }
        }
        read(toolbar)
        var accessories: [String: NSView] = [:]
        func collect(_ view: NSView) {
            let identifier = view.accessibilityIdentifier()
            if !identifier.isEmpty { accessories[identifier] = view }
            if let id = view.identifier { accessories[id.rawValue] = view }
            for child in view.subviews { collect(child) }
        }
        for controller in window.titlebarAccessoryViewControllers { collect(controller.view) }

        let contentTop = window.convertToScreen(window.contentLayoutRect).maxY
        let barMidY = (window.frame.maxY + contentTop) / 2
        func screenFrame(_ view: NSView) -> CGRect { window.convertToScreen(view.convert(view.bounds, to: nil)) }
        func textFrame(_ id: String, size: CGFloat) throws -> CGRect {
            func field(inside view: NSView) -> NSTextField? {
                if let field = view as? NSTextField { return field }
                return view.subviews.lazy.compactMap { field(inside: $0) }.first
            }
            guard let container = accessories[id], let label = field(inside: container),
                  let font = label.font, font.pointSize == size else {
                throw StudioError("Missing \(id) text at its selected size of \(size) points.")
            }
            let frame = screenFrame(label)
            guard abs(frame.midY - barMidY) < 3 else {
                throw StudioError("\(id) text is \(frame.midY - barMidY) points off the full title bar's center.")
            }
            return frame
        }
        let brandFrame = try textFrame("workspace-title", size: titleSize)
        guard (0..<175).contains(brandFrame.minX - window.frame.minX) else {
            throw StudioError("The Screens title must stay next to the window controls.")
        }
        var previous = brandFrame
        for name in ["Run", "Edit", "Bible", "Media"] {
            guard let frame = frames[name], frame.minX >= previous.maxX - 1, frame.minX - previous.maxX < 100 else {
                throw StudioError("At \(Int(window.frame.width)) points, \(name) must sit beside the previous leading toolbar control.")
            }
            previous = frame
        }
        guard let broadcast = frames["Broadcast"], let chat = frames["Ask AI"], let more = frames["More"],
              broadcast.minX >= max(previous.maxX, window.frame.midX),
              chat.minX >= broadcast.maxX, more.minX >= chat.maxX else {
            throw StudioError("Broadcast, Ask AI and More must stay in order on the trailing side of the title bar.")
        }
        if expectsClock {
            let clock = try textFrame("workspace-clock", size: clockSize)
            guard let divider = accessories["workspace-clock-divider"].map(screenFrame),
                  divider.minX >= more.maxX, divider.maxX <= clock.minX,
                  abs(window.frame.maxX - clock.maxX) < 45 else {
                throw StudioError("The clock must follow More and its divider at the right edge of a wide window.")
            }
        } else {
            guard accessories["workspace-clock"] == nil, accessories["workspace-clock-divider"] == nil,
                  abs(window.frame.maxX - more.maxX) < 45 else {
                throw StudioError("More must end the compact toolbar when the clock is hidden.")
            }
        }
    }
}
