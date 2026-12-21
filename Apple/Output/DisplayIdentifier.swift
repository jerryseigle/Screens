#if os(macOS)
import AppKit
#endif
import SwiftUI

/// Identify Displays: puts a card on every screen connected to the Mac for a few seconds. Each card shows the number
/// and name of the Screens display on that screen (the same number as its card in the Display panel), whether it is
/// for the audience or the stage, and the monitor's own name and size, so the operator can tell which screen is which
/// while setting up. It opens from the Displays menu and Settings › Displays (`identify_displays`).
@MainActor
final class DisplayIdentifier: ObservableObject {
    static let shared = DisplayIdentifier()
    static let defaultSeconds = 6.0
    static let secondsRange = 2.0...60.0

    @Published private(set) var showing = false
    #if os(macOS)
    private var windows: [NSWindow] = []
    #endif
    private var hideTask: Task<Void, Never>?

    /// What one screen's card says.
    struct ScreenCard {
        let screenID: String
        let monitorName: String
        let pixelWidth: Int
        let pixelHeight: Int
        let isMainDisplay: Bool
        let isOperatorScreen: Bool
        let output: StudioOutput?
        let number: Int?

        var title: String {
            if let output { return output.name }
            return isOperatorScreen ? "Operator screen" : "Not used"
        }

        var detail: String {
            if let output { return output.isStageScreen ? "Stage screen" : "Audience display" }
            return isOperatorScreen ? "Screens is open here." : "Choose a display for it in Settings › Displays."
        }

        var monitorLine: String {
            "\(monitorName) · \(pixelWidth) × \(pixelHeight)" + (isMainDisplay ? " · Main display" : "")
        }

        var record: JSONRecord {
            var row: JSONRecord = ["screen_id": screenID, "monitor_name": monitorName, "width": pixelWidth, "height": pixelHeight,
                                   "main_display": isMainDisplay, "operator_screen": isOperatorScreen,
                                   "title": title, "detail": detail]
            row["number"] = number
            row["output_id"] = output?.id
            row["used_for"] = output.map { $0.isStageScreen ? "stage" : "audience" }
            return row
        }
    }

    #if os(iOS)
    /// One card per screen: this device's own, then each connected display.
    func cards(in store: StudioStore) -> [ScreenCard] {
        let router = OutputRouter.shared
        let outputs = MacDisplays.shared.ofThisMac(store.ownOutputs)
        return KnownScreens.localDisplays().map { screen in
            let index = outputs.firstIndex { router.routes[$0.id] == screen.id }
            let own = screen.id == AudienceScreens.builtInID
            return ScreenCard(screenID: screen.id, monitorName: screen.name, pixelWidth: screen.width, pixelHeight: screen.height,
                              isMainDisplay: own, isOperatorScreen: own,
                              output: index.map { outputs[$0] }, number: index.map { $0 + 1 })
        }
    }

    func show(in store: StudioStore, seconds: Double) {
        AudienceScreens.shared.hideIdentify()
        for card in cards(in: store) {
            if card.screenID == AudienceScreens.builtInID {
                AudienceScreens.shared.identifyCard = card
            } else if let screen = AudienceScreens.shared.screen(card.screenID) {
                let scale = min(max(screen.window.bounds.height / 1080 * screen.window.screen.scale, 0.7), 1.6)
                AudienceScreens.shared.showIdentify(IdentifyCardView(card: card, scale: scale), on: screen)
            }
        }
        showing = true
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        hideTask = nil
        AudienceScreens.shared.hideIdentify()
        showing = false
    }
    #else
    /// One card per connected screen, left to right as they are arranged in System Settings › Displays.
    func cards(in store: StudioStore) -> [ScreenCard] {
        let router = OutputRouter.shared
        let operatorID = (OperatorInterface.activeWindow ?? OperatorInterface.windows.allObjects.first)?.screen.flatMap(OutputRouter.screenID)
        let mainID = OutputRouter.destinationID(CGMainDisplayID())
        let screens = NSScreen.screens.sorted { ($0.frame.minX, -$0.frame.maxY) < ($1.frame.minX, -$1.frame.maxY) }
        let outputs = MacDisplays.shared.ofThisMac(store.ownOutputs)
        return screens.compactMap { screen in
            guard let id = OutputRouter.screenID(screen) else { return nil }
            // An output fills a screen when its route is that screen, including Fill this screen on the operator's.
            let index = outputs.firstIndex { router.routes[$0.id] == id }
            let display = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            let mode = display.flatMap { CGDisplayCopyDisplayMode($0) }
            return ScreenCard(screenID: id, monitorName: screen.localizedName,
                              pixelWidth: mode?.pixelWidth ?? Int(screen.frame.width * screen.backingScaleFactor),
                              pixelHeight: mode?.pixelHeight ?? Int(screen.frame.height * screen.backingScaleFactor),
                              isMainDisplay: id == mainID, isOperatorScreen: id == operatorID,
                              output: index.map { outputs[$0] }, number: index.map { $0 + 1 })
        }
    }

    func show(in store: StudioStore, seconds: Double) {
        closeWindows()
        for card in cards(in: store) {
            guard let screen = NSScreen.screens.first(where: { OutputRouter.screenID($0) == card.screenID }) else { continue }
            let window = IdentifyWindow(screen: screen)
            window.contentView = NSHostingView(rootView: IdentifyCardView(card: card, scale: Self.scale(for: screen)))
            window.orderFrontRegardless()
            windows.append(window)
        }
        showing = !windows.isEmpty
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        hideTask = nil
        closeWindows()
        showing = false
    }

    private func closeWindows() {
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
    }

    /// Larger screens get a larger card, so it reads from the back of the room.
    private static func scale(for screen: NSScreen) -> CGFloat {
        min(max(screen.frame.height / 1080, 0.7), 1.6)
    }
    #endif

    func register(in store: StudioStore) {
        let card = CommandField.structure([
            CommandField("screen_id", "string", "The screen, as list_output_destinations names it."),
            CommandField("monitor_name", "string", "The monitor's own name."),
            CommandField("width", "integer", "The monitor's width in pixels."),
            CommandField("height", "integer", "The monitor's height in pixels."),
            CommandField("main_display", "boolean", "Whether this is the Mac's main display, the one Escape releases."),
            CommandField("operator_screen", "boolean", "Whether the Screens operator window is on this screen."),
            CommandField("title", "string", "The card's large name: the display's name, Operator screen or Not used."),
            CommandField("detail", "string", "The line under the name."),
            CommandField("number", "integer", "The display's number, as in the Display panel, when a display is on this screen.", required: false),
            CommandField("output_id", "string", "The display on this screen.", required: false),
            CommandField("used_for", "string", "audience or stage, when a display is on this screen.", required: false, choices: ["audience", "stage"])
        ])
        let state = CommandField.structure([
            CommandField("showing", "boolean", "Whether the cards are on the screens now."),
            CommandField("seconds", "number", "How long the cards stay up.", required: false),
            CommandField("screens", "array", "One card per connected screen, left to right.", items: card)
        ])
        store.registerNativeTool(name: "identify_displays",
                                 description: "Identify Displays (Displays menu, Settings › Displays): put a card on every screen connected to this Mac with the number and name of the Screens display on it (the same number as its card in the Display panel), whether it is an audience display or a stage screen, and the monitor's name and size, so the operator can tell which screen is which. Audience screens show the card too. The cards go away by themselves after seconds, or with action hide.",
                                 inputs: CommandField.structure([
                                    CommandField("action", "string", "show (the default) or hide.", required: false, choices: ["show", "hide"]),
                                    CommandField("seconds", "number", "How long the cards stay up. Default 6.", required: false,
                                                 min: Self.secondsRange.lowerBound, max: Self.secondsRange.upperBound)
                                 ]),
                                 outputSchema: state) { [weak self, weak store] args in
            guard let self, let store else { throw StudioError("Open Screens first.") }
            let seconds = (args["seconds"] as? NSNumber)?.doubleValue ?? Self.defaultSeconds
            guard Self.secondsRange.contains(seconds) else { throw StudioError("Choose 2 to 60 seconds.") }
            if args["action"] as? String == "hide" { hide() } else { show(in: store, seconds: seconds) }
            var result: JSONRecord = ["showing": showing, "screens": cards(in: store).map(\.record)]
            if showing { result["seconds"] = seconds }
            return result
        }
        #if os(macOS)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
        #else
        NotificationCenter.default.addObserver(forName: AudienceScreens.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
        #endif
    }
}

#if os(macOS)

/// A clear window above everything on one screen, audience windows included, that holds an identify card. It never
/// takes the pointer or the keyboard.
private final class IdentifyWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isExcludedFromWindowsMenu = true
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        setFrame(screen.frame, display: false)
    }
}

#endif

/// The card on one screen: the display's number large, its name and use, and the monitor underneath.
struct IdentifyCardView: View {
    let card: DisplayIdentifier.ScreenCard
    let scale: CGFloat

    var body: some View {
        VStack(spacing: 22 * scale) {
            badge
            VStack(spacing: 8 * scale) {
                Text(card.title).font(Desk.font(size: 44 * scale, weight: .semibold)).foregroundStyle(Desk.primary)
                    .lineLimit(2).multilineTextAlignment(.center)
                Text(card.detail).font(Desk.font(size: 22 * scale)).foregroundStyle(Desk.secondary)
                    .multilineTextAlignment(.center)
            }
            Text(card.monitorLine).font(Desk.font(size: 17 * scale, weight: .medium)).foregroundStyle(Desk.quiet)
                .lineLimit(1)
        }
        .padding(.horizontal, 48 * scale).padding(.vertical, 40 * scale)
        .frame(minWidth: 520 * scale)
        .background(Desk.panel, in: Desk.panelShape)
        .overlay { Desk.panelShape.strokeBorder(Desk.edge, lineWidth: 1) }
        .shadow(color: .black.opacity(0.5), radius: 30 * scale, y: 10 * scale)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    #if os(macOS)
    private static let operatorSymbol = "macwindow"
    #else
    private static let operatorSymbol = "ipad.landscape"
    #endif

    @ViewBuilder private var badge: some View {
        if let number = card.number {
            Text("\(number)").font(Desk.font(size: 150 * scale, weight: .bold)).monospacedDigit()
                .foregroundStyle(Desk.onAccent)
                .frame(minWidth: 210 * scale, minHeight: 210 * scale)
                .background(Desk.accent, in: Desk.rounded(40 * scale))
        } else {
            Image(systemName: card.isOperatorScreen ? Self.operatorSymbol : "display")
                .font(Desk.font(size: 96 * scale, weight: .light)).foregroundStyle(Desk.secondary)
                .frame(width: 210 * scale, height: 210 * scale)
                .background(.white.opacity(0.08), in: Desk.rounded(40 * scale))
        }
    }
}
