import SwiftUI

/// A sound level meter that reads as a digital mixer's: a row of short segments on the standard meter scale, with more
/// room near the top where it matters, and a clip light at the end. Segments light green up to -12 dBFS and yellow
/// from there up to full scale, so a hot signal reads as close to the top without looking broken. The red clip light
/// comes on only when the sound reaches 0 dBFS, where digital audio distorts, and stays on for a moment so it is not
/// missed. The level falls back smoothly after each peak, and one segment holds the loudest recent peak. Unlit
/// segments stay faintly tinted so the scale reads even in silence. Meters redraw on their own 30 times a second, so
/// the page around them stays still.
struct SoundMeter: View {
    /// Reads the meter now, from a PeakMeter on the sound thread.
    let read: () -> MeterReading
    var vertical = false
    var thickness: CGFloat = 4

    /// Where a level sits on the meter, from 0 to 1, on the standard meter scale (IEC 60268-18): -20 dB at the middle,
    /// -12 dB at 70 percent, -3 dB at 92.5 percent, 0 dB at the end, and silence below -70 dB.
    static func position(_ decibels: Float) -> Double {
        let db = Double(min(decibels, 0))
        let percent: Double = switch db {
        case ..<(-70): 0
        case ..<(-60): (db + 70) * 0.25
        case ..<(-50): (db + 60) * 0.5 + 2.5
        case ..<(-40): (db + 50) * 0.75 + 7.5
        case ..<(-30): (db + 40) * 1.5 + 15
        case ..<(-20): (db + 30) * 2 + 30
        default: (db + 20) * 2.5 + 50
        }
        return percent / 100
    }

    /// Where green gives way to yellow, as sound nears the top of the scale.
    static let yellowFrom: Float = -12
    /// A level segment's color by its place on the scale. Red is kept for the clip light.
    static func color(at position: Double) -> Color {
        position >= Self.position(yellowFrom) ? .yellow : .green
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            let reading = read()
            Canvas { context, size in
                let length = vertical ? size.height : size.width
                let segment: CGFloat = 3, gap: CGFloat = 2
                let count = max(2, Int((length + gap) / (segment + gap)))
                let pitch = (length + gap) / CGFloat(count)
                // The last segment is the clip light; the ones before it span the scale up to full scale.
                let scale = count - 1
                let lit = Self.position(reading.level) * Double(scale)
                let held = reading.hold > -70 ? min(scale - 1, Int(Self.position(reading.hold) * Double(scale))) : -1
                for index in 0..<count {
                    let start = CGFloat(index) * pitch
                    let rect = vertical
                        ? CGRect(x: 0, y: size.height - start - (pitch - gap), width: size.width, height: pitch - gap)
                        : CGRect(x: start, y: 0, width: pitch - gap, height: size.height)
                    let color = index == scale ? Color.red : Self.color(at: (Double(index) + 0.5) / Double(scale))
                    let on = index == scale ? reading.clipped : Double(index) + 0.5 <= lit || index == held
                    context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(on ? color : color.opacity(0.16)))
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Level")
            .accessibilityValue(reading.clipped ? "Clipping" : reading.level > -70 ? "\(Int(reading.level.rounded(.down))) dB" : "Silent")
        }
        .frame(width: vertical ? thickness : nil, height: vertical ? nil : thickness)
    }
}

/// The loudest recent peak in whole decibels beside a channel's meter, as a mixer's peak readout shows it. It rounds
/// down, so 0 appears only when the sound has reached full scale, and then it turns red with the clip light.
struct PeakReadout: View {
    let read: () -> MeterReading

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            let reading = read()
            Text(reading.hold > -70 ? String(Int(reading.hold.rounded(.down))) : "–")
                .foregroundStyle(reading.clipped ? Color.red : Color.secondary)
        }
    }
}

extension View {
    /// A level meter under a volume slider's track, with a little space so it never runs into the knob.
    func soundMeterBelow(_ read: @escaping () -> MeterReading, thickness: CGFloat = 4, gap: CGFloat = 5) -> some View {
        overlay(alignment: .bottom) {
            SoundMeter(read: read, thickness: thickness)
                .padding(.horizontal, 3)
                .offset(y: gap + thickness)
                .allowsHitTesting(false)
        }
        .padding(.vertical, gap + thickness)
    }
}

/// A slider that shows its value while it is dragged and saves once when it is let go, so one drag is one undo step.
struct CommitSlider: View {
    let value: Double
    let range: ClosedRange<Double>
    var step: Double?
    var width: CGFloat = 170
    /// The readout's type: system text in Settings, the operator's typeface in the drawer.
    var font: Font = .callout.monospacedDigit()
    /// Symbols at the quiet and loud ends, such as speakers for a volume.
    var lowSymbol: String?
    var highSymbol: String?
    /// Reads the sound level to show under the slider, for a volume. Nil shows no meter.
    var meter: (() -> MeterReading)?
    /// How the value reads beside the slider, such as -6 dB or 120 ms.
    let format: (Double) -> String
    let commit: (Double) -> Void
    @State private var dragging: Double?

    var body: some View {
        HStack(spacing: 8) {
            if let lowSymbol { Image(systemName: lowSymbol).font(.caption).foregroundStyle(.secondary) }
            Group {
                if let meter {
                    slider.soundMeterBelow(meter)
                } else {
                    slider
                }
            }
            if let highSymbol { Image(systemName: highSymbol).font(.caption).foregroundStyle(.secondary) }
            Text(format(dragging ?? value))
                .font(font).foregroundStyle(.secondary)
                .frame(width: 58, alignment: .trailing)
        }
    }

    /// A step snaps the value without drawing tick marks, which crowd the track and look like a meter.
    private var slider: some View {
        Slider(value: Binding(get: { dragging ?? value }, set: { dragging = snap($0) }), in: range, onEditingChanged: finish)
            .labelsHidden()
            .frame(width: width)
    }

    private func snap(_ next: Double) -> Double {
        guard let step, step > 0 else { return next }
        return min(range.upperBound, max(range.lowerBound, (next / step).rounded() * step))
    }

    private func finish(_ editing: Bool) {
        guard !editing, let final = dragging else { return }
        dragging = nil
        if final != value { commit(final) }
    }
}

/// How sound settings read beside their sliders.
enum SoundText {
    /// A level in decibels for a readout: 0 dB, -6 dB, +3 dB, or Off at the bottom.
    static func decibels(_ value: Double, floor: Double = -60) -> String {
        if value <= floor { return "Off" }
        let rounded = (value * 2).rounded() / 2
        let number = rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
        return (rounded > 0 ? "+" : "") + number + " dB"
    }

    /// A slider position from 0 to 1 as decibels, using the curve every Screens level follows.
    static func level(_ value: Double) -> String {
        value <= 0 ? "Off" : decibels(AudioRouting.decibels(value), floor: -200)
    }

    static func milliseconds(_ value: Double) -> String { value <= 0 ? "None" : "\(Int(value.rounded())) ms" }
}
