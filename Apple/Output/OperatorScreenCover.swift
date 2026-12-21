#if os(macOS)
import AppKit

/// Lies over an audience picture that fills the operator's own screen. Moving the mouse shows a round white X that brings
/// the operator's window back, as Escape does. It also keeps clicks from reaching the window hidden underneath.
@MainActor
final class OperatorScreenCover: NSView {
    private static let size: CGFloat = 48
    private let exit: () -> Void
    private let button = NSView()
    private var lastPoint: NSPoint?
    private var hiding: Timer?
    /// The X is showing.
    private(set) var showsExit = false

    init(frame: NSRect, exit: @escaping () -> Void) {
        self.exit = exit
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        button.wantsLayer = true
        button.layer?.backgroundColor = NSColor.white.cgColor
        button.layer?.cornerRadius = Self.size / 2
        button.layer?.masksToBounds = false
        button.layer?.shadowOpacity = 0.45
        button.layer?.shadowRadius = 8
        button.layer?.shadowOffset = .zero
        let cross = NSImageView(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 19, weight: .bold)) ?? NSImage())
        cross.contentTintColor = .black
        cross.frame = NSRect(x: 0, y: 0, width: Self.size, height: Self.size)
        button.addSubview(cross)
        button.alphaValue = 0
        button.toolTip = "Back to Screens (Escape)"
        addSubview(button)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Back to Screens")
        setAccessibilityIdentifier("leave-audience-view")
        layoutButton()
    }

    required init?(coder: NSCoder) { nil }

    override func accessibilityPerformPress() -> Bool { exit(); return true }

    override func layout() {
        super.layout()
        layoutButton()
    }

    /// The top right corner, below a notch or menu bar.
    private func layoutButton() {
        let top = max(28, (window?.screen?.safeAreaInsets.top ?? 0) + 16)
        button.frame = NSRect(x: bounds.maxX - Self.size - 28, y: bounds.maxY - Self.size - top, width: Self.size, height: Self.size)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        // Always, because the audience window never becomes the active one.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hiding?.invalidate()
        if window != nil { NSCursor.setHiddenUntilMouseMoves(true) }
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        defer { lastPoint = point }
        // A nudge of the desk isn't the operator asking to leave.
        guard let lastPoint, hypot(point.x - lastPoint.x, point.y - lastPoint.y) > 0.5 else { return }
        show()
    }

    private func show() {
        showsExit = true
        button.animator().alphaValue = 1
        hiding?.invalidate()
        let timer = Timer(timeInterval: 2.5, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, let window = self.window else { timer.invalidate(); return }
                // It stays while the pointer is on it.
                if self.button.frame.insetBy(dx: -12, dy: -12).contains(self.convert(window.mouseLocationOutsideOfEventStream, from: nil)) { return }
                timer.invalidate()
                self.showsExit = false
                self.button.animator().alphaValue = 0
                NSCursor.setHiddenUntilMouseMoves(true)
            }
        }
        hiding = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    // The first click counts even while another app is active.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }

    override func mouseDown(with event: NSEvent) {
        if showsExit, button.frame.insetBy(dx: -6, dy: -6).contains(convert(event.locationInWindow, from: nil)) { exit() } else { show() }
    }
}
#endif

#if os(iOS)
import SwiftUI

/// Covers the operator's window with the display filling this device's own screen (Fill this screen). Touching the
/// screen or moving the pointer shows a round white X that brings the operator's window back, as Escape does.
struct OperatorScreenCover: View {
    @ObservedObject var store: StudioStore
    let outputID: String
    @State private var showsExit = false
    @State private var hiding: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black
            AudienceView(store: store, outputID: outputID)
            Color.clear.contentShape(Rectangle())
                .onTapGesture(perform: show)
                .onContinuousHover { phase in if case .active = phase { show() } }
            if showsExit {
                Button(action: leave) {
                    Image(systemName: "xmark").font(.system(size: 19, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 48, height: 48)
                        .background(.white, in: Circle())
                        .shadow(color: .black.opacity(0.45), radius: 8)
                }
                .buttonStyle(.plain)
                .padding(.top, 28).padding(.trailing, 28)
                .accessibilityLabel("Back to Screens")
                .accessibilityIdentifier("leave-audience-view")
                .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .focusable()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(.escape) { leave(); return .handled }
        .accessibilityAction(named: "Back to Screens") { leave() }
    }

    private func show() {
        withAnimation(.easeInOut(duration: 0.2)) { showsExit = true }
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.3)) { showsExit = false }
        }
    }

    private func leave() {
        do { _ = try store.perform("close_main_display_output") } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}
#endif
