import SwiftUI
import Combine
#if os(macOS)
import AppKit

private final class AudienceWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
#else
import UIKit
#endif

struct OutputDestination: Identifiable {
    let id: String
    let name: String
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
    #else
    private var externalWindows: [String: UIWindow] = [:]
    #endif

    var destinations: [OutputDestination] {
        var result = [OutputDestination(id: "preview", name: "Preview window")]
        #if os(macOS)
        result += NSScreen.screens.compactMap { screen in
            guard let id = Self.screenID(screen) else { return nil }
            return OutputDestination(id: id, name: screen.localizedName)
        }
        #else
        result += externalWindows.keys.sorted().enumerated().map { index, key in
            OutputDestination(id: key, name: "External display \(index + 1)")
        }
        #endif
        return result
    }

    func registerCommands(in store: StudioStore) {
        let outputID = CommandField("output_id", "string", "Configured output ID returned by list_outputs.")
        let destinationID = CommandField("destination_id", "string", "Destination ID returned by list_output_destinations.")
        let route = CommandField.structure([outputID, destinationID])
        let dest = CommandField.structure([CommandField("id", "string", "Session destination ID."), CommandField("name", "string", "Display name.")])
        store.registerNativeTool(name: "list_output_destinations",
                                 description: "List physical audience destinations, the local preview, and each open output's destination.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                                    CommandField("destinations", "array", "Displays and preview windows.", items: dest),
                                    CommandField("routes", schema: ["type": "object", "description": "Open output IDs mapped to their destination IDs.", "additionalProperties": ["type": "string"]])
                                 ]), readOnly: true) { [self] _ in
            ["destinations": destinations.map { ["id": $0.id, "name": $0.name] }, "routes": routes]
        }
        store.registerNativeTool(name: "open_output",
                                 description: "Show a configured output on a physical screen or in the operator preview. A physical destination shows one output at a time.",
                                 inputs: route, outputSchema: route) { [weak store, self] args in
            guard let store, let id = args["output_id"] as? String,
                  let target = args["destination_id"] as? String,
                  let output = store.outputs.first(where: { $0.id == id }),
                  destinations.contains(where: { $0.id == target }) else {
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
                for id in self.routes.keys.filter({ id in !store.outputs.contains { $0.id == id } }) {
                    self.close(id)
                }
            }
        }
        #if os(macOS)
        NotificationCenter.default.addObserver(self, selector: #selector(screenConfigurationChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        #endif
    }

    private func present(_ output: StudioOutput, at target: String, store: StudioStore) throws {
        let id = output.id
        if target != "preview" {
            for other in routes.keys.filter({ $0 != id && routes[$0] == target }) { close(other) }
        }
        if routes[id] != nil { close(id) }
        #if os(macOS)
        let window: NSWindow
        let host = NSHostingController(rootView: AudienceView(store: store, outputID: id))
        if target == "preview" {
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 864, height: 486),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            window.contentViewController = host
            window.contentAspectRatio = NSSize(width: 16, height: 9)
            window.center()
        } else {
            guard let screen = NSScreen.screens.first(where: { Self.screenID($0) == target }) else {
                throw StudioError("That display has disconnected.")
            }
            let audience = AudienceWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                          backing: .buffered, defer: false, screen: screen)
            audience.hidesOnDeactivate = false
            audience.isExcludedFromWindowsMenu = true
            window = audience
            window.contentViewController = host
            window.setFrame(screen.frame, display: true)
            window.level = .mainMenu + 1
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        }
        window.backgroundColor = .black
        window.title = "Screens • " + output.name
        window.isReleasedWhenClosed = false
        window.delegate = self
        windows[id] = window
        window.orderFrontRegardless()
        #else
        if target == "preview" {
            if let old = localPreview { close(old) }
            localPreview = id
        } else if let window = externalWindows[target] {
            window.rootViewController = UIHostingController(rootView: AudienceView(store: store, outputID: id))
            window.isHidden = false
        } else {
            throw StudioError("That display has disconnected.")
        }
        #endif
        routes[id] = target
        #if os(macOS)
        updatePointerGuard()
        #endif
    }

    func close(_ id: String) {
        let target = routes.removeValue(forKey: id)
        #if os(macOS)
        if let window = windows.removeValue(forKey: id) {
            window.delegate = nil
            window.close()
        }
        updatePointerGuard()
        #else
        if target == "preview" { localPreview = nil }
        else if let target, let window = externalWindows[target] {
            window.rootViewController = UIHostingController(rootView: Color.black.ignoresSafeArea())
        }
        #endif
    }

    #if os(macOS)
    static func screenID(_ screen: NSScreen) -> String? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { "monitor-" + $0.stringValue }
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
        updatePointerGuard()
        objectWillChange.send()
    }

    private func updatePointerGuard() {
        pointerGuard.update(audienceScreenIDs: Set(routes.values.filter { $0 != "preview" }))
    }
    #else
    func attach(_ window: UIWindow, sessionID: String, store: StudioStore) {
        externalWindows[sessionID] = window
        window.rootViewController = UIHostingController(rootView: Color.black.ignoresSafeArea())
        window.isHidden = false
        if let first = store.outputs.first(where: { routes[$0.id] == nil }) {
            _ = try? store.perform("open_output", ["output_id": first.id, "destination_id": sessionID])
        }
        objectWillChange.send()
    }

    func detach(sessionID: String) {
        for id in routes.keys.filter({ routes[$0] == sessionID }) { close(id) }
        externalWindows.removeValue(forKey: sessionID)
        objectWillChange.send()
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
        updatePointerGuard()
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
                Button {
                    perform("open_output", ["output_id": outputID, "destination_id": destination.id])
                } label: {
                    if router.routes[outputID] == destination.id {
                        Label(destination.name, systemImage: "checkmark")
                    } else {
                        Text(destination.name)
                    }
                }
            }
            if router.routes[outputID] != nil {
                Divider()
                Button("Close audience window") { perform("close_output", ["output_id": outputID]) }
            }
        } label: { Image(systemName: "rectangle.on.rectangle") }
        #if os(macOS)
        .menuStyle(.borderlessButton)
        #endif
        .fixedSize()
        .accessibilityLabel("Open audience window")
        .help("Choose where to show this output")

    }

    private func perform(_ name: String, _ args: [String: Any]) {
        do { _ = try store.perform(name, args) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}
