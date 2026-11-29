import SwiftUI

/// Both sides use the same boundary so transparent artwork reveals the media underneath.
struct TransitionMask: Shape {
    let kind: CueTransition
    let progress: Double
    let inverse: Bool
    let direction: TransitionDirection

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if inverse { path.addRect(rect) }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        switch kind {
        case .wipe:
            path.addPath(direction.wipe(in: rect, progress: progress))
        case .doorWipe:
            let width = rect.width * progress
            path.addRect(CGRect(x: center.x - width / 2, y: rect.minY, width: width, height: rect.height))
        case .iris, .squareWipe:
            let side = (kind == .iris ? hypot(rect.width, rect.height) : max(rect.width, rect.height)) * progress
            let box = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
            if kind == .iris { path.addEllipse(in: box) } else { path.addRect(box) }
        case .randomPixels, .randomSquares:
            addCells(to: &path, rect: rect)
        case .waveDissolve:
            let amplitude = rect.width * 0.12
            let edge = (rect.width + 2 * amplitude) * progress - amplitude
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            for step in 0...48 {
                let y = CGFloat(step) / 48
                let wave = sin((y * 1.5 + progress) * 2 * .pi) * amplitude
                let x = max(0, min(rect.width, edge + wave))
                path.addLine(to: CGPoint(x: rect.minX + x, y: rect.minY + y * rect.height))
            }
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        case .kaleidoscopeWipe:
            let radius = hypot(rect.width, rect.height) / 2
            for spoke in 0..<6 {
                let start = Double(spoke) * 60
                path.move(to: center)
                path.addArc(center: center, radius: radius, startAngle: .degrees(start),
                            endAngle: .degrees(start + 60 * progress), clockwise: false)
                path.closeSubpath()
            }
        default: break
        }
        return path
    }

    private func addCells(to path: inout Path, rect: CGRect) {
        let columns = max(1, min(kind == .randomPixels ? 64 : 12, Int(rect.width)))
        let cell = rect.width / CGFloat(columns)
        guard cell > 0 else { return }
        let rows = max(1, Int(ceil(rect.height / cell)))
        for row in 0..<rows {
            var runStart: Int?
            for column in 0...columns {
                let entered = column < columns && threshold(column: column, row: row) < progress
                if entered && runStart == nil { runStart = column }
                if !entered, let start = runStart {
                    let y = rect.minY + CGFloat(row) * cell
                    path.addRect(CGRect(x: rect.minX + CGFloat(start) * cell, y: y,
                                        width: CGFloat(column - start) * cell, height: min(cell, rect.maxY - y)))
                    runStart = nil
                }
            }
        }
    }

    private func threshold(column: Int, row: Int) -> Double {
        // A stable permutation keeps each cell in place throughout a take and its recording.
        var value = UInt32(column) &* 0x1f123bb5 ^ UInt32(row) &* 0x5f356495
        value ^= value >> 16
        value = value &* 0x85ebca6b
        value ^= value >> 13
        return Double(value) / Double(UInt32.max)
    }
}
