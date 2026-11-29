import SwiftUI

extension TransitionDirection {
    func offset(in size: CGSize) -> CGSize {
        switch self {
        case .topLeft: CGSize(width: -size.width, height: -size.height)
        case .top: CGSize(width: 0, height: -size.height)
        case .topRight: CGSize(width: size.width, height: -size.height)
        case .left: CGSize(width: -size.width, height: 0)
        case .center: .zero
        case .right: CGSize(width: size.width, height: 0)
        case .bottomLeft: CGSize(width: -size.width, height: size.height)
        case .bottom: CGSize(width: 0, height: size.height)
        case .bottomRight: CGSize(width: size.width, height: size.height)
        }
    }

    /// Intersect the picture boundary with the advancing edge of the wipe.
    func wipe(in rect: CGRect, progress: CGFloat) -> Path {
        if self == .center {
            return Path(rect.insetBy(dx: rect.width * (1 - progress) / 2,
                                     dy: rect.height * (1 - progress) / 2))
        }
        let origin = offset(in: CGSize(width: 1, height: 1))
        let span = abs(origin.width) + abs(origin.height)
        func distance(_ point: CGPoint) -> CGFloat {
            0.5 - ((point.x - 0.5) * origin.width + (point.y - 0.5) * origin.height) / span
        }
        func actual(_ point: CGPoint) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * point.x, y: rect.minY + rect.height * point.y)
        }
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
        var points: [CGPoint] = []
        var previous = corners[3]
        for point in corners {
            let previousDistance = distance(previous)
            let currentDistance = distance(point)
            if (previousDistance <= progress) != (currentDistance <= progress) {
                let t = (progress - previousDistance) / (currentDistance - previousDistance)
                points.append(actual(CGPoint(x: previous.x + t * (point.x - previous.x),
                                              y: previous.y + t * (point.y - previous.y))))
            }
            if currentDistance <= progress { points.append(actual(point)) }
            previous = point
        }
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        return path
    }
}

/// Moving rectangular panels can leave two uncovered corners on a diagonal push.
struct PanelComplement: Shape {
    var panels: [CGRect]

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        for panel in panels {
            let visible = panel.intersection(rect)
            if !visible.isNull { path.addRect(visible) }
        }
        return path
    }
}
