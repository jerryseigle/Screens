import SwiftUI

/// Dragging a display's card up or down in Settings › Displays by the strip down its left side. The whole card follows
/// the pointer, the cards it passes slide out of the way, and the page scrolls near its top and bottom. Letting go runs
/// move_output. Move up and Move down in the card's ••• menu do the same without dragging.
@MainActor
final class DisplayReorder: ObservableObject {
    static let spacing: CGFloat = 14

    @Published private(set) var dragged: String?
    /// How far the dragged card is from its own place.
    @Published private(set) var offset: CGFloat = 0
    private var order: [String] = []
    private var from = 0
    @Published private(set) var to = 0
    private var pointer: CGFloat = 0
    private var settling = false
    private var finish: ((Int) -> Void)?
    /// Each card's height, as laid out.
    var heights: [String: CGFloat] = [:]
    #if os(macOS)
    weak var scrollView: NSScrollView?
    private var scrollStart: CGFloat = 0
    private var scroller: Timer?
    #endif

    /// The pointer moved `distance` from where it took hold of the handle. `finish` receives the card's new place among
    /// `order`, if it changed.
    func drag(_ id: String, distance: CGFloat, order: [String], animation: Animation?, finish: @escaping (Int) -> Void) {
        guard !settling else { return }
        if dragged == nil {
            guard let index = order.firstIndex(of: id) else { return }
            self.order = order
            self.finish = finish
            from = index
            to = index
            dragged = id
            #if os(macOS)
            scrollStart = scrollView?.contentView.bounds.origin.y ?? 0
            scroller = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.scrollNearEdges(animation) }
            }
            #endif
        }
        guard dragged == id else { return }
        pointer = distance
        update(animation)
    }

    func end(animation: Animation?) {
        guard dragged != nil, !settling else { return }
        stopScrolling()
        settling = true
        withAnimation(animation) { offset = distance(to: to) }
        Task {
            try? await Task.sleep(for: .milliseconds(animation == nil ? 0 : 200))
            // The card is drawn where it will be, so the new order takes over without a jump.
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                if to != from { finish?(to) }
                reset()
            }
        }
    }

    func reset() {
        stopScrolling()
        dragged = nil
        finish = nil
        offset = 0
        settling = false
    }

    /// How far a card is drawn from its own place while another one passes it.
    func shift(of id: String) -> CGFloat {
        guard let dragged else { return 0 }
        if id == dragged { return offset }
        guard let index = order.firstIndex(of: id) else { return 0 }
        let room = (heights[dragged] ?? 0) + Self.spacing
        if index > from, index <= to { return -room }
        if index < from, index >= to { return room }
        return 0
    }

    private func height(_ index: Int) -> CGFloat { heights[order[index]] ?? 0 }

    /// From the dragged card's own place to place `index`.
    private func distance(to index: Int) -> CGFloat {
        if index > from { return (from + 1...index).reduce(0) { $0 + height($1) + Self.spacing } }
        if index < from { return -(index..<from).reduce(0) { $0 + height($1) + Self.spacing } }
        return 0
    }

    private func update(_ animation: Animation?) {
        var moved = pointer
        #if os(macOS)
        moved += (scrollView?.contentView.bounds.origin.y ?? scrollStart) - scrollStart
        #endif
        // It can be pulled only a little past the first and last cards.
        offset = min(max(moved, distance(to: 0) - 30), distance(to: order.count - 1) + 30)
        // It takes the place of a card once it covers half of it.
        var place = from
        while place + 1 < order.count, offset > distance(to: place + 1) - height(place + 1) / 2 { place += 1 }
        while place > 0, offset < distance(to: place - 1) + height(place - 1) / 2 { place -= 1 }
        if place != to { withAnimation(animation) { to = place } }
    }

    private func stopScrolling() {
        #if os(macOS)
        scroller?.invalidate()
        scroller = nil
        #endif
    }

    #if os(macOS)
    private func scrollNearEdges(_ animation: Animation?) {
        guard !settling, let scrollView, let window = scrollView.window, let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let visible = clip.convert(clip.bounds, to: nil)
        let mouse = window.mouseLocationOutsideOfEventStream.y
        // Window coordinates run upward, and the page's run down.
        let above = mouse - (visible.maxY - 70), below = (visible.minY + 70) - mouse
        let step = above > 0 ? -min(above, 70) / 5 : below > 0 ? min(below, 70) / 5 : 0
        let lowest = -scrollView.contentInsets.top, highest = max(lowest, document.frame.height - clip.bounds.height + scrollView.contentInsets.bottom)
        let place = min(max(clip.bounds.origin.y + step, lowest), highest)
        if step != 0, place != clip.bounds.origin.y {
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: place))
            scrollView.reflectScrolledClipView(clip)
        }
        update(animation)
    }
    #endif
}

/// Draws a display's card where the drag has put it. The card itself isn't rebuilt while it moves.
struct ReorderableDisplayCard: ViewModifier {
    let id: String
    @ObservedObject var reorder: DisplayReorder
    @Environment(\.inSettingsWindow) private var inSettings

    func body(content: Content) -> some View {
        let held = reorder.dragged == id
        content
            .background {
                if held {
                    // Cards are see-through, so a held one needs something solid under it.
                    Desk.rounded(inSettings ? 10 : Desk.cardRadius).fill(Self.solid(inSettings)).shadow(color: .black.opacity(0.45), radius: 18, y: 8)
                }
            }
            .background {
                GeometryReader { card in
                    Color.clear.onChange(of: card.size.height, initial: true) { _, height in reorder.heights[id] = height }
                }
            }
            .offset(y: reorder.shift(of: id))
            .zIndex(held ? 1 : 0)
    }

    private static func solid(_ inSettings: Bool) -> Color {
        #if os(macOS)
        if inSettings { return Color(nsColor: .windowBackgroundColor) }
        #endif
        return Desk.header
    }
}

/// The strip down the left side of a display's card, with a few dots in the middle: the whole strip takes hold of it.
struct DisplayReorderHandle: View {
    static let width: CGFloat = 18
    let output: StudioOutput
    let order: [String]
    let reorder: DisplayReorder
    /// Receives the display's new place among `order`.
    let moved: (Int) -> Void
    @Environment(\.operatorMotionEnabled) private var motionEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var holding = false
    @State private var hovering = false
    @Environment(\.inSettingsWindow) private var inSettings

    private var animation: Animation? { motionEnabled && !reduceMotion ? .easeInOut(duration: 0.18) : nil }

    var body: some View {
        let active = hovering || holding
        let corner = inSettings ? 10 : Desk.cardRadius
        GripDots().foregroundStyle(active ? Desk.primary.opacity(0.75) : Desk.quiet.opacity(0.8))
            .frame(maxHeight: .infinity).frame(width: Self.width)
            .background(.white.opacity(active ? 0.10 : 0.04), in: UnevenRoundedRectangle(topLeadingRadius: corner, bottomLeadingRadius: corner, style: .continuous))
            .overlay(alignment: .trailing) { Rectangle().fill(.white.opacity(0.06)).frame(width: 1) }
            .contentShape(Rectangle())
            .operatorFeedback(for: active)
            .onHover { inside in
                hovering = inside
                #if os(macOS)
                if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
                #endif
            }
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .updating($holding) { _, holding, _ in holding = true }
                .onChanged { reorder.drag(output.id, distance: $0.translation.height, order: order, animation: animation, finish: moved) })
            // Also when macOS takes the drag away, so a card is never left hanging.
            .onChange(of: holding) { _, now in if !now { reorder.end(animation: animation) } }
            .help("Drag to change the order of the displays")
            .accessibilityLabel("Reorder " + output.name)
            .accessibilityHint("Move up and Move down are in its options")
    }
}

/// Two short columns of dots, the look of something to take hold of.
private struct GripDots: View {
    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<2, id: \.self) { _ in
                VStack(spacing: 3) { ForEach(0..<5, id: \.self) { _ in Circle().frame(width: 2.5, height: 2.5) } }
            }
        }
        .accessibilityHidden(true)
    }
}

#if os(macOS)
/// Finds the scroll view a page is in, so dragging near its edges can scroll it.
struct DisplayScrollFinder: NSViewRepresentable {
    let reorder: DisplayReorder

    func makeNSView(context: Context) -> NSView { Finder(reorder: reorder) }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Finder: NSView {
        let reorder: DisplayReorder
        init(reorder: DisplayReorder) {
            self.reorder = reorder
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            reorder.scrollView = enclosingScrollView
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
#endif
