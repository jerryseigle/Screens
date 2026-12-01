import SwiftUI

/// Reads native controls in Screens-owned operator windows.
@MainActor
enum OperatorInterface {
    #if os(macOS)
    typealias Window = NSWindow
    typealias ScrollView = NSScrollView
    #else
    typealias Window = UIWindow
    typealias ScrollView = UIScrollView
    #endif

    static let windows = NSHashTable<Window>.weakObjects()
    private static let layouts = NSMapTable<Window, NSString>.weakToStrongObjects()

    static func record(_ layout: WorkspaceLayout, for window: Window) {
        windows.add(window)
        layouts.setObject(layout.rawValue as NSString, forKey: window)
    }

    static var activeLayout: WorkspaceLayout? {
        guard let window = activeWindow, let raw = layouts.object(forKey: window) else { return nil }
        return WorkspaceLayout(rawValue: raw as String)
    }
    private static let controlIDs = NSMapTable<AnyObject, NSString>.weakToStrongObjects()
    private static let scrollIDs = NSMapTable<ScrollView, NSString>.weakToStrongObjects()

    static func id(for scroll: ScrollView) -> String {
        if let known = scrollIDs.object(forKey: scroll) { return known as String }
        let created = UUID().uuidString
        scrollIDs.setObject(created as NSString, forKey: scroll)
        return created
    }

    @MainActor struct Control {
        var record: JSONRecord
        var invoke: (() -> Bool)?

        init(_ fields: JSONRecord, owner: AnyObject? = nil, operation: String? = nil, invoke: (() -> Bool)? = nil) {
            record = fields
            self.invoke = invoke
            if let owner, let operation {
                let identifier = controlIDs.object(forKey: owner) ?? UUID().uuidString as NSString
                controlIDs.setObject(identifier, forKey: owner)
                record["action_id"] = identifier as String
                record["action"] = operation
            }
        }
    }

    static func isNavigationButton(_ label: String?) -> Bool {
        guard let label = label?.lowercased() else { return false }
        return ["done", "cancel", "back", "ok", "close"].contains(label)
            || label.hasPrefix("dismiss ") || label.hasPrefix("close ")
    }

    @MainActor struct ScrollArea {
        let view: ScrollView
        let position: CGPoint
        let range: CGSize
        let frame: CGRect

        var record: JSONRecord {
            ["id": OperatorInterface.id(for: view), "x": position.x, "y": position.y,
             "horizontal": range.width > 0, "vertical": range.height > 0,
             "left": frame.minX, "top": frame.minY, "width": frame.width, "height": frame.height]
        }
    }

    static func normalized(_ value: CGFloat, in range: CGFloat) -> CGFloat {
        range > 0 ? max(0, min(1, value / range)) : 0
    }

    static func register(in store: StudioStore) {
        #if os(macOS)
        let windowFields = [CommandField("window", "string", "Inspect the operator (default) or the open About window.", required: false, choices: ["operator", "about"])]
        #else
        let windowFields: [CommandField] = []
        #endif
        func target(_ args: JSONRecord) throws -> Window {
            #if os(macOS)
            if args["window"] as? String == "about" {
                guard let window = AboutWindow.shared.visibleWindow else { throw StudioError("Open the About window first.") }
                return window
            }
            #endif
            guard let window = activeWindow else { throw StudioError("Open the Screens operator window first.") }
            return window
        }
        let position = [
            CommandField("x", "number", "Horizontal scroll position from left (0) to right (1).", required: false, min: 0, max: 1),
            CommandField("y", "number", "Vertical scroll position from top (0) to bottom (1).", required: false, min: 0, max: 1)
        ]
        let area = CommandField.structure([CommandField("id", "string", "ID for this visible scroll area. Refresh it when the view changes.")] + position + [
            CommandField("horizontal", "boolean", "Can scroll horizontally."), CommandField("vertical", "boolean", "Can scroll vertically."),
            CommandField("left", "number", "Horizontal position in window points."), CommandField("top", "number", "Vertical position from the top in points."),
            CommandField("width", "number", "Visible width in points."), CommandField("height", "number", "Visible height in points.")
        ])
        let element = CommandField.structure([
            CommandField("role", "string", "Native accessibility role, such as button or static text."),
            CommandField("label", "string", "Operator-facing label, if available.", required: false),
            CommandField("identifier", "string", "An app-provided control identifier, if available.", required: false),
            CommandField("action_id", "string", "Ephemeral ID for an enabled navigation or menu action.", required: false),
            CommandField("action", "string", "Semantic navigation action available on this control.", required: false),
            CommandField("value", "string", "Visible readout, status or control value, if available.", required: false),
            CommandField("enabled", "boolean", "Whether the control is enabled.", required: false),
            CommandField("selected", "boolean", "Whether the control is selected.", required: false)
        ])
        let output = CommandField.structure([
            CommandField("width", "number", "Operator content width in points."), CommandField("height", "number", "Operator content height in points."),
            CommandField("modal_active", "boolean", "A separate modal surface is active. Its contents are excluded."),
            CommandField("controls", "array", "Controls in accessibility reading order. Mac app menus follow the window controls.", items: element),
            CommandField("next_offset", "integer", "Offset of the next page, if present.", required: false),
            CommandField("scroll_areas", "array", "Visible operator scroll areas and their normalized position.", items: area)
        ])
        store.registerNativeTool(name: "get_operator_interface", description: "Inspect the active Screens operator window: visible accessible labels, readouts, app menus, enabled states, content size and scroll positions. Text entry values and separate system dialogs are excluded.",
                                 inputs: CommandField.structure(windowFields + [CommandField("offset", "integer", "Start of the control list. Defaults to zero.", required: false, min: 0),
                                                                CommandField("limit", "integer", "Controls per page, default 150.", required: false, min: 1, max: 500)]),
                                 outputSchema: output, readOnly: true) { args in
            let window = try target(args)
            let size = contentSize(window)
            let modal = modalActive(window)
            let controls = modal ? [] : visibleControls(window)
            let offset = min(args["offset"] as? Int ?? 0, controls.count)
            let end = min(controls.count, offset + (args["limit"] as? Int ?? 150))
            var result: JSONRecord = ["width": size.width, "height": size.height, "modal_active": modal,
                                      "controls": controls[offset..<end].map(\.record), "scroll_areas": modal ? [] : scrollAreas(window).map(\.record)]
            if end < controls.count { result["next_offset"] = end }
            return result
        }
        store.registerNativeTool(name: "activate_operator_control", description: "Use the native semantic action on a currently enabled app menu, disclosure or navigation button. Get its action_id from the operator interface. Product edits and live playback have dedicated commands. System dialogs and text entry are excluded.",
                                 inputs: CommandField.structure(windowFields + [CommandField("action_id", "string", "Current action_id from get_operator_interface."),
                                                               CommandField("action", "string", "The action advertised alongside the ID.")]),
                                 outputSchema: CommandField.structure([CommandField("ok", "boolean", "The native control accepted its semantic action.")])) { args in
            let window = try target(args)
            guard !modalActive(window),
                  let control = visibleControls(window).first(where: {
                      $0.record["action_id"] as? String == args["action_id"] as? String && $0.record["action"] as? String == args["action"] as? String
                  }), let invoke = control.invoke, invoke() else {
                throw StudioError("That control is unavailable or declined its action. Inspect the operator window again.")
            }
            return ["ok": true]
        }
        store.registerNativeTool(name: "scroll_operator_area", description: "Scroll a currently visible area of the Screens operator window to a normalized position. Only the supplied axes move. Use the direct feature commands for edits and live actions.",
                                 inputs: CommandField.structure(windowFields + [CommandField("id", "string", "Current scroll area ID from get_operator_interface.")] + position), outputSchema: area) { args in
            let window = try target(args)
            guard !modalActive(window),
                  let scroll = scrollAreas(window).first(where: { id(for: $0.view) == args["id"] as? String }) else {
                throw StudioError("This scroll area is unavailable. Inspect the operator window again.")
            }
            let x = args["x"] as? Double, y = args["y"] as? Double
            guard x != nil || y != nil else { throw StudioError("Supply a horizontal or vertical scroll position.") }
            guard x == nil || scroll.range.width > 0, y == nil || scroll.range.height > 0 else { throw StudioError("That axis cannot scroll.") }
            move(scroll, to: CGPoint(x: x ?? scroll.position.x, y: y ?? scroll.position.y))
            guard let fresh = scrollAreas(window).first(where: { $0.view === scroll.view }) else { throw StudioError("The scroll area changed.") }
            return fresh.record
        }
    }

    static func displayText(_ value: Any?) -> String? {
        let text: String?
        switch value {
        case let string as String: text = string
        case let attributed as NSAttributedString: text = attributed.string
        case let number as NSNumber: text = number.stringValue
        default: text = nil
        }
        return text.flatMap { $0.isEmpty ? nil : $0 }
    }
}
