import SwiftUI

/// Where a turn made with the pointer comes to rest.
enum CanvasTurn {
    /// Whole degrees from -180 to 180. Steps turn 15° at a time. Otherwise the quarter turns pull from 3° away, unless free.
    static func settled(_ angle: Double, steps: Bool, free: Bool) -> Double {
        var angle = angle.truncatingRemainder(dividingBy: 360)
        if angle > 180 { angle -= 360 } else if angle < -180 { angle += 360 }
        if steps { return (angle / 15).rounded() * 15 }
        let quarter = (angle / 90).rounded() * 90
        return !free && abs(angle - quarter) <= 3 ? quarter : angle.rounded()
    }
}

/// The round handle that turns the selected object. It stands above the box, or below or inside it when that would leave
/// the canvas, and turns with the object.
struct TurnHandle: View {
    /// The object as it is saved, which decides where the handle stands for the whole drag.
    let object: SlideObject
    /// The angle shown now.
    let angle: Double
    let box: CGSize
    let stage: CGSize
    let turning: GestureState<Bool>
    let turn: (Double, Bool) -> Void
    private static let distance: CGFloat = 26

    private enum Side { case above, below, inside }

    private var side: Side {
        func fits(_ offset: CGFloat) -> Bool {
            let turned = (object.angle ?? 0) * .pi / 180
            let x = object.x * stage.width - offset * sin(turned), y = object.y * stage.height + offset * cos(turned)
            return CGRect(origin: .zero, size: stage).insetBy(dx: 8, dy: 8).contains(CGPoint(x: x, y: y))
        }
        if fits(-box.height / 2 - Self.distance) { return .above }
        return fits(box.height / 2 + Self.distance) ? .below : .inside
    }

    var body: some View {
        let side = side
        let y: CGFloat = switch side { case .above: -Self.distance; case .below: box.height + Self.distance; case .inside: Self.distance }
        let edge: CGFloat = side == .below ? box.height : 0
        ZStack {
            Rectangle().fill(Desk.accent).frame(width: 1.5, height: Self.distance)
                .position(x: box.width / 2, y: (y + edge) / 2).allowsHitTesting(false)
            Image(systemName: "arrow.clockwise").font(.system(size: 9, weight: .bold)).foregroundStyle(Desk.accent)
                .frame(width: 17, height: 17)
                .background(.white, in: Circle())
                .overlay { Circle().strokeBorder(Desk.accent, lineWidth: 1.5) }
                .shadow(color: .black.opacity(0.4), radius: 1.5, y: 0.5)
                .frame(width: 28, height: 28).contentShape(Circle())
                .help("Drag to turn. Hold Shift for steps of 15°.")
                .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("editable-slide"))
                    .updating(turning) { _, active, _ in active = true }
                    .onChanged { turn(pointed($0.location, side), false) }
                    .onEnded { turn(pointed($0.location, side), true) })
                .overlay {
                    if turning.wrappedValue, angle != (object.angle ?? 0) {
                        Text("\(Int(angle))°").font(Desk.font(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2).background(.black.opacity(0.75), in: Capsule())
                            .fixedSize().rotationEffect(.degrees(-angle)).offset(x: 34).allowsHitTesting(false)
                    }
                }
                .position(x: box.width / 2, y: y)
        }
    }

    /// The angle that points the handle at the pointer.
    private func pointed(_ place: CGPoint, _ side: Side) -> Double {
        let across = place.x - object.x * stage.width, down = place.y - object.y * stage.height
        return atan2(down, across) * 180 / .pi + (side == .below ? -90 : 90)
    }
}
