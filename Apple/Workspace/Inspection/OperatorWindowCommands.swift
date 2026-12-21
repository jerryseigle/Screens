import SwiftUI

@MainActor
enum OperatorWindowCommands {
    static func register(in store: StudioStore) {
        #if os(macOS)
        let mode = CommandField("mode", "string", "Operator window mode.", required: false, choices: Mode.allCases.map(\.rawValue))
        let zoomed = CommandField("zoomed", "boolean", "Use the native macOS Window > Zoom size, or restore the previous size. Applies in windowed mode.", required: false)
        let toolbar = CommandField("toolbar_visible", "boolean", "Show or hide the native operator title toolbar, when one is installed.", required: false)
        let coordinates = [
            CommandField("x", "number", "Left edge in global Mac desktop points. Negative coordinates are valid.", required: false),
            CommandField("y", "number", "Bottom edge in global Mac desktop points. The main display's lower-left corner is the origin.", required: false),
            CommandField("width", "number", "Window frame width in points, including chrome.", required: false, min: 1),
            CommandField("height", "number", "Window frame height in points, including chrome.", required: false, min: 1)
        ]
        let rect = CommandField.structure(coordinates.map { CommandField($0.name, schema: $0.schema) })
        let monitorSchema = CommandField.structure([
            CommandField("id", "string", "Connected monitor ID, shared with display routing."),
            CommandField("name", "string", "Monitor name shown by macOS."),
            CommandField("frame", schema: rect),
            CommandField("work_area", schema: rect)
        ])
        let info = CommandField.structure([
            CommandField("window_id", "string", "The Screens operator window."),
            CommandField("title", "string", "The name shown in the Mac operator title bar."),
            CommandField("app_name", "string", "The macOS application name used in the app menu and About window."),
            CommandField("about_description", "string", "The description in About ChurchPolished Screens. get_about_window reads each line separately.", required: false),
            CommandField("about_credits", "string", "The full credits and attribution notice in About ChurchPolished Screens.", required: false),
            CommandField("mode", schema: mode.schema),
            CommandField("zoomed", schema: zoomed.schema),
            CommandField("can_zoom", "boolean", "The operator window currently supports native Zoom."),
            toolbar,
            CommandField("frame", schema: rect),
            CommandField("screen_id", "string", "The monitor containing this window.", required: false),
            CommandField("screens", "array", "All connected monitors and their available work areas.", items: monitorSchema),
            CommandField("changing", "boolean", "A command is moving or changing the window mode.")
        ])
        store.registerNativeTool(name: "get_operator_window", description: "Read the Mac operator window's title, position, size, mode, native Zoom and toolbar visibility, and connected monitor work areas, including when minimized.",
                                 inputs: CommandField.structure([]), outputSchema: info, readOnly: true) { _ in
            try snapshot(operatorWindow())
        }
        store.registerNativeTool(name: "get_app_license", description: "Read the complete license agreement included with this copy of ChurchPolished Screens.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("text", "string", "The full license text.")]), readOnly: true) { _ in
            ["text": try AboutSection.license.text()]
        }
        store.registerNativeTool(name: "open_app_license", description: "Open the license agreement shown under License in About ChurchPolished Screens in the Mac’s text viewer.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("opened", "boolean", "The license file was opened.")])) { _ in
            guard try NSWorkspace.shared.open(AboutSection.license.url()) else { throw StudioError("The Mac could not open the license agreement.") }
            return ["opened": true]
        }
        store.registerNativeAsyncTool(name: "set_operator_window", description: "Move, resize, zoom, minimize or enter full screen on the Mac operator window. Show or hide its native toolbar. Use zoomed or a frame in windowed mode. Results report the actual window state accepted by macOS.",
                                      inputs: CommandField.structure([mode, zoomed, toolbar, CommandField("screen_id", "string", "Target monitor ID from get_operator_window.", required: false)] + coordinates),
                                      outputSchema: info) { args in
            guard !args.isEmpty else { throw StudioError("Supply a window setting to change.") }
            guard !changing else { throw StudioError("The operator window is changing. Read its state and try again.") }
            let window = try operatorWindow()
            guard !OperatorInterface.modalActive(window) else { throw StudioError("Finish the open dialog before changing the operator window.") }
            let requested = (args["mode"] as? String).flatMap(Mode.init(rawValue:))
            let geometry = ["screen_id", "x", "y", "width", "height"].contains { args[$0] != nil }
            let wantsZoom = args["zoomed"] as? Bool
            let showToolbar = args["toolbar_visible"] as? Bool
            guard !geometry || (requested ?? Mode(window)) == .windowed else {
                throw StudioError("Specify windowed mode to change the operator window frame.")
            }
            if wantsZoom != nil {
                guard !geometry else { throw StudioError("Choose native Zoom or a specific window frame.") }
                guard (requested ?? Mode(window)) == .windowed && supportsZoom(window) else { throw StudioError("Native Zoom needs a resizable, windowed operator window.") }
            }
            guard showToolbar == nil || window.toolbar != nil else { throw StudioError("This window has no native toolbar.") }
            let target = try targetScreen(args["screen_id"] as? String, window: window)
            let values = CommandValues(raw: args)
            // AppKit uses floating-point points, but every reachable point is near a connected display.
            let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
            for key in ["x", "y", "width", "height"] {
                guard let number = args[key] as? NSNumber else { continue }
                let value = CGFloat(number.doubleValue)
                switch key {
                case "width" where value > max(desktop.width, window.frame.width),
                     "height" where value > max(desktop.height, window.frame.height):
                    throw StudioError("That size exceeds the connected desktop. Read the available monitor frames.")
                case "x" where value < desktop.minX - desktop.width || value > desktop.maxX,
                     "y" where value < desktop.minY - desktop.height || value > desktop.maxY:
                    throw StudioError("That position lies outside the connected desktop.")
                default: break
                }
            }
            changing = true
            defer { changing = false }
            if let requested { try await changeMode(requested, for: window) }
            if let showToolbar, window.toolbar?.isVisible != showToolbar { window.toggleToolbarShown(nil) }
            if let wantsZoom, window.isZoomed != wantsZoom { window.zoom(nil) }
            if geometry {
                let current = window.frame
                let currentArea = try targetScreen(nil, window: window).visibleFrame
                let dx = args["screen_id"] == nil ? 0 : target.visibleFrame.minX - currentArea.minX
                let dy = args["screen_id"] == nil ? 0 : target.visibleFrame.maxY - currentArea.maxY
                let fitting = window.frameRect(forContentRect: CGRect(origin: .zero, size: window.contentView?.fittingSize ?? .zero)).size
                let width = min(window.maxSize.width, max(values.number("width", default: current.width), window.minSize.width, fitting.width))
                let height = min(window.maxSize.height, max(values.number("height", default: current.height), window.minSize.height, fitting.height))
                // Keep the top-left corner fixed even when the requested size reaches a native layout limit.
                let frame = CGRect(x: values.number("x", default: current.minX + dx),
                                   y: values.number("y", default: current.maxY + dy - height), width: width, height: height)
                let monitor = args["screen_id"] == nil ? screen(overlapping: frame) ?? target : target
                window.setFrame(window.constrainFrameRect(frame, to: monitor), display: true)
            }
            changing = false
            return snapshot(window)
        }
        #else
        // iPadOS places, sizes and minimizes its windows itself, so these read the window and explain the rest.
        let info = CommandField.structure([
            CommandField("window_id", "string", "The Screens operator window."),
            CommandField("title", "string", "The name of the operator window."),
            CommandField("app_name", "string", "The application name used in the About window."),
            CommandField("about_description", "string", "The description in About ChurchPolished Screens.", required: false),
            CommandField("about_credits", "string", "The full credits and attribution notice in About ChurchPolished Screens.", required: false),
            CommandField("mode", "string", "windowed or full_screen."),
            CommandField("frame", "object", "The window's place and size on its screen, in points."),
            CommandField("screens", "array", "The screen holding the window.", items: ["type": "object"])
        ])
        store.registerNativeTool(name: "get_operator_window", description: "Read the operator window's title, size and whether it fills the screen.",
                                 inputs: CommandField.structure([]), outputSchema: info, readOnly: true) { _ in
            guard let window = OperatorInterface.activeWindow else { throw StudioError("Open the Screens operator window first.") }
            let frame = window.convert(window.bounds, to: window.screen.coordinateSpace)
            let screen = window.screen.bounds
            func rect(_ r: CGRect) -> JSONRecord { ["x": r.minX, "y": r.minY, "width": r.width, "height": r.height] }
            return ["window_id": "operator", "title": AboutScreens.name, "app_name": AboutScreens.name,
                    "about_description": AboutScreens.summary + " " + AboutScreens.detail, "about_credits": AboutScreens.credits,
                    "mode": frame.size == screen.size ? "full_screen" : "windowed", "frame": rect(frame),
                    "screens": [["id": "main", "name": "This iPad", "frame": rect(screen), "work_area": rect(screen)]]]
        }
        store.registerNativeTool(name: "get_app_license", description: "Read the complete license agreement included with this copy of ChurchPolished Screens.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("text", "string", "The full license text.")]), readOnly: true) { _ in
            ["text": try AboutSection.license.text()]
        }
        store.registerNativeTool(name: "open_app_license", description: "Open About ChurchPolished Screens showing the license agreement.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("opened", "boolean", "The license was opened.")])) { _ in
            AboutWindow.shared.show()
            AboutWindow.shared.setSection(.license)
            return ["opened": true]
        }
        store.registerNativeAsyncTool(name: "set_operator_window", description: "On Mac, moves, resizes, zooms, minimizes or fills the screen with the operator window. iPadOS does this itself, so here it explains how.",
                                      inputs: CommandField.structure([CommandField("mode", "string", "Operator window mode.", required: false)]),
                                      outputSchema: info) { _ in
            throw StudioError("iPadOS places and sizes its windows itself. Use the buttons at the top of the window, or drag its corner, to change it.")
        }
        #endif
    }

    #if os(macOS)
    private enum Mode: String, CaseIterable {
        case windowed, minimized, fullScreen = "full_screen"

        @MainActor init(_ window: NSWindow) {
            if window.isMiniaturized { self = .minimized }
            else if window.styleMask.contains(.fullScreen) { self = .fullScreen }
            else { self = .windowed }
        }
    }
    private static var changing = false

    private static func supportsZoom(_ window: NSWindow) -> Bool {
        window.styleMask.contains(.resizable) && window.standardWindowButton(.zoomButton) != nil
    }

    private static func operatorWindow() throws -> NSWindow {
        guard let window = OperatorInterface.activeWindow ?? OperatorInterface.windows.allObjects.first(where: \.isMiniaturized) else {
            throw StudioError("Open the Screens operator window first.")
        }
        return window
    }

    static func screen(overlapping frame: CGRect) -> NSScreen? {
        NSScreen.screens.filter { $0.frame.intersects(frame) }.max {
            let first = $0.frame.intersection(frame), second = $1.frame.intersection(frame)
            return first.width * first.height < second.width * second.height
        }
    }

    private static func targetScreen(_ id: String?, window: NSWindow) throws -> NSScreen {
        if let id {
            guard let screen = NSScreen.screens.first(where: { OutputRouter.screenID($0) == id }) else { throw StudioError("The requested monitor is no longer connected.") }
            return screen
        }
        guard let screen = window.screen ?? screen(overlapping: window.frame) ?? NSScreen.main else { throw StudioError("No operator monitor is available.") }
        return screen
    }

    private static func snapshot(_ window: NSWindow) -> JSONRecord {
        func rect(_ frame: CGRect) -> JSONRecord { ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height] }
        let screens: [JSONRecord] = NSScreen.screens.compactMap { monitor in
            guard let id = OutputRouter.screenID(monitor) else { return nil }
            return ["id": id, "name": monitor.localizedName, "frame": rect(monitor.frame), "work_area": rect(monitor.visibleFrame)]
        }
        var result: JSONRecord = ["window_id": "operator", "title": window.title, "mode": Mode(window).rawValue,
                                  "zoomed": window.isZoomed, "can_zoom": Mode(window) == .windowed && supportsZoom(window) && !OperatorInterface.modalActive(window) && !changing,
                                  "frame": rect(window.frame), "screens": screens, "changing": changing]
        result["toolbar_visible"] = window.toolbar?.isVisible
        result["app_name"] = AboutScreens.name
        result["about_description"] = AboutScreens.summary + " " + AboutScreens.detail
        result["about_credits"] = AboutScreens.credits
        if let current = try? targetScreen(nil, window: window), let id = OutputRouter.screenID(current) { result["screen_id"] = id }
        return result
    }

    @MainActor private final class FullScreenObserver: NSObject {
        var finished = false
        @objc func didChange(_ note: Notification) { finished = true }
    }

    private static func changeMode(_ target: Mode, for window: NSWindow) async throws {
        guard Mode(window) != target else { return }
        let clock = ContinuousClock()
        func wait(_ predicate: () -> Bool) async throws {
            let deadline = clock.now.advanced(by: .seconds(8))
            while !predicate() {
                guard clock.now < deadline else { throw StudioError("macOS did not complete the window change. Read the current window state.") }
                try await Task.sleep(for: .milliseconds(40))
            }
        }
        if window.isMiniaturized {
            window.deminiaturize(nil)
            try await wait { !window.isMiniaturized }
        }
        if window.styleMask.contains(.fullScreen) != (target == .fullScreen) {
            let observer = FullScreenObserver()
            let name = target == .fullScreen ? NSWindow.didEnterFullScreenNotification : NSWindow.didExitFullScreenNotification
            NotificationCenter.default.addObserver(observer, selector: #selector(FullScreenObserver.didChange(_:)), name: name, object: window)
            defer { NotificationCenter.default.removeObserver(observer) }
            window.toggleFullScreen(nil)
            try await wait { observer.finished }
        }
        if target == .minimized {
            guard window.styleMask.contains(.miniaturizable) else { throw StudioError("This window cannot be minimized.") }
            window.miniaturize(nil)
            try await wait { window.isMiniaturized }
        }
    }
    #endif
}
