import Combine
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The Display panel in a window of its own, so it can sit on another monitor (Jerry, December 2026). Dragging the
/// panel's heading out of the operator window detaches it, and dragging the window over its old place, closing it, or
/// Window › Attach Display Panel puts it back. The panel is always in exactly one of the two places.
@MainActor
final class DisplayPanelWindow: NSObject, ObservableObject {
    static let shared = DisplayPanelWindow()
    static let windowID = "display-panel"

    @Published private(set) var detached = false
    /// The dragged window is over the panel's place in the operator window, where letting go attaches it.
    @Published private(set) var overPlace = false
    private weak var store: StudioStore?

    func register(in store: StudioStore) {
        self.store = store
        let number = { (name: String, words: String) in CommandField(name, "number", words, required: false) }
        let frame = [number("x", "Left edge in macOS desktop points."), number("y", "Bottom edge."), number("width", "Width."), number("height", "Height.")]
        let state = CommandField.structure([
            CommandField("detached", "boolean", "The Display panel is in a window of its own rather than in the operator window."),
            CommandField("visible", "boolean", "The Display panel's own window is showing. It hides during Show mode."),
            CommandField("over_place", "boolean", "The window is being dragged over the panel's place, where letting go attaches it."),
            CommandField("screen_id", "string", "The monitor the window is on, as get_operator_window lists them. Mac only.", required: false)
        ] + frame)
        store.registerNativeTool(name: "get_display_panel", description: "Read whether the Display panel is detached into a window of its own, and where that window is.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { [self] _ in record }
        store.registerNativeTool(name: "detach_display_panel", description: "Put the Display panel in a window of its own, as dragging it out by its heading or Window › Detach Display Panel does, so it can sit on another monitor. Give a monitor or a position to place it, or to move it when it is already detached. iPadOS places the window itself, so those inputs are for Mac. Remembered on Mac.",
                                 inputs: CommandField.structure([CommandField("screen_id", "string", "The monitor to put it on, from get_operator_window.", required: false)] + frame),
                                 outputSchema: state) { [self] args in
            try detach(args)
            return record
        }
        store.registerNativeTool(name: "attach_display_panel", description: "Put the detached Display panel back in the operator window and close its own window, as dragging it back, closing it or Window › Attach Display Panel does. In the slide and theme editors it then stays beside the canvas (set_editor_display_panel).",
                                 inputs: CommandField.structure([]), outputSchema: state) { [self] _ in
            // Attached while editing, it would otherwise vanish, because the editors keep the panel aside.
            if detached, DeskNavigation.shared.hidesDisplaysForEditing { try self.store?.perform("set_editor_display_panel", ["visible": true]) }
            attach()
            return record
        }
    }

    fileprivate func run(_ command: String, _ args: JSONRecord = [:]) {
        store?.dispatch(command, args) { ServiceFiles.shared.issue = $0.localizedDescription }
    }

    #if os(macOS)
    // MARK: The window on Mac

    private static let detachedKey = "studio.workspace.display_panel_detached"
    private static let frameKey = "studio.workspace.display_panel_frame"
    static let titleBar: CGFloat = 28
    private static let smallest = CGSize(width: 220, height: 300)

    private(set) var window: NSWindow?
    /// Where the panel last was in the operator window, in points of the screen. The window opens at this size.
    var placeSize = CGSize(width: 260, height: 640)
    /// The pointer and whether its button is down. Checks replace it with a pointer of their own.
    var pointer: () -> (place: CGPoint, down: Bool) = { (NSEvent.mouseLocation, NSEvent.pressedMouseButtons & 1 == 1) }
    private var follow: Timer?
    /// How far the pointer is from the window's top left corner while Screens moves the window itself.
    private var grab: CGSize?
    private var watching = Set<AnyCancellable>()

    /// Opens the window again if the panel was detached when Screens last quit.
    func restore() {
        guard !detached, ScreensPreferences.current.bool(forKey: Self.detachedKey) else { return }
        run("detach_display_panel")
    }

    private func detach(_ args: JSONRecord) throws {
        let values = CommandValues(raw: args)
        var frame = window?.frame ?? savedFrame ?? defaultFrame
        frame.size = CGSize(width: max(Self.smallest.width, values.number("width", default: frame.width)),
                            height: max(Self.smallest.height, values.number("height", default: frame.height)))
        if let id = args["screen_id"] as? String {
            guard let screen = NSScreen.screens.first(where: { OutputRouter.screenID($0) == id }) else { throw StudioError("The requested monitor is no longer connected.") }
            let area = screen.visibleFrame
            frame.size.height = min(frame.height, area.height)
            frame.origin = CGPoint(x: area.maxX - frame.width - 20, y: area.maxY - frame.height)
        }
        frame.origin = CGPoint(x: values.number("x", default: frame.minX), y: values.number("y", default: frame.minY))
        guard Self.reachable(frame) else { throw StudioError("That position lies outside the connected monitors.") }
        open(at: frame)
        save()
    }

    /// The operator dragged the panel's heading out of the operator window. The window follows the pointer until the
    /// button comes up. `corner` is the panel's top left corner on the screen.
    func tearOff(from corner: CGPoint) {
        guard !detached else { return }
        let at = pointer().place
        run("detach_display_panel", ["x": corner.x, "y": corner.y + Self.titleBar - placeSize.height, "width": placeSize.width, "height": placeSize.height])
        guard let window else { return }
        grab = CGSize(width: at.x - window.frame.minX, height: window.frame.maxY - at.y)
        startFollowing()
    }

    private func open(at frame: CGRect) {
        guard let store else { return }
        if window == nil {
            let panel = DisplayPanelFrame(contentRect: frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            panel.title = "Display"
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.isReleasedWhenClosed = false
            panel.isRestorable = false
            panel.hidesOnDeactivate = false
            panel.appearance = NSAppearance(named: .darkAqua)
            panel.identifier = NSUserInterfaceItemIdentifier(Self.windowID)
            // It can show beside an operator window that fills the screen.
            panel.collectionBehavior = [.fullScreenAuxiliary]
            panel.minSize = Self.smallest
            let host = NSHostingView(rootView: DisplayPanelWindowView(store: store))
            host.sizingOptions = []
            panel.contentView = host
            panel.delegate = self
            window = panel
            // Show mode keeps the displays' controls away, wherever the panel is.
            DeskNavigation.shared.$destination.map { $0 == .show }.removeDuplicates()
                .sink { [weak self] hidden in hidden ? self?.window?.orderOut(nil) : self?.window?.orderFront(nil) }.store(in: &watching)
            // Above the operator window while Screens is in front, and never above another app's windows.
            for (name, level) in [(NSApplication.didBecomeActiveNotification, NSWindow.Level.floating), (NSApplication.didResignActiveNotification, .normal)] {
                NotificationCenter.default.publisher(for: name).sink { [weak self] _ in self?.window?.level = level }.store(in: &watching)
            }
            panel.level = NSApp.isActive ? .floating : .normal
        }
        window?.setFrame(frame, display: true)
        if DeskNavigation.shared.destination != .show { window?.orderFront(nil) }
        if !detached { detached = true }
        ScreensPreferences.current.set(true, forKey: Self.detachedKey)
    }

    private func attach() {
        stopFollowing()
        guard let old = window else { return }
        save()
        watching = []
        window = nil
        detached = false
        ScreensPreferences.current.set(false, forKey: Self.detachedKey)
        old.delegate = nil
        old.orderOut(nil)
        // The click or drag that closed the window may still be passing through its views.
        DispatchQueue.main.async { old.contentView = nil }
    }

    // MARK: Dragging

    /// Where the panel goes in the operator window: the strip down its right side.
    var place: CGRect? {
        guard DeskNavigation.shared.destination != .show, let main = OperatorInterface.activeWindow else { return nil }
        let width = placeSize.width + Desk.panelInset * 2
        return CGRect(x: main.frame.maxX - width, y: main.frame.minY, width: width, height: main.frame.height)
    }

    /// Watches the pointer until its button comes up. macOS moves a window dragged by its title bar and says nothing
    /// when it is let go, so both kinds of drag are followed the same way.
    private func startFollowing() {
        guard follow == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in MainActor.assumeIsolated { DisplayPanelWindow.shared.followPointer() } }
        RunLoop.main.add(timer, forMode: .common)
        follow = timer
    }

    private func followPointer() {
        guard let window else { return stopFollowing() }
        let now = pointer()
        if let grab { window.setFrameOrigin(CGPoint(x: now.place.x - grab.width, y: now.place.y + grab.height - window.frame.height)) }
        let over = place?.contains(now.place) == true
        if now.down {
            if over != overPlace { overPlace = over }
            return
        }
        stopFollowing()
        if over { run("attach_display_panel") } else { save() }
    }

    private func stopFollowing() {
        follow?.invalidate()
        follow = nil
        grab = nil
        if overPlace { overPlace = false }
    }

    // MARK: Where it was

    private func save() {
        guard let window else { return }
        ScreensPreferences.current.set(NSStringFromRect(window.frame), forKey: Self.frameKey)
    }

    /// Where the window last was, unless that monitor is no longer connected.
    private var savedFrame: CGRect? {
        guard let text = ScreensPreferences.current.string(forKey: Self.frameKey) else { return nil }
        let frame = NSRectFromString(text)
        return frame.width >= Self.smallest.width && Self.reachable(frame) ? frame : nil
    }

    /// Just in from its place, so it is plain that it came loose.
    private var defaultFrame: CGRect {
        let size = CGSize(width: placeSize.width, height: placeSize.height + Self.titleBar)
        guard let main = OperatorInterface.activeWindow?.frame ?? NSScreen.main?.visibleFrame else { return CGRect(origin: .zero, size: size) }
        return CGRect(x: main.maxX - size.width - 60, y: main.minY + 20, width: size.width, height: size.height)
    }

    /// Enough of the title bar is on a monitor to drag the window by.
    static func reachable(_ frame: CGRect) -> Bool {
        let bar = CGRect(x: frame.minX, y: frame.maxY - titleBar, width: frame.width, height: titleBar)
        return NSScreen.screens.contains { let part = $0.frame.intersection(bar); return part.width >= 80 && part.height >= 14 }
    }

    private var record: JSONRecord {
        var result: JSONRecord = ["detached": detached, "visible": window?.isVisible == true, "over_place": overPlace]
        guard let window else { return result }
        result["screen_id"] = window.screen.flatMap(OutputRouter.screenID)
        result.merge(["x": window.frame.minX, "y": window.frame.minY, "width": window.frame.width, "height": window.frame.height]) { $1 }
        return result
    }
    #else
    // MARK: The window on iPad

    /// iPadOS opens, places and closes the window, so the panel is detached exactly while that window is open.
    private func detach(_ args: JSONRecord) throws {
        guard !PhoneLayout.isPhone else { throw StudioError("iPhone shows one window. The Display panel can be detached on iPad and Mac.") }
        guard UIApplication.shared.supportsMultipleScenes else { throw StudioError("This iPad shows one window at a time, so the Display panel stays in it.") }
        guard args.isEmpty else { throw StudioError("iPadOS places and sizes its windows itself. Drag the window, or its corner, to change it.") }
        AppWindows.open(Self.windowID)
    }

    private func attach() {
        guard detached else { return }
        AppWindows.dismiss(Self.windowID)
    }

    fileprivate func opened(_ open: Bool) { if detached != open { detached = open } }

    private var record: JSONRecord { ["detached": detached, "visible": detached, "over_place": false] }
    #endif
}

#if os(macOS)
extension DisplayPanelWindow: NSWindowDelegate {
    /// The close button puts the panel back rather than leaving Screens without one.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        run("attach_display_panel")
        return false
    }

    func windowDidMove(_ notification: Notification) {
        if pointer().down { startFollowing() } else if follow == nil { save() }
    }

    func windowDidEndLiveResize(_ notification: Notification) { save() }
}

/// The detached panel's window. It never takes the keyboard, so the keys that run the service keep going to the
/// operator window after a click here.
private final class DisplayPanelFrame: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The empty part of the Display panel's heading, which drags the panel: out of the operator window, or its own window.
struct DisplayPanelHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}

    final class Handle: NSView {
        private var pressed: CGPoint?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        override func mouseDown(with event: NSEvent) {
            if DisplayPanelWindow.shared.detached { window?.performDrag(with: event) } else { pressed = DisplayPanelWindow.shared.pointer().place }
        }

        override func mouseUp(with event: NSEvent) { pressed = nil }

        override func mouseDragged(with event: NSEvent) {
            // A few points of movement, so a click never pulls the panel out.
            let now = DisplayPanelWindow.shared.pointer().place
            guard let pressed, hypot(now.x - pressed.x, now.y - pressed.y) > 8, let window else { return }
            self.pressed = nil
            let frame = window.convertToScreen(convert(bounds, to: nil))
            DisplayPanelWindow.shared.tearOff(from: CGPoint(x: frame.minX, y: frame.maxY))
        }
    }
}
#else
/// The empty part of the Display panel's heading. Dragging it away and letting go opens the panel in its own window.
/// iPadOS doesn't let a window be dropped into another, so the button in the detached heading puts it back.
struct DisplayPanelHandle: View {
    var body: some View {
        Color.clear.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 10).onEnded { drag in
                guard !DisplayPanelWindow.shared.detached, UIApplication.shared.supportsMultipleScenes,
                      hypot(drag.translation.width, drag.translation.height) > 60 else { return }
                DisplayPanelWindow.shared.run("detach_display_panel")
            })
    }
}
#endif

/// Everything in the detached window: the same Display panel, with the look the operator window gives it.
struct DisplayPanelWindowView: View {
    @ObservedObject var store: StudioStore
    private var appearance: OperatorAppearance { .shared }
    @ObservedObject private var navigation = DeskNavigation.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { window in
            let scale = appearance.number(.interfaceScale)
            Group {
                if navigation.destination == .show {
                    DeskEmpty(icon: "display", title: "The Display panel is away during Show mode.")
                } else {
                    DisplayPanel(store: store, run: run, show: { run("open_workspace_form", $0.commandFields) }) { output, channel in
                        run("open_live_controls", ["output_id": output.id, "channel": channel.rawValue])
                    }
                }
            }
            .frame(width: window.size.width / scale, height: window.size.height / scale)
            .scaleEffect(scale, anchor: .topLeading)
        }
        .background { DeskBackdrop().ignoresSafeArea() }
        .foregroundStyle(Desk.primary).tint(Desk.accent).preferredColorScheme(.dark)
        .environment(\.slideObjectMedia, store.service.media)
        .environment(\.operatorMotionEnabled, appearance.motionEnabled && !reduceMotion)
        #if os(iOS)
        .statusBarHidden()
        .background { WindowAnchor { AppCommands.hosts["display_panel"] = $0; AppWindows.remember(DisplayPanelWindow.windowID, $0) } }
        .onAppear { DisplayPanelWindow.shared.opened(true) }
        .onDisappear { DisplayPanelWindow.shared.opened(false) }
        #endif
    }

    private func run(_ command: String, _ args: JSONRecord) {
        // These open a page, form or question in the operator window, which may be behind or on another monitor.
        if command.hasPrefix("open_") || command == "request_operator_removal" { OperatorInterface.bringForward() }
        store.dispatch(command, args) { ServiceFiles.shared.issue = $0.localizedDescription }
    }
}

/// The panel's place in the operator window while the detached window is dragged over it.
struct DisplayPanelPlace: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "sidebar.trailing").font(Desk.font(size: 20, weight: .light))
            Text("Drop to attach").font(Desk.font(size: 12, weight: .medium))
        }
        .foregroundStyle(Desk.accent)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Desk.selected, in: Desk.panelShape)
        .overlay { Desk.panelShape.strokeBorder(Desk.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])) }
    }
}

/// Window › Detach or Attach Display Panel, and the same for Ask AI while it is open.
struct WindowMenuItems: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var panel = DisplayPanelWindow.shared
    @ObservedObject private var ask = AskAIPlace.shared
    @ObservedObject private var ai = AskAI.shared
    @ObservedObject private var keys = KeyMappings.shared

    var body: some View {
        Button(panel.detached ? "Attach Display Panel" : "Detach Display Panel") {
            do { try store.perform(panel.detached ? "attach_display_panel" : "detach_display_panel") }
            catch { ServiceFiles.shared.issue = error.localizedDescription }
        }
        .mappedShortcut("window.display_panel")
        Button(ask.isAttached ? "Detach Ask AI" : "Attach Ask AI") {
            do { try store.perform("set_ask_ai_place", ["place": ask.isAttached ? "window" : ask.side.rawValue]) }
            catch { ServiceFiles.shared.issue = error.localizedDescription }
        }
        .disabled(!ai.visible)
        .mappedShortcut("window.ask_ai")
    }
}
