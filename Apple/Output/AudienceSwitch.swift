#if os(macOS)
import AppKit
#endif
import Combine

/// The Audience button at the foot of the Display panel: puts every audience display on its screen, or takes them all
/// off, while what is live stays ready. Stage screens are left alone. With no other screen connected, the audience picture
/// fills the one this Mac has until the operator comes back with the X or Escape.
@MainActor
final class AudienceSwitch {
    static let shared = AudienceSwitch()
    private static let placesKey = "screens.audience.places"

    private weak var store: StudioStore?
    /// The operator turned the audience off, so a screen that connects stays empty until they turn it on.
    private(set) var heldOff = false
    /// The screen each display was last put on, by a key that stays the same when the cable moves.
    private var places: [String: String]
    private let defaults = ScreensPreferences.current

    private init() { places = defaults.dictionary(forKey: Self.placesKey) as? [String: String] ?? [:] }

    func register(in store: StudioStore, router: OutputRouter) {
        self.store = store
        store.registerNativeTool(
            name: "set_audience_screens",
            description: "Turn the audience screens on or off, as the Audience button at the foot of the Display panel does. On puts each audience display on its screen: the one chosen in Settings › Displays or the last one it was on, else the first other screen connected. With only one screen, the selected display fills it over the operator's window until the X or Escape (close_main_display_output). Off takes every audience display off its screen and keeps what is live ready. Stage screens don't change. Read whether it is on with list_output_destinations.",
            inputs: CommandField.structure([CommandField("on", "boolean", "true to show the audience screens, false to hide them.")]),
            outputSchema: CommandField.structure([CommandField("on", "boolean", "The audience can see at least one display on a screen."),
                                                  CommandField("output_ids", "array", "Displays on their screens, or just taken off them.", items: ["type": "string"])])
        ) { [weak self, weak store, weak router] args in
            guard let self, let store, let router, let on = args["on"] as? Bool else { throw StudioError("Say whether the audience screens are on.") }
            let changed = on ? try turnOn(store, router) : turnOff(store, router)
            return ["on": !showing(store, router).isEmpty, "output_ids": changed]
        }
    }

    /// The audience displays that are on a screen now.
    func showing(_ store: StudioStore, _ router: OutputRouter) -> [String] {
        store.ownOutputs.filter { !$0.isStageScreen && router.isOnScreen($0.id) }.map(\.id)
    }

    private func turnOff(_ store: StudioStore, _ router: OutputRouter) -> [String] {
        let shown = showing(store, router)
        heldOff = true
        for id in shown { router.close(id) }
        return shown
    }

    private func turnOn(_ store: StudioStore, _ router: OutputRouter) throws -> [String] {
        #if os(macOS)
        let screens = KnownScreens.localDisplays().compactMap { display in OutputRouter.screenID(display.screen).map { (key: display.key, id: $0) } }
        #else
        let screens = KnownScreens.localDisplays().map { (key: $0.key, id: $0.id) }
        #endif
        let audience = store.outputs.filter { !$0.isStageScreen }
        guard !audience.isEmpty else { throw StudioError("Every display here is a stage screen. Add a display for the audience first.") }
        let computer = CloudAccount.shared.settings.computerID
        let stage = store.ownOutputs.filter { $0.isStageScreen }.compactMap { router.routes[$0.id] }
        let plan = Self.plan(displays: audience.map { output in
            let parts = output.assignedScreen?.split(separator: "/").map(String.init) ?? []
            return Display(id: output.id, chosen: parts.count == 2 && parts[0] == computer ? parts[1] : nil, last: places[output.id])
        }, selected: store.selectedOutput?.id, screens: screens, operatorScreen: router.operatorScreenID, taken: Set(stage))
        guard !plan.isEmpty else { throw StudioError("No screen is free for the audience. Connect one, or take the stage screen off one in Settings › Displays.") }
        heldOff = false
        for (id, screen) in plan where router.routes[id] != screen {
            _ = try store.perform("open_output", ["output_id": id, "destination_id": screen])
        }
        return plan.map(\.0)
    }

    struct Display {
        let id: String
        /// The key of the screen chosen for it in Settings › Displays, when that screen is on this Mac.
        var chosen: String?
        var last: String?
    }

    /// Which display goes on which screen. A screen chosen in Settings is always used, even the operator's. The last screen
    /// a display was on comes next. When neither is connected, the selected display takes the first free screen, and the
    /// operator's own only when there is no other.
    static func plan(displays: [Display], selected: String?, screens: [(key: String, id: String)], operatorScreen: String?, taken: Set<String>) -> [(String, String)] {
        // The selected display goes first, so it wins a screen two displays share.
        let ordered = displays.filter { $0.id == selected } + displays.filter { $0.id != selected }
        var free = screens.filter { !taken.contains($0.id) }
        var result: [(String, String)] = []
        for wanted in [\Display.chosen, \Display.last] {
            for display in ordered where !result.contains(where: { $0.0 == display.id }) {
                guard let key = display[keyPath: wanted], let index = free.firstIndex(where: { $0.key == key }) else { continue }
                if wanted == \Display.last, free[index].id == operatorScreen { continue }
                result.append((display.id, free.remove(at: index).id))
            }
        }
        if result.isEmpty, let display = ordered.first, let screen = free.first(where: { $0.id != operatorScreen }) ?? free.first {
            result.append((display.id, screen.id))
        }
        return result
    }

    // MARK: What the router tells it

    /// A display went on a screen: it returns there the next time the audience is turned on.
    func placed(_ outputID: String, on screenID: String) {
        if store?.ownOutputs.first(where: { $0.id == outputID })?.isStageScreen == false { heldOff = false }
        #if os(macOS)
        guard let key = KnownScreens.localDisplays().first(where: { OutputRouter.screenID($0.screen) == screenID })?.key else { return }
        #else
        guard let key = KnownScreens.localDisplays().first(where: { $0.id == screenID })?.key else { return }
        #endif
        for other in places.keys where other != outputID && places[other] == key { places[other] = nil }
        places[outputID] = key
        defaults.set(places, forKey: Self.placesKey)
    }

    /// The operator disconnected a display from its screen, so turning the audience on leaves it off.
    func forget(_ outputID: String) {
        places[outputID] = nil
        defaults.set(places, forKey: Self.placesKey)
    }
}
