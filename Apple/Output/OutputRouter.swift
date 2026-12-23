import SwiftUI
import Combine
#if os(macOS)
import AppKit
import CoreGraphics
#endif

struct OutputDestination: Identifiable {
    let id: String
    let name: String
    var fullScreenID: String?

    func contains(route: String?) -> Bool {
        guard let route else { return false }
        return route == id || route == fullScreenID
    }

    func label(for route: String?) -> String {
        route != nil && fullScreenID == route ? "Full screen on this display" : name
    }
}

enum OutputCardStatus: String, CaseIterable {
    case live = "Live", clear = "Clear", preview = "Preview", cued = "Cued"

    init(output: StudioOutput, route: String?, broadcastOutputID: String?) {
        if broadcastOutputID == output.id { self = .live }
        else if !output.hasContent { self = .clear }
        else if route == "preview" { self = .preview }
        else { self = route == nil ? .cued : .live }
    }
}

@MainActor
final class OutputRouter: NSObject, ObservableObject {
    static let shared = OutputRouter()
    @Published private(set) var routes: [String: String] = [:]
    @Published var localPreview: String?
    private var storeObservation: AnyCancellable?
    #if os(macOS)
    private var windows: [String: NSWindow] = [:]
    private let pointerGuard = AudiencePointerGuard()
    private let mainDisplayEscape = MainDisplayEscape()
    #else
    private let mainDisplayEscape = MainDisplayEscape()
    #endif

    var destinations: [OutputDestination] {
        #if os(macOS)
        let localID = operatorScreen.flatMap(Self.screenID)
        let otherScreens: [OutputDestination] = NSScreen.screens.compactMap { screen in
            guard let id = Self.screenID(screen), id != localID else { return nil }
            return OutputDestination(id: id, name: screen.localizedName)
        }
        #else
        let localID = AudienceScreens.builtInID
        let otherScreens = AudienceScreens.shared.screens.map { OutputDestination(id: $0.id, name: $0.name) }
        // iPhone has no preview window; a display can fill its screen.
        if PhoneLayout.isPhone { return [OutputDestination(id: localID, name: "This iPhone")] + otherScreens }
        #endif
        return [OutputDestination(id: "preview", name: "Preview window", fullScreenID: localID)] + otherScreens
    }

    func registerCommands(in store: StudioStore) {
        let outputID = CommandField("output_id", "string", "Configured output ID returned by list_outputs.")
        let destinationID = CommandField("destination_id", "string", "A destination id or its full_screen_id from list_output_destinations.")
        let route = CommandField.structure([outputID, destinationID])
        let dest = CommandField.structure([
            CommandField("id", "string", "Default destination ID."),
            CommandField("name", "string", "Display name."),
            CommandField("full_screen_id", "string", "Alternate destination ID to fill the operator monitor on Mac.", required: false)
        ])
        let card = CommandField.structure([
            outputID,
            CommandField("status", "string", "Status shown beside this output’s name in the Display panel.", choices: OutputCardStatus.allCases.map(\.rawValue)),
            CommandField("content_summary", "string", "Content label shown on the output card."),
            CommandField("can_clear_all", "boolean", "Whether Clear All is available for this display, including during a Media fade-out."),
            CommandField("destination_label", "string", "Connected destination label shown below the preview.", required: false)
        ])
        var destinationState = [
            CommandField("destinations", "array", "Displays and preview windows.", items: dest),
            CommandField("output_cards", "array", "Display panel cards in operator order. For individual layers, use get_output_state.", items: card),
            CommandField("routes", schema: ["type": "object", "description": "Open output IDs mapped to their destination IDs.", "additionalProperties": ["type": "string"]])
        ]
        #if os(macOS)
        destinationState.append(CommandField("main_destination_id", "string", "Mac system main display. Escape releases only the output on this destination, or the one covering the operator's window."))
        destinationState.append(CommandField("audience_on", "boolean", "The Audience button is green: an audience display is on a screen. Change it with set_audience_screens."))
        destinationState.append(CommandField("operator_covered_by", "string", "The output filling the operator's own screen over the Screens window, when one is. Moving the mouse shows an X that closes it, as Escape and close_main_display_output do.", required: false))
        destinationState.append(CommandField("identifying", "boolean", "Whether Identify Displays cards are on the screens now (identify_displays)."))
        #else
        destinationState.append(CommandField("main_destination_id", "string", "This device's own screen. Escape and the X release the display filling it."))
        destinationState.append(CommandField("audience_on", "boolean", "The Audience button is green: an audience display is on a screen. Change it with set_audience_screens."))
        destinationState.append(CommandField("operator_covered_by", "string", "The display filling this device's own screen over the Screens window, when one is. Touching the screen shows an X that closes it, as Escape and close_main_display_output do.", required: false))
        destinationState.append(CommandField("identifying", "boolean", "Whether Identify Displays cards are on the screens now (identify_displays)."))
        #endif
        store.registerNativeTool(name: "list_output_destinations",
                                 description: "Read the connected displays and the operator’s Display panel, including its Live, Clear, Preview or Cued status for each output. While running another Mac the cards are that Mac's and the destinations are this one's.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure(destinationState), readOnly: true) { [self, weak store] _ in
            let available = destinations
            let choices = available.map { destination in
                var entry = ["id": destination.id, "name": destination.name]
                entry["full_screen_id"] = destination.fullScreenID
                return entry
            }
            let cards: [JSONRecord] = (store?.outputs ?? []).map { output in
                let status = OutputCardStatus(output: output, route: OtherMac.shared.route(output.id), broadcastOutputID: OtherMac.shared.onAirOutputID)
                var row: JSONRecord = ["output_id": output.id, "status": status.rawValue, "content_summary": output.contentSummary,
                                       "can_clear_all": output.canClearAll(at: .now)]
                row["destination_label"] = OtherMac.shared.routeLabel(output.id)
                return row
            }
            var state: JSONRecord = ["destinations": choices, "routes": routes, "output_cards": cards]
            #if os(macOS)
            state["main_destination_id"] = Self.destinationID(CGMainDisplayID())
            state["identifying"] = DisplayIdentifier.shared.showing
            state["audience_on"] = store.map { !AudienceSwitch.shared.showing($0, self).isEmpty } ?? false
            state["operator_covered_by"] = operatorCoverID
            #else
            state["main_destination_id"] = AudienceScreens.builtInID
            state["identifying"] = DisplayIdentifier.shared.showing
            state["audience_on"] = store.map { !AudienceSwitch.shared.showing($0, self).isEmpty } ?? false
            state["operator_covered_by"] = operatorCoverID
            #endif
            return state
        }
        store.registerNativeTool(name: "open_output",
                                 description: "Show a configured output on a physical screen or in the operator preview. Each physical screen carries one output. On Mac it stays above ordinary windows while system screenshot shortcuts remain available.",
                                 inputs: route, outputSchema: route) { [weak store, self] args in
            guard let store, let id = args["output_id"] as? String,
                  let target = args["destination_id"] as? String,
                  let output = store.ownOutputs.first(where: { $0.id == id }),
                  destinations.contains(where: { $0.contains(route: target) }) else {
                throw StudioError("Choose an existing output and an available destination.")
            }
            try present(output, at: target, store: store)
            return ["output_id": id, "destination_id": target]
        }
        store.registerNativeTool(name: "close_output",
                                 description: "Close the selected audience window or detach it from its external screen. The prepared cue is preserved.",
                                 inputs: CommandField.structure([outputID]), outputSchema: CommandField.structure([outputID])) { [self] args in
            guard let id = args["output_id"] as? String, routes[id] != nil else {
                throw StudioError("This output has no open audience window.")
            }
            close(id)
            AudienceSwitch.shared.forget(id)
            return ["output_id": id]
        }
        store.registerNativeTool(name: "close_physical_outputs",
                                 description: "Stop sending to all routed physical displays. The preview window and prepared cues stay available.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                                    CommandField("output_ids", "array", "IDs of the outputs detached from a physical screen.", items: ["type": "string"])
                                 ])) { [self] _ in
            let physical = routes.keys.filter { routes[$0] != "preview" }.sorted()
            for id in physical { close(id) }
            return ["output_ids": physical]
        }
        storeObservation = store.objectWillChange.sink { [weak self, weak store] _ in
            DispatchQueue.main.async {
                guard let self, let store else { return }
                for id in self.routes.keys.filter({ id in !store.ownOutputs.contains { $0.id == id } }) {
                    self.close(id)
                }
            }
        }
        #if os(macOS)
        mainDisplayEscape.register(in: store, router: self)
        AudienceSwitch.shared.register(in: store, router: self)
        DisplayIdentifier.shared.register(in: store)
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeScreenNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(operatorWindowChangedScreen(_:)),
                                               name: NSWindow.didChangeScreenNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screenConfigurationChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSApplication.willTerminateNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(closeWindowsOnQuit),
                                               name: NSApplication.willTerminateNotification, object: nil)
        #else
        mainDisplayEscape.register(in: store, router: self)
        AudienceSwitch.shared.register(in: store, router: self)
        DisplayIdentifier.shared.register(in: store)
        NotificationCenter.default.removeObserver(self, name: AudienceScreens.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screenConfigurationChanged),
                                               name: AudienceScreens.changed, object: nil)
        #endif
    }

    private func present(_ output: StudioOutput, at target: String, store: StudioStore) throws {
        let id = output.id
        #if os(macOS)
        let window: NSWindow
        if routes[id] == target, let current = windows[id] {
            current.orderFrontRegardless()
            if escapableOutputID == id { NSApp.activate() }
            return
        }
        if target == "preview" {
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 864, height: 486),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            window.contentAspectRatio = NSSize(width: 16, height: 9)
            if let screen = operatorScreen {
                let area = screen.visibleFrame
                let size = window.frame.size
                let centered = NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                                      width: size.width, height: size.height)
                window.setFrame(window.constrainFrameRect(centered, to: screen), display: false)
            } else {
                window.center()
            }
        } else if let previous = routes.first(where: { $0.value == target })?.key,
                  let existing = windows[previous] as? AudienceWindow {
            // Reuse the audience window so reassignment never reveals the desktop.
            window = existing
            windows.removeValue(forKey: previous)
            routes.removeValue(forKey: previous)
        } else if let screen = NSScreen.screens.first(where: { Self.screenID($0) == target }) {
            window = AudienceWindow(screen: screen)
        } else {
            throw StudioError("That display has disconnected.")
        }
        // Acquire the new destination before releasing the output's previous one.
        if routes[id] != nil { close(id) }
        window.contentViewController = NSHostingController(rootView: AudienceView(store: store, outputID: id))
        if let audience = window as? AudienceWindow, let screen = NSScreen.screens.first(where: { Self.screenID($0) == target }) {
            audience.setFrame(screen.frame, display: false)
        }
        window.backgroundColor = .black
        window.title = "Screens • " + output.name
        window.isReleasedWhenClosed = false
        window.delegate = self
        windows[id] = window
        window.orderFrontRegardless()
        #else
        if routes[id] == target { return }
        // Acquire the new destination before releasing the output's previous one.
        if routes[id] != nil { close(id) }
        switch target {
        case "preview":
            AudienceScreens.shared.openPreview(id)
        case AudienceScreens.builtInID:
            if let previous = operatorCoverID { routes.removeValue(forKey: previous) }
            AudienceScreens.shared.cover = id
            // The display lies over the operator's window, beneath any page open on iPhone.
            PhoneLayout.shared.show(nil)
        default:
            guard let screen = AudienceScreens.shared.screen(target) else { throw StudioError("That display has disconnected.") }
            // The screen goes straight from one display to the next, so the room never sees black in between.
            if let previous = routes.first(where: { $0.value == target })?.key { routes.removeValue(forKey: previous) }
            screen.show(AudienceView(store: store, outputID: id))
        }
        #endif
        routes[id] = target
        #if os(macOS)
        if target != "preview" { AudienceSwitch.shared.placed(id, on: target) }
        updateOperatorCover()
        if escapableOutputID == id { NSApp.activate() }
        #else
        if target != "preview" { AudienceSwitch.shared.placed(id, on: target) }
        #endif
    }

    func close(_ id: String) {
        let target = routes.removeValue(forKey: id)
        #if os(macOS)
        if let window = windows.removeValue(forKey: id) {
            window.delegate = nil
            window.close()
        }
        updateOperatorCover()
        #else
        switch target {
        case "preview": AudienceScreens.shared.closePreview(id)
        case AudienceScreens.builtInID: if AudienceScreens.shared.cover == id { AudienceScreens.shared.cover = nil }
        case let screen?: AudienceScreens.shared.screen(screen)?.show(Optional<EmptyView>.none)
        default: break
        }
        #endif
    }

    #if os(iOS)
    /// The pixel size of the screen an output is open on, for a stage layout that matches its screen.
    func screenPixelSize(forOutput outputID: String) -> CanvasSize? {
        guard let route = routes[outputID] else { return nil }
        let size: CGSize
        if route == AudienceScreens.builtInID {
            guard let screen = AudienceScreens.shared.operatorScreen else { return nil }
            size = screen.nativeBounds.size
        } else {
            guard let screen = AudienceScreens.shared.screen(route) else { return nil }
            size = screen.pixelSize
        }
        return CanvasSize(width: Double(size.width), height: Double(size.height)).clamped()
    }

    func isOnScreen(_ outputID: String) -> Bool { routes[outputID].map { $0 != "preview" } ?? false }

    var operatorScreenID: String? { AudienceScreens.builtInID }

    /// The output filling this device's own screen.
    var operatorCoverID: String? { routes.first { $0.value == AudienceScreens.builtInID }?.key }

    /// A display connected or disconnected: outputs on one that left close, and the panel refreshes.
    @objc private func screenConfigurationChanged() {
        for (id, target) in routes where target != "preview" && target != AudienceScreens.builtInID {
            if AudienceScreens.shared.screen(target) == nil { close(id) }
        }
        objectWillChange.send()
    }
    #endif

    #if os(macOS)
    static func destinationID(_ display: CGDirectDisplayID) -> String { "monitor-\(display)" }

    private static func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    static func screenID(_ screen: NSScreen) -> String? {
        displayID(screen).map(destinationID)
    }

    /// The pixel size of the physical screen an output is open on, for a stage layout that matches its screen.
    func screenPixelSize(forOutput outputID: String) -> CanvasSize? {
        guard let route = routes[outputID] else { return nil }
        let screen = NSScreen.screens.first { Self.screenID($0) == route }
            ?? (destinations.first { $0.fullScreenID == route } != nil ? operatorScreen : nil)
        guard let screen, let display = Self.displayID(screen) else { return nil }
        let mode = CGDisplayCopyDisplayMode(display)
        let width = Double(mode?.pixelWidth ?? Int(screen.frame.width * screen.backingScaleFactor))
        let height = Double(mode?.pixelHeight ?? Int(screen.frame.height * screen.backingScaleFactor))
        return CanvasSize(width: width, height: height).clamped()
    }

    func isOnScreen(_ outputID: String) -> Bool { routes[outputID].map { $0 != "preview" } ?? false }

    var operatorScreenID: String? { operatorScreen.flatMap(Self.screenID) }

    /// The output filling the screen the Screens window is on.
    var operatorCoverID: String? {
        guard let screen = operatorScreenID else { return nil }
        return routes.first { $0.value == screen }?.key
    }

    private var operatorScreen: NSScreen? {
        let window = OperatorInterface.activeWindow ?? OperatorInterface.windows.allObjects.first
        return window?.screen ?? NSScreen.screens.first
    }

    @objc private func operatorWindowChangedScreen(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, OperatorInterface.windows.contains(window) else { return }
        updateOperatorCover()
        objectWillChange.send()
    }

    @objc private func closeWindowsOnQuit() {
        for id in Array(windows.keys) { close(id) }
    }
    @objc private func screenConfigurationChanged() {
        let screens = NSScreen.screens
        for (id, target) in routes where target != "preview" {
            if let screen = screens.first(where: { Self.screenID($0) == target }) {
                windows[id]?.setFrame(screen.frame, display: true)
            } else {
                close(id)
            }
        }
        updateOperatorCover()
        objectWillChange.send()
    }

    /// Gives the audience window over the operator's screen its way back, and keeps the pointer off the others.
    private func updateOperatorCover() {
        let covered = operatorCoverID
        for (id, window) in windows { (window as? AudienceWindow)?.setExit(id == covered ? { [weak self] in self?.close(id) } : nil) }
        // The pointer stays on a covered operator screen, because moving it is how the operator finds the X.
        pointerGuard.update(audienceScreenIDs: Set(routes.filter { $0.key != covered && $0.value != "preview" }.values))
    }
    #endif
}

#if os(macOS)
extension OutputRouter: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let id = windows.first(where: { $0.value === window })?.key else { return }
        windows.removeValue(forKey: id)
        routes.removeValue(forKey: id)
        updateOperatorCover()
    }
}
#endif

struct OutputWindowButton: View {
    let outputID: String
    @ObservedObject var store: StudioStore
    @ObservedObject private var router = OutputRouter.shared

    var body: some View {
        Menu {
            ForEach(router.destinations) { destination in
                if let fullScreenID = destination.fullScreenID {
                    Menu {
                        routeButton("Open window", id: destination.id)
                        routeButton("Fill this screen", id: fullScreenID)
                    } label: {
                        routeLabel(destination.name, active: destination.contains(route: router.routes[outputID]))
                    }
                } else {
                    routeButton(destination.name, id: destination.id)
                }
            }
            if router.routes[outputID] != nil {
                Divider()
                Button("Close audience window") { perform("close_output", ["output_id": outputID]) }
            }
        } label: { Image(systemName: "rectangle.on.rectangle") }
        .macMenuStyle()
        .fixedSize()
        .accessibilityLabel("Open audience window")
        .help("Choose where to show this output")

    }

    private func routeButton(_ title: String, id: String) -> some View {
        Button { perform("open_output", ["output_id": outputID, "destination_id": id]) } label: {
            routeLabel(title, active: router.routes[outputID] == id)
        }
    }

    @ViewBuilder private func routeLabel(_ title: String, active: Bool) -> some View {
        if active { Label(title, systemImage: "checkmark") }
        else { Text(title) }
    }

    private func perform(_ name: String, _ args: [String: Any]) {
        do { _ = try store.perform(name, args) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}
