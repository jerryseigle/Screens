import Combine
import Foundation
#if os(macOS)
import AppKit
import CoreGraphics
#else
import UIKit
#endif

/// A display connected to a signed-in computer, remembered even while that computer is off.
struct KnownScreen: Identifiable, Equatable, Codable {
    /// Computer ID / display key.
    var id: String
    var key: String
    var name: String
    var systemName: String
    var width: Int
    var height: Int
    var connected: Bool
}

/// A signed-in computer and the displays it has reported.
struct KnownComputer: Identifiable, Equatable, Codable {
    var id: String
    var name: String
    /// Who is signed in there.
    var person: String?
    var displays: [KnownScreen]
}

/// Remembers the screens on every computer signed in to the church's Screens Cloud account, wherever it is, so outputs can
/// be assigned to them from anywhere. Each computer reports the displays connected to it, and every workspace shares the
/// list. Which output goes on which display is part of each workspace. When this computer has an assigned display, Screens
/// puts the output on it at launch and whenever the display connects.
@MainActor
final class KnownScreens: ObservableObject {
    static let shared = KnownScreens()
    private static let cacheKey = "screens.cloud.computers"

    @Published private(set) var computers: [KnownComputer] = [] {
        didSet { ComputerSetups.known = computers.map { .init(id: $0.id, name: $0.name) } }
    }
    private weak var store: StudioStore?
    private var assignments: AnyCancellable?
    private var placed: [String: String] = [:]

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey), let saved = try? JSONDecoder().decode([KnownComputer].self, from: data) {
            computers = saved
            ComputerSetups.known = saved.map { .init(id: $0.id, name: $0.name) }
        }
    }

    var displays: [KnownScreen] { computers.flatMap(\.displays) }
    func display(_ id: String?) -> KnownScreen? { displays.first { $0.id == id } }
    func computer(for displayID: String?) -> KnownComputer? { computers.first { $0.displays.contains { $0.id == displayID } } }

    /// The screen is connected to this computer now.
    static func isConnectedHere(_ id: String) -> Bool {
        #if os(macOS)
        id.split(separator: "/").last.map { key in localDisplays().contains { $0.key == key } } ?? false
        #else
        id.split(separator: "/").last.map { key in localDisplays().contains { $0.key == key } } ?? false
        #endif
    }

    func start(store: StudioStore) {
        self.store = store
        assignments = store.sessionChanges
            .map { $0.outputs.map { "\($0.id)=\($0.assignedScreen ?? "")" } }
            .removeDuplicates()
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.placeAssignedOutputs() }
        #if os(macOS)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.placed = [:]
                self?.report()
                self?.placeAssignedOutputs()
            }
        }
        #else
        NotificationCenter.default.addObserver(forName: AudienceScreens.changed, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.placed = [:]
                self?.report()
                self?.placeAssignedOutputs()
            }
        }
        #endif
        report()
    }

    // MARK: This computer's displays

    #if os(macOS)
    /// A key for each connected display that stays the same across restarts and cable changes: its maker, model
    /// and serial number. Identical displays without serial numbers are told apart by their left-to-right order.
    static func localDisplays() -> [(key: String, screen: NSScreen, width: Int, height: Int)] {
        var seen: [String: Int] = [:]
        return NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let id = CGDirectDisplayID(number.uint32Value)
            var key = "v\(CGDisplayVendorNumber(id))-m\(CGDisplayModelNumber(id))-s\(CGDisplaySerialNumber(id))"
            let count = seen[key, default: 0]
            seen[key] = count + 1
            if count > 0 { key += "-\(count + 1)" }
            let pixels = CGDisplayPixelsWide(id), rows = CGDisplayPixelsHigh(id)
            return (key, screen, pixels, rows)
        }
    }
    #else
    /// This device's own screen, then each connected display in the order it connected. A connected display is
    /// known by its number, because iPadOS tells Screens nothing else about it.
    static func localDisplays() -> [(key: String, id: String, name: String, width: Int, height: Int)] {
        var result: [(key: String, id: String, name: String, width: Int, height: Int)] = []
        if let screen = AudienceScreens.shared.operatorScreen {
            result.append((AudienceScreens.builtInKey, AudienceScreens.builtInID, "This \(UIDevice.current.model)",
                           Int(screen.nativeBounds.width), Int(screen.nativeBounds.height)))
        }
        for screen in AudienceScreens.shared.screens {
            result.append((screen.key, screen.id, screen.name, Int(screen.pixelSize.width), Int(screen.pixelSize.height)))
        }
        return result
    }
    #endif

    /// Tells the cloud which displays are connected here, then refreshes the list of every computer's displays.
    func report() {
        let account = CloudAccount.shared
        guard account.isSignedIn else { return }
        #if os(macOS)
        let displays = Self.localDisplays().map { ["key": $0.key, "system_name": $0.screen.localizedName, "width": $0.width, "height": $0.height] as JSONRecord }
        Task {
            _ = try? await account.call("PUT", "screens", body: ["displays": displays])
            try? await refresh()
        }
        #else
        let displays = Self.localDisplays().map { ["key": $0.key, "system_name": $0.name, "width": $0.width, "height": $0.height] as JSONRecord }
        Task {
            _ = try? await account.call("PUT", "screens", body: ["displays": displays])
            try? await refresh()
        }
        #endif
    }

    func refresh() async throws {
        let list = try await CloudAccount.shared.call("GET", "computers") as? [JSONRecord] ?? []
        computers = list.compactMap { entry in
            guard let id = entry["id"] as? String else { return nil }
            let displays = (entry["displays"] as? [JSONRecord] ?? []).compactMap { display -> KnownScreen? in
                guard let key = display["key"] as? String else { return nil }
                return KnownScreen(id: "\(id)/\(key)", key: key, name: display["name"] as? String ?? key,
                                     systemName: display["system_name"] as? String ?? "", width: (display["width"] as? NSNumber)?.intValue ?? 0,
                                     height: (display["height"] as? NSNumber)?.intValue ?? 0, connected: display["connected"] as? Bool ?? false)
            }
            return KnownComputer(id: id, name: entry["name"] as? String ?? "Computer", person: entry["person"] as? String, displays: displays)
        }
        if let data = try? JSONEncoder().encode(computers) { UserDefaults.standard.set(data, forKey: Self.cacheKey) }
    }

    /// Forgets the church's computers and displays when this computer signs out.
    func forgetAll() {
        computers = []
        UserDefaults.standard.removeObject(forKey: Self.cacheKey)
    }

    func rename(displayID: String, name: String) async throws {
        try StudioValidation.name(name, "Display name")
        let parts = displayID.split(separator: "/").map(String.init)
        guard parts.count == 2 else { throw StudioError("Use a screen ID from list_screens.") }
        _ = try await CloudAccount.shared.call("PATCH", "computers/\(parts[0])/screens/\(parts[1])", body: ["name": name])
        try await refresh()
    }

    func forget(displayID: String) async throws {
        let parts = displayID.split(separator: "/").map(String.init)
        guard parts.count == 2 else { throw StudioError("Use a screen ID from list_screens.") }
        _ = try await CloudAccount.shared.call("DELETE", "computers/\(parts[0])/screens/\(parts[1])")
        try await refresh()
    }

    func rename(computerID: String, name: String) async throws {
        try StudioValidation.name(name, "Computer name")
        if computerID == CloudAccount.shared.settings.computerID { try await CloudAccount.shared.renameComputer(name) }
        else { _ = try await CloudAccount.shared.call("PATCH", "computers/\(computerID)", body: ["name": name]) }
        try await refresh()
    }

    func remove(computerID: String) async throws {
        _ = try await CloudAccount.shared.call("DELETE", "computers/\(computerID)")
        try await refresh()
    }

    // MARK: Putting outputs on their displays

    /// Opens each output assigned to a display connected here on that display, once per launch or connection, so an
    /// operator who closes an output is not fought. The screen with the Screens window is left alone.
    func placeAssignedOutputs() {
        #if os(macOS)
        guard let store else { return }
        let computerID = CloudAccount.shared.settings.computerID
        let local = Self.localDisplays()
        let operatorScreen = OperatorInterface.activeWindow?.screen ?? NSApp.mainWindow?.screen
        for output in store.ownOutputs {
            guard let assignment = output.assignedScreen, placed[output.id] != assignment else { continue }
            // The operator turned the audience off. Turning it on puts each display on its screen.
            if AudienceSwitch.shared.heldOff, !output.isStageScreen { continue }
            let parts = assignment.split(separator: "/").map(String.init)
            guard parts.count == 2, parts[0] == computerID, let match = local.first(where: { $0.key == parts[1] }),
                  match.screen != operatorScreen, let destination = OutputRouter.screenID(match.screen) else { continue }
            placed[output.id] = assignment
            if OutputRouter.shared.routes[output.id] == destination { continue }
            _ = try? store.perform("open_output", ["output_id": output.id, "destination_id": destination])
        }
        #else
        guard let store else { return }
        let computerID = CloudAccount.shared.settings.computerID
        let local = Self.localDisplays()
        for output in store.ownOutputs {
            guard let assignment = output.assignedScreen, placed[output.id] != assignment else { continue }
            if AudienceSwitch.shared.heldOff, !output.isStageScreen { continue }
            let parts = assignment.split(separator: "/").map(String.init)
            // The device's own screen holds the operator's window, so it is never covered by itself.
            guard parts.count == 2, parts[0] == computerID, let match = local.first(where: { $0.key == parts[1] }),
                  match.id != AudienceScreens.builtInID else { continue }
            placed[output.id] = assignment
            if OutputRouter.shared.routes[output.id] == match.id { continue }
            _ = try? store.perform("open_output", ["output_id": output.id, "destination_id": match.id])
        }
        #endif
    }

    func record(_ display: KnownScreen, computer: KnownComputer) -> JSONRecord {
        let outputs = store?.ownOutputs.filter { $0.assignedScreen == display.id }.map(\.id) ?? []
        return ["screen_id": display.id, "name": display.name, "system_name": display.systemName, "width": display.width,
                "height": display.height, "connected": display.connected, "computer_id": computer.id, "computer_name": computer.name,
                "this_computer": computer.id == CloudAccount.shared.settings.computerID, "output_ids": outputs]
    }
}
