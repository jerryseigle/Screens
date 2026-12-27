import Combine
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Where the Ask AI panel sits: beside the Display panel, on its left or right and as tall, or in a window of its own.
/// Dragging its heading moves it between the three, and so does the menu in its heading.
@MainActor
final class AskAIPlace: NSObject, ObservableObject {
    static let shared = AskAIPlace()
    static let windowID = "ask-ai"

    enum Side: String, CaseIterable { case left, right }

    @Published private(set) var side: Side
    @Published private(set) var detached = false
    /// The side the dragged window would go to if it were let go now.
    @Published private(set) var over: Side?
    private weak var store: StudioStore?
    private let preferences = ScreensPreferences.current
    private var watching = Set<AnyCancellable>()

    private override init() {
        side = Side(rawValue: ScreensPreferences.current.string(forKey: "screens.askAI.side") ?? "") ?? .left
        super.init()
    }

    /// The panel shows in the operator window.
    var isAttached: Bool { AskAI.shared.visible && !detached }

    func register(in store: StudioStore) {
        self.store = store
        let frame = ["x", "y", "width", "height"].map { CommandField($0, "number", ["x": "Left edge in macOS desktop points.", "y": "Bottom edge.", "width": "Width.", "height": "Height."][$0]!, required: false) }
        let state = CommandField.structure([
            CommandField("place", "string", "Where the panel goes while it is open.", choices: ["left", "right", "window"]),
            CommandField("visible", "boolean", "The panel is open (show_ask_ai)."),
            CommandField("would_attach", "string", "The side it goes to if the window being dragged is let go now.", required: false)
        ] + frame)
        store.registerNativeTool(name: "get_ask_ai_place", description: "Read where the Ask AI panel sits: left or right of the Display panel, or in a window of its own, with that window's position on Mac.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { [self] _ in record }
        store.registerNativeTool(name: "set_ask_ai_place", description: "Put the Ask AI panel left or right of the Display panel, or in a window of its own, as dragging it by its heading does, and open it. x, y, width and height place the window on Mac; iPadOS places windows itself. Remembered on each computer.",
                                 inputs: CommandField.structure([CommandField("place", "string", "Where it goes.", choices: ["left", "right", "window"])] + frame), outputSchema: state) { [self, weak store] args in
            if let next = Side(rawValue: args["place"] as? String ?? "") {
                side = next
                preferences.set(next.rawValue, forKey: "screens.askAI.side")
                attach()
            } else { try detach(args) }
            if !AskAI.shared.visible { try store?.perform("show_ask_ai", ["visible": true]) }
            return record
        }
        #if os(macOS)
        detached = preferences.bool(forKey: Self.detachedKey)
        // Show mode keeps to its few controls, so the window waits until it ends.
        DeskNavigation.shared.$destination.map { $0 == .show }.removeDuplicates().dropFirst()
            .sink { [weak self] showing in showing ? self?.window?.orderOut(nil) : self?.window?.orderFront(nil) }.store(in: &watching)
        #endif
        // The window comes and goes with the panel.
        AskAI.shared.$visible.dropFirst().removeDuplicates().sink { [weak self] visible in self?.follow(visible) }.store(in: &watching)
    }

    fileprivate func run(_ command: String, _ args: JSONRecord = [:]) {
        store?.dispatch(command, args) { ServiceFiles.shared.issue = $0.localizedDescription }
    }

    #if os(macOS)
    // MARK: The window on Mac

    private static let detachedKey = "screens.askAI.detached"
    private static let frameKey = "screens.askAI.window"
    private static let smallest = CGSize(width: 260, height: 320)

    private(set) var window: NSWindow?
    /// The panel's size in the operator window, in points of the screen. The window opens at this size.
    var placeSize = CGSize(width: 300, height: 640)
    /// The pointer and whether its button is down. Checks replace it with a pointer of their own.
    var pointer: () -> (place: CGPoint, down: Bool) = { (NSEvent.mouseLocation, NSEvent.pressedMouseButtons & 1 == 1) }
    private var timer: Timer?
    private var grab: CGSize?

    private func detach(_ args: JSONRecord) throws {
        let values = CommandValues(raw: args)
        var frame = window?.frame ?? savedFrame ?? defaultFrame
        frame.size = CGSize(width: max(Self.smallest.width, values.number("width", default: frame.width)), height: max(Self.smallest.height, values.number("height", default: frame.height)))
        frame.origin = CGPoint(x: values.number("x", default: frame.minX), y: values.number("y", default: frame.minY))
        guard DisplayPanelWindow.reachable(frame) else { throw StudioError("That position lies outside the connected monitors.") }
        preferences.set(NSStringFromRect(frame), forKey: Self.frameKey)
        preferences.set(true, forKey: Self.detachedKey)
        if !detached { detached = true }
        if let window { window.setFrame(frame, display: true) } else if AskAI.shared.visible { open(at: frame) }
    }

    private func attach() {
        stopFollowing()
        preferences.set(false, forKey: Self.detachedKey)
        if detached { detached = false }
        close()
    }

    private func follow(_ visible: Bool) {
        if visible, detached { open(at: savedFrame ?? defaultFrame) } else { close() }
    }

    private func open(at frame: CGRect) {
        guard let store, window == nil else { return }
        let next = AskAIFrame(contentRect: frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        next.title = "Ask AI"
        next.titleVisibility = .hidden
        next.titlebarAppearsTransparent = true
        next.isReleasedWhenClosed = false
        next.isRestorable = false
        next.hidesOnDeactivate = false
        next.appearance = NSAppearance(named: .darkAqua)
        next.identifier = NSUserInterfaceItemIdentifier(Self.windowID)
        next.collectionBehavior = [.fullScreenAuxiliary]
        next.minSize = Self.smallest
        let host = NSHostingView(rootView: AskAIWindowView(store: store))
        host.sizingOptions = []
        next.contentView = host
        next.delegate = self
        next.setFrame(frame, display: true)
        window = next
        // Opened to be typed in, unless it is still being dragged.
        if DeskNavigation.shared.destination == .show { return }
        if grab == nil, !pointer().down { next.makeKeyAndOrderFront(nil) } else { next.orderFront(nil) }
    }

    private func close() {
        guard let old = window else { return }
        save()
        window = nil
        old.delegate = nil
        old.orderOut(nil)
        // The click or drag that closed the window may still be passing through its views.
        DispatchQueue.main.async { old.contentView = nil }
    }

    // MARK: Dragging

    /// The heading was dragged in the operator window. The window follows the pointer until its button comes up, and
    /// lands on the side it is let go over, which is how the panel swaps places with the Display panel.
    func tearOff(from corner: CGPoint) {
        guard !detached else { return }
        let at = pointer().place, bar = DisplayPanelWindow.titleBar
        grab = CGSize(width: at.x - corner.x, height: corner.y + bar - at.y)
        run("set_ask_ai_place", ["place": "window", "x": corner.x, "y": corner.y + bar - placeSize.height, "width": placeSize.width, "height": placeSize.height])
        guard window != nil else { grab = nil; return }
        startFollowing()
    }

    /// The side a window let go here would attach to: the strip down the right of the operator window where the Display
    /// panel is, split at that panel's middle.
    func landing(at place: CGPoint) -> Side? {
        guard DeskNavigation.shared.destination != .show, let main = OperatorInterface.activeWindow else { return nil }
        let inset = Desk.panelInset, displays = DeskNavigation.shared.showsDisplays ? DisplayPanelWindow.shared.placeSize.width + inset : 0
        let strip = CGRect(x: main.frame.maxX - displays - placeSize.width - inset * 2, y: main.frame.minY, width: displays + placeSize.width + inset * 2, height: main.frame.height)
        guard strip.contains(place) else { return nil }
        return displays == 0 ? side : place.x < main.frame.maxX - inset - displays / 2 ? .left : .right
    }

    private func startFollowing() {
        guard timer == nil else { return }
        let next = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in MainActor.assumeIsolated { AskAIPlace.shared.followPointer() } }
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    private func followPointer() {
        guard let window else { return stopFollowing() }
        let now = pointer()
        if let grab { window.setFrameOrigin(CGPoint(x: now.place.x - grab.width, y: now.place.y + grab.height - window.frame.height)) }
        let next = landing(at: now.place)
        if now.down {
            if next != over { over = next }
            return
        }
        stopFollowing()
        if let next { run("set_ask_ai_place", ["place": next.rawValue]) } else { save(); window.makeKeyAndOrderFront(nil) }
    }

    private func stopFollowing() {
        timer?.invalidate()
        timer = nil
        grab = nil
        if over != nil { over = nil }
    }

    // MARK: Where it was

    private func save() {
        guard let window else { return }
        preferences.set(NSStringFromRect(window.frame), forKey: Self.frameKey)
    }

    private var savedFrame: CGRect? {
        guard let text = preferences.string(forKey: Self.frameKey) else { return nil }
        let frame = NSRectFromString(text)
        return frame.width >= Self.smallest.width && DisplayPanelWindow.reachable(frame) ? frame : nil
    }

    private var defaultFrame: CGRect {
        guard let main = OperatorInterface.activeWindow?.frame ?? NSScreen.main?.visibleFrame else { return CGRect(origin: .zero, size: placeSize) }
        return CGRect(x: main.maxX - placeSize.width - DisplayPanelWindow.shared.placeSize.width - 80, y: main.minY + 40, width: placeSize.width, height: min(placeSize.height, main.height - 80))
    }

    private var record: JSONRecord {
        var result: JSONRecord = ["place": detached ? "window" : side.rawValue, "visible": AskAI.shared.visible]
        result["would_attach"] = over?.rawValue
        if let window { result.merge(["x": window.frame.minX, "y": window.frame.minY, "width": window.frame.width, "height": window.frame.height]) { $1 } }
        return result
    }
    #else
    // MARK: The window on iPad

    /// iPadOS opens, places and closes the window, so the panel is detached exactly while that window is open.
    private func detach(_ args: JSONRecord) throws {
        guard !PhoneLayout.isPhone else { throw StudioError("On iPhone, Ask AI is a page of its own.") }
        guard UIApplication.shared.supportsMultipleScenes else { throw StudioError("This iPad shows one window at a time, so Ask AI stays in it.") }
        guard args.count <= 1 else { throw StudioError("iPadOS places and sizes its windows itself. Drag the window, or its corner, to change it.") }
        AppWindows.open(Self.windowID)
    }

    private func attach() { if detached { AppWindows.dismiss(Self.windowID) } }
    private func follow(_ visible: Bool) { if !visible { attach() } }
    fileprivate func opened(_ open: Bool) { if detached != open { detached = open } }
    private var record: JSONRecord { ["place": detached ? "window" : side.rawValue, "visible": AskAI.shared.visible] }
    #endif
}

#if os(macOS)
extension AskAIPlace: NSWindowDelegate {
    /// The close button closes Ask AI. The window opens in the same place next time.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        run("show_ask_ai", ["visible": false])
        return false
    }

    func windowDidMove(_ notification: Notification) {
        if pointer().down { startFollowing() } else if timer == nil { save() }
    }

    func windowDidEndLiveResize(_ notification: Notification) { save() }
}

/// Ask AI's window takes the keyboard, to be typed in, but is never the app's main window. It floats above the operator
/// window and no other app's.
private final class AskAIFrame: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// The empty part of Ask AI's heading, which drags the panel to the other side of the Display panel, out of the
/// operator window, or moves its own window.
struct AskAIHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}

    final class Handle: NSView {
        private var pressed: CGPoint?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        override func mouseDown(with event: NSEvent) {
            if AskAIPlace.shared.detached { window?.performDrag(with: event) } else { pressed = AskAIPlace.shared.pointer().place }
        }

        override func mouseUp(with event: NSEvent) { pressed = nil }

        override func mouseDragged(with event: NSEvent) {
            // A few points of movement, so a click never pulls the panel out.
            let now = AskAIPlace.shared.pointer().place
            guard let pressed, hypot(now.x - pressed.x, now.y - pressed.y) > 8, let window else { return }
            self.pressed = nil
            let frame = window.convertToScreen(convert(bounds, to: nil))
            AskAIPlace.shared.tearOff(from: CGPoint(x: frame.minX, y: frame.maxY))
        }
    }
}
#else
/// The empty part of Ask AI's heading. Dragging it sideways swaps it with the Display panel, and dragging it down or
/// farther away opens it in its own window. iPadOS lets no window be dropped into another, so the menu puts it back.
struct AskAIHandle: View {
    var body: some View {
        Color.clear.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 10).onEnded { drag in
                let place = AskAIPlace.shared, moved = drag.translation
                guard !place.detached, !PhoneLayout.isPhone, hypot(moved.width, moved.height) > 60 else { return }
                let swaps = abs(moved.width) > abs(moved.height) && (moved.width > 0) == (place.side == .left)
                place.run("set_ask_ai_place", ["place": swaps ? (place.side == .left ? "right" : "left") : "window"])
            })
    }
}
#endif

/// Everything in Ask AI's own window: the same panel, with the look the operator window gives it.
struct AskAIWindowView: View {
    @ObservedObject var store: StudioStore
    private var appearance: OperatorAppearance { .shared }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { window in
            let scale = appearance.number(.interfaceScale)
            AskAIPanel(store: store, run: run)
                .frame(width: window.size.width / scale, height: window.size.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
        }
        .background { DeskBackdrop().ignoresSafeArea() }
        .foregroundStyle(Desk.primary).tint(Desk.accent).preferredColorScheme(.dark)
        .environment(\.operatorMotionEnabled, appearance.motionEnabled && !reduceMotion)
        #if os(iOS)
        .statusBarHidden()
        .background { WindowAnchor { AppCommands.hosts["ask_ai"] = $0; AppWindows.remember(AskAIPlace.windowID, $0) } }
        .onAppear { AskAIPlace.shared.opened(true) }
        .onDisappear { AskAIPlace.shared.opened(false) }
        #endif
    }

    private func run(_ command: String, _ args: JSONRecord) {
        store.dispatch(command, args) { ServiceFiles.shared.issue = $0.localizedDescription }
    }
}

/// The Ask AI menu's choices of place, in its heading.
struct AskAIPlaceMenu: View {
    let run: DeskRun
    @ObservedObject private var place = AskAIPlace.shared

    var body: some View {
        Toggle(isOn: Binding(get: { !place.detached && place.side == .left }, set: { _ in run("set_ask_ai_place", ["place": "left"]) })) { MenuPictureLabel("Left of Display", systemImage: "rectangle.lefthalf.inset.filled") }
        Toggle(isOn: Binding(get: { !place.detached && place.side == .right }, set: { _ in run("set_ask_ai_place", ["place": "right"]) })) { MenuPictureLabel("Right of Display", systemImage: "rectangle.righthalf.inset.filled") }
        Toggle(isOn: Binding(get: { place.detached }, set: { _ in run("set_ask_ai_place", ["place": "window"]) })) { MenuPictureLabel("In its own window", systemImage: "macwindow") }
    }
}
