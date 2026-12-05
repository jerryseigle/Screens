import Combine
import Foundation
#if os(macOS)
import AppKit
import CoreGraphics
#endif

/// A display connected to a computer in the church's cloud setup, remembered even while that computer is off.
struct ChurchDisplay: Identifiable, Equatable, Codable {
    /// Computer ID / display key.
    var id: String
    var key: String
    var name: String
    var systemName: String
    var width: Int
    var height: Int
    var connected: Bool
}

/// A computer in the church's cloud setup and the displays it has reported.
struct ChurchComputer: Identifiable, Equatable, Codable {
    var id: String
    var name: String
    var displays: [ChurchDisplay]
}

/// Remembers the displays at church so outputs can be assigned to them from anywhere. Each computer reports the
/// displays connected to it; the list belongs to the church's cloud setup and every workspace shares it. Which
/// output goes on which display is part of each workspace. When this computer has an assigned display, Screens
/// puts the output on it at launch and whenever the display connects.
@MainActor
final class ChurchDisplays: ObservableObject {
    static let shared = ChurchDisplays()
    private static let cacheKey = "screens.cloud.computers"

    @Published private(set) var computers: [ChurchComputer] = []
    private weak var store: StudioStore?
    private var assignments: AnyCancellable?
    private var placed: [String: String] = [:]

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey), let saved = try? JSONDecoder().decode([ChurchComputer].self, from: data) {
            computers = saved
        }
    }

    var displays: [ChurchDisplay] { computers.flatMap(\.displays) }
    func display(_ id: String?) -> ChurchDisplay? { displays.first { $0.id == id } }
    func computer(for displayID: String?) -> ChurchComputer? { computers.first { $0.displays.contains { $0.id == displayID } } }

    /// What the Display panel shows under an output assigned to a display on another computer, or nil.
    func elsewhereLabel(for output: StudioOutput) -> String? {
        guard let id = output.churchDisplay else { return nil }
        let computerID = String(id.split(separator: "/").first ?? "")
        guard computerID != ScreensCloud.shared.settings.computerID else { return nil }
        let name = display(id)?.name ?? "A church display"
        let computer = computer(for: id)?.name ?? "another computer"
        return "\(name) on \(computer). Not connected here."
    }

    func start(store: StudioStore) {
        self.store = store
        assignments = store.sessionChanges
            .map { $0.outputs.map { "\($0.id)=\($0.churchDisplay ?? "")" } }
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
    #endif

    /// Tells the cloud setup which displays are connected here, then refreshes the list of every computer's displays.
    func report() {
        let cloud = ScreensCloud.shared
        guard cloud.isJoined else { return }
        #if os(macOS)
        let displays = Self.localDisplays().map { ["key": $0.key, "system_name": $0.screen.localizedName, "width": $0.width, "height": $0.height] as JSONRecord }
        Task {
            _ = try? await cloud.call("PUT", "/api/computers/\(cloud.settings.computerID)", body: ["name": cloud.settings.computerName, "displays": displays])
            try? await refresh()
        }
        #endif
    }

    func refresh() async throws {
        let list = try await ScreensCloud.shared.call("GET", "/api/computers") as? [JSONRecord] ?? []
        computers = list.compactMap { entry in
            guard let id = entry["id"] as? String else { return nil }
            let displays = (entry["displays"] as? [JSONRecord] ?? []).compactMap { display -> ChurchDisplay? in
                guard let key = display["key"] as? String else { return nil }
                return ChurchDisplay(id: "\(id)/\(key)", key: key, name: display["name"] as? String ?? key,
                                     systemName: display["system_name"] as? String ?? "", width: (display["width"] as? NSNumber)?.intValue ?? 0,
                                     height: (display["height"] as? NSNumber)?.intValue ?? 0, connected: display["connected"] as? Bool ?? false)
            }
            return ChurchComputer(id: id, name: entry["name"] as? String ?? "Computer", displays: displays)
        }
        if let data = try? JSONEncoder().encode(computers) { UserDefaults.standard.set(data, forKey: Self.cacheKey) }
    }

    /// Forgets the church's computers and displays when this computer leaves the cloud setup.
    func forgetAll() {
        computers = []
        UserDefaults.standard.removeObject(forKey: Self.cacheKey)
    }

    func rename(displayID: String, name: String) async throws {
        try StudioValidation.name(name, "Display name")
        let parts = displayID.split(separator: "/").map(String.init)
        guard parts.count == 2 else { throw StudioError("Use a church display ID from list_church_displays.") }
        _ = try await ScreensCloud.shared.call("PATCH", "/api/computers/\(parts[0])/displays/\(parts[1])", body: ["name": name])
        try await refresh()
    }

    func forget(displayID: String) async throws {
        let parts = displayID.split(separator: "/").map(String.init)
        guard parts.count == 2 else { throw StudioError("Use a church display ID from list_church_displays.") }
        _ = try await ScreensCloud.shared.call("DELETE", "/api/computers/\(parts[0])/displays/\(parts[1])")
        try await refresh()
    }

    func rename(computerID: String, name: String) async throws {
        try StudioValidation.name(name, "Computer name")
        if computerID == ScreensCloud.shared.settings.computerID { try await ScreensCloud.shared.renameComputer(name) }
        else { _ = try await ScreensCloud.shared.call("PATCH", "/api/computers/\(computerID)", body: ["name": name]) }
        try await refresh()
    }

    func remove(computerID: String) async throws {
        _ = try await ScreensCloud.shared.call("DELETE", "/api/computers/\(computerID)")
        try await refresh()
    }

    // MARK: Putting outputs on their displays

    /// Opens each output assigned to a display connected here on that display, once per launch or connection, so an
    /// operator who closes an output is not fought. The screen with the Screens window is left alone.
    func placeAssignedOutputs() {
        #if os(macOS)
        guard let store else { return }
        let computerID = ScreensCloud.shared.settings.computerID
        let local = Self.localDisplays()
        let operatorScreen = OperatorInterface.activeWindow?.screen ?? NSApp.mainWindow?.screen
        for output in store.outputs {
            guard let assignment = output.churchDisplay, placed[output.id] != assignment else { continue }
            let parts = assignment.split(separator: "/").map(String.init)
            guard parts.count == 2, parts[0] == computerID, let match = local.first(where: { $0.key == parts[1] }),
                  match.screen != operatorScreen, let destination = OutputRouter.screenID(match.screen) else { continue }
            placed[output.id] = assignment
            if OutputRouter.shared.routes[output.id] == destination { continue }
            _ = try? store.perform("open_output", ["output_id": output.id, "destination_id": destination])
        }
        #endif
    }

    func record(_ display: ChurchDisplay, computer: ChurchComputer) -> JSONRecord {
        let outputs = store?.outputs.filter { $0.churchDisplay == display.id }.map(\.id) ?? []
        return ["church_display_id": display.id, "name": display.name, "system_name": display.systemName, "width": display.width,
                "height": display.height, "connected": display.connected, "computer_id": computer.id, "computer_name": computer.name,
                "this_computer": computer.id == ScreensCloud.shared.settings.computerID, "output_ids": outputs]
    }
}
