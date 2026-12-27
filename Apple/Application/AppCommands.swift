#if os(macOS)
import AppKit

/// Commands for Screens itself, as the app and Window menus have: quitting, hiding, and moving the windows that sit
/// beside the main one. The main window has set_operator_window.
@MainActor
enum AppCommands {
    private static let windowIDs = ["settings", "stream_chat", "about", "display_panel", "ask_ai"]
    /// The question on screen before quitting in the middle of an upload.
    private static var quitPrompt: NSAlert?
    private static var quitting = false

    static func register(in store: StudioStore) {
        let state = CommandField.structure([
            CommandField("quitting", "boolean", "Screens is closing."),
            CommandField("quit_prompt_open", "boolean", "Screens is asking whether to quit during an upload (answer_quit_prompt)."),
            CommandField("uploading", "string", "The file that is uploading to the cloud.", required: false),
            CommandField("hidden", "boolean", "Screens' windows are hidden, as Hide does. Audience displays are hidden with them."),
            CommandField("active", "boolean", "Screens is the app in front.")
        ])
        store.registerNativeTool(name: "get_app_state", description: "Read whether Screens is in front or hidden, what is uploading, and whether it is asking before quitting.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { _ in record }
        store.registerNativeTool(name: "quit_screens", description: "Quit Screens, as Quit in the app menu does. Every display goes dark, and a stream or recording ends. While a file is uploading Screens asks first, unless anyway is true. reopen starts it again, which a new screen recording permission needs. Use it only when the operator asks.",
                                 inputs: CommandField.structure([CommandField("anyway", "boolean", "Quit even while a file is uploading. The upload carries on next time.", required: false),
                                                                 CommandField("reopen", "boolean", "Open Screens again right after.", required: false)]),
                                 outputSchema: state) { args in
            if let upload = uploading, args["anyway"] as? Bool != true { ask(upload, reopen: args["reopen"] as? Bool == true) }
            else { leave(reopen: args["reopen"] as? Bool == true) }
            return record
        }
        store.registerNativeTool(name: "answer_quit_prompt", description: "Answer the question Screens asks before quitting during an upload: quit anyway, or keep uploading.",
                                 inputs: CommandField.structure([CommandField("quit", "boolean", "Quit anyway. false keeps uploading.")]), outputSchema: state) { args in
            guard let quitPrompt else { throw StudioError("Screens isn't asking about quitting.") }
            let button = quitPrompt.buttons[args["quit"] as? Bool == true ? 1 : 0]
            button.performClick(nil)
            return record
        }
        store.registerNativeTool(name: "set_app_visibility", description: "Hide or show Screens, hide the other apps, or show every app, as the app menu's Hide Screens, Hide Others and Show All do.",
                                 inputs: CommandField.structure([CommandField("action", "string", "What to do.", choices: ["hide", "show", "hide_others", "show_all"])]), outputSchema: state) { args in
            switch args["action"] as? String {
            case "hide":
                // Hiding the app would take the audience screens down with it, so it waits until they are off.
                guard !OutputRouter.shared.routes.values.contains(where: { $0 != "preview" }) else { throw StudioError("Turn the audience screens off first. Hiding Screens would hide them too.") }
                NSApp.hide(nil)
            case "hide_others": NSApp.hideOtherApplications(nil)
            case "show_all": NSApp.unhideAllApplications(nil)
            default:
                NSApp.unhide(nil)
                NSApp.activate()
            }
            return record
        }

        let number = { (name: String, words: String) in CommandField(name, "number", words, required: false) }
        let window = CommandField.structure([
            CommandField("window", "string", "The window.", choices: windowIDs), CommandField("open", "boolean", "It is open."),
            CommandField("minimized", "boolean", "It is in the Dock."), CommandField("in_front", "boolean", "It takes the keyboard."),
            number("x", "Left edge in macOS desktop points."), number("y", "Bottom edge."), number("width", "Width."), number("height", "Height.")
        ])
        store.registerNativeTool(name: "list_app_windows", description: "Read the windows beside the main one, Settings, Stream Chat, About and the detached Display panel: which are open and where they are.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("windows", "array", "Each window.", items: window)]), readOnly: true) { _ in
            ["windows": windowIDs.map(record)]
        }
        store.registerNativeTool(name: "set_app_window", description: "Move, resize, minimize or bring forward the open Settings, Stream Chat, About, detached Display panel or detached Ask AI window, as dragging it does. open_settings, set_stream_chat_window, show_about_window, detach_display_panel with attach_display_panel, and set_ask_ai_place, open and close them.",
                                 inputs: CommandField.structure([CommandField("window", "string", "The window.", choices: windowIDs),
                                                                 CommandField("minimized", "boolean", "Put it in the Dock, or bring it back.", required: false),
                                                                 CommandField("bring_forward", "boolean", "Put it in front.", required: false),
                                                                 number("x", "Left edge in macOS desktop points."), number("y", "Bottom edge."), number("width", "Width."), number("height", "Height.")]),
                                 outputSchema: window) { args in
            let id = args["window"] as? String ?? ""
            guard let found = find(id) else { throw StudioError("Open that window first.") }
            if let minimized = args["minimized"] as? Bool, minimized != found.isMiniaturized {
                guard found.styleMask.contains(.miniaturizable) else { throw StudioError("This window cannot be minimized.") }
                minimized ? found.miniaturize(nil) : found.deminiaturize(nil)
            }
            func value(_ key: String, _ current: CGFloat) -> CGFloat { (args[key] as? NSNumber).map { CGFloat($0.doubleValue) } ?? current }
            var frame = found.frame
            let resizes = args["width"] != nil || args["height"] != nil
            if resizes {
                guard found.styleMask.contains(.resizable) else { throw StudioError("This window keeps its size.") }
                frame.size = CGSize(width: max(found.minSize.width, value("width", frame.width)), height: max(found.minSize.height, value("height", frame.height)))
            }
            frame.origin = CGPoint(x: value("x", frame.minX), y: value("y", frame.minY))
            if frame != found.frame { found.setFrame(found.constrainFrameRect(frame, to: found.screen), display: true) }
            if args["bring_forward"] as? Bool == true { found.makeKeyAndOrderFront(nil) }
            return record(id)
        }
    }

    static var uploading: String? {
        guard let transfer = CloudMedia.shared.transfer, transfer.upload else { return nil }
        return transfer.name
    }

    private static var record: JSONRecord {
        var result: JSONRecord = ["quitting": quitting, "quit_prompt_open": quitPrompt != nil, "hidden": NSApp.isHidden, "active": NSApp.isActive]
        result["uploading"] = uploading
        return result
    }

    // MARK: Quitting

    /// Quit asks first while a file is uploading, so nobody shuts a Mac before the others have the file.
    private static func ask(_ name: String, reopen: Bool) {
        guard quitPrompt == nil else { return }
        let alert = NSAlert()
        alert.messageText = "\(name) is still uploading"
        alert.informativeText = "Other computers get it once the upload finishes. If you quit now, it carries on the next time Screens opens."
        alert.addButton(withTitle: "Keep Uploading")
        alert.addButton(withTitle: "Quit Anyway")
        quitPrompt = alert
        let answered: (NSApplication.ModalResponse) -> Void = { response in
            quitPrompt = nil
            if response == .alertSecondButtonReturn { leave(reopen: reopen) }
        }
        // A sheet leaves the rest of Screens, and its commands, working while it waits.
        if let window = OperatorInterface.activeWindow, window.isVisible, window.attachedSheet == nil { alert.beginSheetModal(for: window, completionHandler: answered) }
        else { answered(alert.runModal()) }
    }

    /// Waits a moment, so a chatbot that asked hears back before the connection closes.
    private static func leave(reopen: Bool) {
        guard !quitting else { return }
        quitting = true
        if reopen { LibraryManager.shared.relaunch() }
        else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) } }
    }

    // MARK: Windows

    private static func find(_ id: String) -> NSWindow? {
        if id == "about" { return AboutWindow.shared.visibleWindow }
        let name = id.replacingOccurrences(of: "_", with: "-")
        return NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(name) == true && ($0.isVisible || $0.isMiniaturized) }
    }

    private static func record(_ id: String) -> JSONRecord {
        guard let window = find(id) else { return ["window": id, "open": false, "minimized": false, "in_front": false] }
        return ["window": id, "open": true, "minimized": window.isMiniaturized, "in_front": window.isKeyWindow,
                "x": window.frame.minX, "y": window.frame.minY, "width": window.frame.width, "height": window.frame.height]
    }
}
#else
import UIKit

/// Commands for Screens itself, as the Mac's app and Window menus have. iPadOS keeps some of these for itself: apps
/// don't quit or hide on iPad, and the person moves and sizes windows. Those commands are here with the same inputs
/// and say so, and the rest work as on the Mac.
@MainActor
enum AppCommands {
    private static let windowIDs = ["settings", "stream_chat", "about", "display_panel", "ask_ai"]
    /// The Settings and Stream Chat windows as they open, for the window commands. About keeps its own.
    static var hosts: [String: UIWindow] = [:]

    static func register(in store: StudioStore) {
        let state = CommandField.structure([
            CommandField("quitting", "boolean", "Screens is closing."),
            CommandField("quit_prompt_open", "boolean", "Screens is asking whether to quit during an upload (answer_quit_prompt)."),
            CommandField("uploading", "string", "The file that is uploading to the cloud.", required: false),
            CommandField("hidden", "boolean", "Screens' windows are hidden, as Hide does. Audience displays are hidden with them."),
            CommandField("active", "boolean", "Screens is the app in front.")
        ])
        store.registerNativeTool(name: "get_app_state", description: "Read whether Screens is in front or hidden, what is uploading, and whether it is asking before quitting.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { _ in record }
        store.registerNativeTool(name: "quit_screens", description: "Quit Screens, as Quit in the app menu does on a Mac. iPadOS closes apps only from the app switcher, so on iPad this says so; reopen asks the operator to close Screens and open it again.",
                                 inputs: CommandField.structure([CommandField("anyway", "boolean", "Quit even while a file is uploading. The upload carries on next time.", required: false),
                                                                 CommandField("reopen", "boolean", "Open Screens again right after.", required: false)]),
                                 outputSchema: state) { args in
            if args["reopen"] as? Bool == true {
                LibraryManager.shared.relaunch()
                return record
            }
            throw StudioError("iPadOS closes apps itself. Swipe up from the bottom, then swipe Screens away.")
        }
        store.registerNativeTool(name: "answer_quit_prompt", description: "Answer the question Screens asks before quitting during an upload: quit anyway, or keep uploading.",
                                 inputs: CommandField.structure([CommandField("quit", "boolean", "Quit anyway. false keeps uploading.")]), outputSchema: state) { _ in
            throw StudioError("Screens isn't asking about quitting.")
        }
        store.registerNativeTool(name: "set_app_visibility", description: "Hide or show Screens, hide the other apps, or show every app, as the Mac's app menu does. iPadOS shows and hides apps itself, so on iPad only show works, bringing the Screens window forward.",
                                 inputs: CommandField.structure([CommandField("action", "string", "What to do.", choices: ["hide", "show", "hide_others", "show_all"])]), outputSchema: state) { args in
            guard args["action"] as? String == "show" else { throw StudioError("iPadOS shows and hides apps itself. Use the app switcher or the Dock.") }
            if let scene = OperatorInterface.activeWindow?.windowScene { UIApplication.shared.requestSceneSessionActivation(scene.session, userActivity: nil, options: nil) }
            return record
        }

        let number = { (name: String, words: String) in CommandField(name, "number", words, required: false) }
        let window = CommandField.structure([
            CommandField("window", "string", "The window.", choices: windowIDs), CommandField("open", "boolean", "It is open."),
            CommandField("minimized", "boolean", "It is in the Dock."), CommandField("in_front", "boolean", "It takes the keyboard."),
            number("x", "Left edge in points on this screen."), number("y", "Top edge."), number("width", "Width."), number("height", "Height.")
        ])
        store.registerNativeTool(name: "list_app_windows", description: "Read the windows beside the main one, Settings, Stream Chat, About and the detached Display panel: which are open and where they are.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("windows", "array", "Each window.", items: window)]), readOnly: true) { _ in
            ["windows": windowIDs.map(record)]
        }
        store.registerNativeTool(name: "set_app_window", description: "Bring the open Settings, Stream Chat, About, detached Display panel or detached Ask AI window forward, as tapping it does. iPadOS lets the person move, size and minimize windows, so on iPad those inputs say so. open_settings, set_stream_chat_window, show_about_window, detach_display_panel with attach_display_panel, and set_ask_ai_place, open and close them.",
                                 inputs: CommandField.structure([CommandField("window", "string", "The window.", choices: windowIDs),
                                                                 CommandField("minimized", "boolean", "Put it in the Dock, or bring it back.", required: false),
                                                                 CommandField("bring_forward", "boolean", "Put it in front.", required: false),
                                                                 number("x", "Left edge in points on this screen."), number("y", "Top edge."), number("width", "Width."), number("height", "Height.")]),
                                 outputSchema: window) { args in
            let id = args["window"] as? String ?? ""
            guard let found = find(id) else { throw StudioError("Open that window first.") }
            if ["minimized", "x", "y", "width", "height"].contains(where: { args[$0] != nil }) {
                throw StudioError("iPadOS places and sizes its windows itself. Drag the window, or its corner, to change it.")
            }
            if args["bring_forward"] as? Bool == true, let scene = found.windowScene {
                UIApplication.shared.requestSceneSessionActivation(scene.session, userActivity: nil, options: nil)
            }
            return record(id)
        }
    }

    static var uploading: String? {
        guard let transfer = CloudMedia.shared.transfer, transfer.upload else { return nil }
        return transfer.name
    }

    private static var record: JSONRecord {
        var result: JSONRecord = ["quitting": false, "quit_prompt_open": false, "hidden": false,
                                  "active": UIApplication.shared.applicationState == .active]
        result["uploading"] = uploading
        return result
    }

    private static func find(_ id: String) -> UIWindow? {
        if id == "about" { return AboutWindow.shared.visibleWindow }
        guard let window = hosts[id], window.windowScene?.activationState != .unattached else { return nil }
        return window
    }

    private static func record(_ id: String) -> JSONRecord {
        guard let window = find(id) else { return ["window": id, "open": false, "minimized": false, "in_front": false] }
        let frame = window.convert(window.bounds, to: window.screen.coordinateSpace)
        return ["window": id, "open": true, "minimized": window.windowScene?.activationState == .background, "in_front": window.isKeyWindow,
                "x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height]
    }
}
#endif
