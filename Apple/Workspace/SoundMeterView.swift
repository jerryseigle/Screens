import QuartzCore
import SwiftUI

#if os(macOS)
import AppKit
typealias MeterPlatformView = NSView
typealias MeterColor = NSColor
typealias MeterRepresentable = NSViewRepresentable
#else
import UIKit
typealias MeterPlatformView = UIView
typealias MeterColor = UIColor
typealias MeterRepresentable = UIViewRepresentable
#endif

/// Puts a sound meter's native view in a SwiftUI page. SoundMeter is the component pages use.
struct SoundMeterLayer: MeterRepresentable {
    let read: () -> MeterReading
    let vertical: Bool

    #if os(macOS)
    func makeNSView(context: Context) -> SoundMeterView { SoundMeterView(read: read, vertical: vertical) }
    func updateNSView(_ view: SoundMeterView, context: Context) { view.read = read }
    #else
    func makeUIView(context: Context) -> SoundMeterView { SoundMeterView(read: read, vertical: vertical) }
    func updateUIView(_ view: SoundMeterView, context: Context) { view.read = read }
    #endif
}

/// Draws a sound meter's segments in its own layers, outside SwiftUI, so a moving meter never lays out the window
/// around it. It reads the sound 30 times a second while it is on screen, and draws only when a segment changes.
final class SoundMeterView: MeterPlatformView {
    /// Which segments are lit, so a reading that lights the same ones draws nothing.
    private struct Lit: Equatable {
        var count = 0
        var held = -1
        var clipped = false
    }

    var read: () -> MeterReading
    private let vertical: Bool
    private let unlit = [CAShapeLayer(), CAShapeLayer(), CAShapeLayer()]
    private let lit = [CAShapeLayer(), CAShapeLayer(), CAShapeLayer()]
    private var segments: [CGPath] = []
    private var shown: Lit?
    private var link: CADisplayLink?

    init(read: @escaping () -> MeterReading, vertical: Bool) {
        self.read = read
        self.vertical = vertical
        super.init(frame: .zero)
        #if os(macOS)
        wantsLayer = true
        #else
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityLabel = "Level"
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: SoundMeterView, _) in view.color() }
        #endif
        for shape in unlit + lit { hostLayer?.addSublayer(shape) }
        color()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Sound meters are made in code") }

    private var hostLayer: CALayer? { layer }

    // MARK: Drawing

    /// The last segment is the clip light; the ones before it span the scale up to full scale.
    private var scale: Int { max(0, segments.count - 1) }

    private func part(_ index: Int) -> Int {
        if index == scale { return 2 }
        return SoundMeter.color(at: (Double(index) + 0.5) / Double(scale)) == .yellow ? 1 : 0
    }

    private func color() {
        let colors: [MeterColor] = [.systemGreen, .systemYellow, .systemRed]
        withoutAnimation {
            for (index, color) in colors.enumerated() {
                let resolved = resolve(color)
                unlit[index].fillColor = resolved.copy(alpha: 0.16)
                lit[index].fillColor = resolved
            }
        }
    }

    private func arrange() {
        let size = bounds.size
        let length = vertical ? size.height : size.width
        guard length > 0, size.width > 0, size.height > 0 else { return }
        let segment: CGFloat = 3, gap: CGFloat = 2
        let count = max(2, Int((length + gap) / (segment + gap)))
        let pitch = (length + gap) / CGFloat(count)
        segments = (0..<count).map { index in
            let start = CGFloat(index) * pitch
            #if os(macOS)
            let y = start
            #else
            let y = size.height - start - (pitch - gap)
            #endif
            let rect = vertical ? CGRect(x: 0, y: y, width: size.width, height: pitch - gap)
                : CGRect(x: start, y: 0, width: pitch - gap, height: size.height)
            let radius = min(1, rect.width / 2, rect.height / 2)
            return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        withoutAnimation {
            for shape in unlit + lit {
                shape.frame = bounds
                shape.contentsScale = pixels
            }
            show(unlit) { _ in true }
        }
        shown = nil
        refresh()
    }

    private func refresh() {
        guard !segments.isEmpty else { return }
        let reading = read()
        let position = SoundMeter.position(reading.level) * Double(scale)
        let next = Lit(count: min(scale, max(0, Int((position + 0.5).rounded(.down)))),
                       held: reading.hold > -70 ? min(scale - 1, Int(SoundMeter.position(reading.hold) * Double(scale))) : -1,
                       clipped: reading.clipped)
        guard next != shown else { return }
        shown = next
        withoutAnimation {
            show(lit) { $0 == self.scale ? next.clipped : $0 < next.count || $0 == next.held }
        }
    }

    private func show(_ shapes: [CAShapeLayer], where on: (Int) -> Bool) {
        let paths = shapes.map { _ in CGMutablePath() }
        for index in segments.indices where on(index) { paths[part(index)].addPath(segments[index]) }
        for (shape, path) in zip(shapes, paths) { shape.path = path }
    }

    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    // MARK: Reading while on screen

    private func follow(_ onScreen: Bool) {
        link?.invalidate()
        link = nil
        guard onScreen else { return }
        #if os(macOS)
        let link = displayLink(target: self, selector: #selector(tick))
        #else
        let link = CADisplayLink(target: self, selector: #selector(tick))
        #endif
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() { refresh() }

    private var spoken: String {
        let reading = read()
        return reading.clipped ? "Clipping" : reading.level > -70 ? "\(Int(reading.level.rounded(.down))) dB" : "Silent"
    }

    // MARK: Each platform's view

    #if os(macOS)
    private var pixels: CGFloat { window?.backingScaleFactor ?? 2 }

    private func resolve(_ color: NSColor) -> CGColor {
        var resolved = color.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { resolved = color.cgColor }
        return resolved
    }

    override func layout() { super.layout(); arrange() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); follow(window != nil) }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); arrange() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); color() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .levelIndicator }
    override func accessibilityLabel() -> String? { "Level" }
    override func accessibilityValue() -> Any? { spoken }
    #else
    private var pixels: CGFloat { traitCollection.displayScale }

    private func resolve(_ color: UIColor) -> CGColor { color.resolvedColor(with: traitCollection).cgColor }

    override func layoutSubviews() { super.layoutSubviews(); arrange() }
    override func didMoveToWindow() { super.didMoveToWindow(); follow(window != nil) }
    override var accessibilityValue: String? {
        get { spoken }
        set { super.accessibilityValue = newValue }
    }
    #endif
}
