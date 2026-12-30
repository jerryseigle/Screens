import SwiftUI

/// The small device remote, the iPhone's own layout of the operator's window: five tabs, with the service, the displays and Settings opening as
/// pages over them. It is another way to reach the same app, so the tab follows the workspace the operator is in and
/// every button runs the command the Mac's and iPad's do. Only the page on top is state of its own.
@MainActor
final class PhoneLayout: ObservableObject {
    static let shared = PhoneLayout()

    /// Chosen by the kind of device, never the window's size, so an iPad always keeps the full layout.
    static var isPhone: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

    /// One slide across, big enough to read and to tap, and more side by side wherever each still has that room.
    /// Sideways the screen is too short for one, so two fit.
    static func slideColumns(wide: Bool) -> [GridItem] {
        wide ? Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 2)
             : [GridItem(.adaptive(minimum: 300), spacing: 12, alignment: .top)]
    }

    enum Tab: String, CaseIterable, Identifiable {
        case slides, bible, media, controls, live
        var id: Self { self }
        var title: String { rawValue.capitalized }
        var symbol: String {
            switch self {
            case .slides: "rectangle.on.rectangle"
            case .bible: "book"
            case .media: "photo.on.rectangle"
            case .controls: "slider.horizontal.3"
            case .live: "antenna.radiowaves.left.and.right"
            }
        }
    }

    /// iPhone has one window, so what opens as a window on Mac and iPad opens as a page here.
    enum Sheet: String, CaseIterable, Identifiable {
        case service, displays, clear, controlsOrder = "controls_order", settings, streamChat = "stream_chat", askAI = "ask_ai", about
        var id: Self { self }

        #if os(iOS)
        /// The page that stands in for a window of the Mac and iPad.
        init?(window: String) {
            switch window {
            case "settings": self = .settings
            case "stream-chat": self = .streamChat
            case AboutWindow.windowID: self = .about
            default: return nil
            }
        }
        #endif
    }

    @Published private(set) var sheet: Sheet?

    /// The kinds of control in the Controls tab: everything the Controls drawer runs, and Looks.
    enum ControlSection: String, CaseIterable, Identifiable {
        case macros, timers, messages, stage, overlays, music, video, looks, director
        var id: Self { self }
        /// Its tab in the Controls drawer, or nil for Looks and Director.
        var tab: ShowWorkspace.Tab? { ShowWorkspace.Tab(rawValue: rawValue) }
        var title: String { rawValue.capitalized }
        var symbol: String { tab?.symbol ?? (self == .looks ? "rectangle.3.group" : "waveform.and.mic") }

        /// The names given, in order, then any left out in their usual order, so none is ever lost.
        static func ordered(_ names: [String]) -> [ControlSection] {
            var result: [ControlSection] = []
            for section in names.compactMap(ControlSection.init) + allCases where !result.contains(section) { result.append(section) }
            return result
        }
    }

    /// The order of the icons in the Controls tab, kept on this iPhone.
    @Published private(set) var controlsOrder = ControlSection.ordered(ScreensPreferences.current.stringArray(forKey: orderKey) ?? [])
    private static let orderKey = "studio.phone.controls-order"
    /// The icons there are. Director has none while it isn't on screen.
    var shownControls: [ControlSection] { controlsOrder.filter { $0 != .director || DirectorSetup.isOnScreen } }

    /// Looks or Director is chosen in Controls. They aren't among the Controls drawer's tabs, which hold every other choice.
    @Published private(set) var beyondTabs: ControlSection?

    /// The kind of control showing in the Controls tab, which stays where the operator left it.
    var control: ControlSection { beyondTabs ?? ControlSection(rawValue: ShowWorkspace.shared.tab.rawValue) ?? .macros }

    /// Something opened one kind of control in the Controls drawer, such as a command.
    func showControl() {
        beyondTabs = nil
        DeskNavigation.shared.closeMedia()
    }

    /// Whether the display is shown at the top of every tab. Kept on this iPhone, and changed in Settings › Remote Control.
    @Published private(set) var showsDisplay = ScreensPreferences.current.object(forKey: displayKey) as? Bool ?? true
    private static let displayKey = "studio.phone.show-display"

    /// The tab the open workspace is in, or nil on a page that has no tab, such as Looks.
    var tab: Tab? {
        let navigation = DeskNavigation.shared
        guard navigation.form == nil, navigation.composer == nil else { return nil }
        switch navigation.destination {
        case .run: return navigation.mediaOpen ? .media : ShowWorkspace.shared.drawerOpen ? .controls : .slides
        case .bible: return .bible
        case .broadcast: return .live
        default: return nil
        }
    }

    func show(_ next: Sheet?) {
        guard sheet != next else { return }
        let last = sheet
        sheet = next
        // However its page closes, Ask AI stops listening.
        if last == .askAI { AskAI.shared.closed() }
    }
    func close(_ old: Sheet) { if sheet == old { sheet = nil } }

    func register(in store: StudioStore) {
        let tabs = Tab.allCases.map(\.rawValue), sheets = Sheet.allCases.map(\.rawValue), sections = ControlSection.allCases.map(\.rawValue)
        let state = CommandField.structure([
            CommandField("in_use", "boolean", "This device is an iPhone, so Screens shows this layout. Mac and iPad show the full one."),
            CommandField("tab", "string", "The tab showing. Omitted on a page without a tab, such as Looks.", required: false, choices: tabs),
            CommandField("sheet", "string", "The page open over the tabs, or none.", choices: ["none"] + sheets),
            CommandField("control", "string", "The kind of control the Controls tab shows.", choices: sections),
            CommandField("controls_order", "array", "The icons of the Controls tab from left to right. Those with nothing set up come last.", items: ["type": "string", "enum": sections]),
            CommandField("show_display", "boolean", "Whether the display is shown at the top of every tab.")
        ])
        let snapshot = { [self] () -> JSONRecord in
            var result: JSONRecord = ["in_use": Self.isPhone, "sheet": sheet?.rawValue ?? "none", "control": control.rawValue,
                                      "controls_order": controlsOrder.map(\.rawValue), "show_display": showsDisplay]
            if Self.isPhone, let tab { result["tab"] = tab.rawValue }
            return result
        }
        store.registerNativeTool(name: "get_phone_layout", description: "Read the iPhone layout: whether this device uses it, the tab showing and the page open over it.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { _ in snapshot() }
        store.registerNativeTool(name: "open_phone_tab", description: "Open a tab of the iPhone layout: slides, bible, media (the service's media and folders, as get_media_browser lists them), controls (macros, timers, messages, the stage message, overlays, music, video inputs and Looks, one at a time; open_phone_control chooses which) or live (streaming and recording). On Mac and iPad use open_workspace_view.",
                                 inputs: CommandField.structure([CommandField("tab", "string", "Tab to show.", choices: tabs)]), outputSchema: state) { [weak store] args in
            guard Self.isPhone else { throw StudioError("Only iPhone has these tabs. Use open_workspace_view here.") }
            guard let store, let tab = Tab(rawValue: args["tab"] as? String ?? "") else { throw StudioError("Choose a tab.") }
            let view: DeskDestination = switch tab {
            case .slides, .media, .controls: .run
            case .bible: .bible
            case .live: .broadcast
            }
            try store.perform("open_workspace_view", ["view": view.rawValue])
            if view == .run {
                try store.perform("show_media_browser", ["visible": tab == .media])
                let beyond = self.beyondTabs
                if tab != .media { try store.perform("show_controls_drawer", ["visible": tab == .controls]) }
                self.beyondTabs = beyond
            }
            return snapshot()
        }
        store.registerNativeTool(name: "set_phone_display_visible", description: "Show the display at the top of every tab of the iPhone layout, or hide it for more room. This is Show display on remote in Settings › Remote Control on an iPhone. What is live doesn't change.",
                                 inputs: CommandField.structure([CommandField("visible", "boolean", "Whether to show the display.")]), outputSchema: state) { [self] args in
            guard Self.isPhone else { throw StudioError("Only iPhone has this layout.") }
            guard let visible = args["visible"] as? Bool else { throw StudioError("Choose whether to show the display.") }
            ScreensPreferences.current.set(visible, forKey: Self.displayKey)
            showsDisplay = visible
            return snapshot()
        }
        store.registerNativeTool(name: "open_phone_control", description: "Show one kind of control in the Controls tab of the iPhone layout, as tapping its icon there does. On Mac and iPad use show_controls_drawer, or open_workspace_view for Looks.",
                                 inputs: CommandField.structure([CommandField("control", "string", "What to show.", choices: sections)]), outputSchema: state) { [weak store] args in
            guard Self.isPhone else { throw StudioError("Only iPhone has this layout. Use show_controls_drawer here.") }
            guard let store, let kind = ControlSection(rawValue: args["control"] as? String ?? "") else { throw StudioError("Choose a kind of control.") }
            try store.perform("open_phone_tab", ["tab": Tab.controls.rawValue])
            if let tab = kind.tab { try store.perform("show_controls_drawer", ["visible": true, "tab": tab.rawValue]) }
            self.beyondTabs = [.looks, .director].contains(kind) ? kind : nil
            return snapshot()
        }
        store.registerNativeTool(name: "set_phone_controls_order", description: "Choose the order of the icons in the Controls tab of the iPhone layout, as dragging them under Order does. Those left out follow in their usual order, so an empty list goes back to the usual order.",
                                 inputs: CommandField.structure([CommandField("order", "array", "Kinds of control from left to right.", items: ["type": "string", "enum": sections])]), outputSchema: state) { [self] args in
            guard Self.isPhone else { throw StudioError("Only iPhone has this layout.") }
            guard let names = args["order"] as? [String] else { throw StudioError("Choose the order of the controls.") }
            controlsOrder = ControlSection.ordered(names)
            ScreensPreferences.current.set(controlsOrder.map(\.rawValue), forKey: Self.orderKey)
            return snapshot()
        }
        store.registerNativeTool(name: "show_phone_sheet", description: "Open a page over the iPhone layout, or close it with none: service (the service order and the other services), displays (every display, Send to and the computer being run), clear (the pop-up that clears the selected display's layers), controls_order (where the icons of the Controls tab are dragged into order), settings, stream_chat, ask_ai or about. On Mac and iPad these are panels and windows with commands of their own.",
                                 inputs: CommandField.structure([CommandField("sheet", "string", "Page to open, or none.", choices: ["none"] + sheets)]), outputSchema: state) { [self, weak store] args in
            guard Self.isPhone else { throw StudioError("Only iPhone has these pages.") }
            let next = Sheet(rawValue: args["sheet"] as? String ?? "")
            // Settings chooses its page, and Show mode can keep it closed.
            if next == .settings, sheet != .settings { try store?.perform("open_settings") } else { show(next) }
            return snapshot()
        }
    }
}

/// A setting's name and its control: side by side when the control is small enough to leave the name room, as a switch
/// is, and otherwise the control under the name with the whole width of the iPhone.
struct PhoneRowLayout: Layout {
    private let gap: CGFloat = 12, line: CGFloat = 8

    private func measure(_ width: CGFloat, _ parts: Subviews) -> (beside: Bool, name: CGSize, control: CGSize) {
        let ideal = parts[1].sizeThatFits(.unspecified)
        let beside = ideal.width <= width * 0.42
        let name = parts[0].sizeThatFits(ProposedViewSize(width: beside ? width - ideal.width - gap : width, height: nil))
        return (beside, name, beside ? ideal : parts[1].sizeThatFits(ProposedViewSize(width: width, height: nil)))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 320
        let row = measure(width, subviews)
        return CGSize(width: width, height: row.beside ? max(row.name.height, row.control.height)
                                                       : row.name.height + (row.control.height > 0 ? line + row.control.height : 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let row = measure(bounds.width, subviews)
        if row.beside {
            subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(row.name))
            subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: ProposedViewSize(row.control))
        } else {
            subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(row.name))
            subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + row.name.height + line), proposal: ProposedViewSize(width: bounds.width, height: row.control.height))
        }
    }
}

/// Gives a sheet the size the Mac shows it at, and an iPhone's whole width.
extension View {
    @ViewBuilder func deskSheetSize(width: CGFloat, height: CGFloat) -> some View {
        if PhoneLayout.isPhone { frame(maxWidth: .infinity, maxHeight: .infinity) } else { frame(width: width, height: height) }
    }
}
