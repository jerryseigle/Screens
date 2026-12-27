import Foundation

/// Reads two hand signs from where a person's hands, head and shoulders are in each picture: a hand circling, and a hand
/// tapping the top of the head. Plain geometry, with no camera or picture of its own, so the checks and every platform use
/// the same rules.
struct HandSignReader {
    enum Sign: String { case circle, headTap = "head_tap" }
    struct Point: Equatable { var x, y: Double }

    /// One picture's points, from 0 to 1 across and down with x stretched by the picture's shape so distances are even.
    struct Pose {
        var head: Point
        var leftShoulder: Point
        var rightShoulder: Point
        var hands: [Point?]

        var width: Double { max(0.02, hypot(leftShoulder.x - rightShoulder.x, leftShoulder.y - rightShoulder.y)) }
        var middle: Point { Point(x: (leftShoulder.x + rightShoulder.x) / 2, y: (leftShoulder.y + rightShoulder.y) / 2) }
    }

    /// Hands by when they were seen, measured from the shoulders in shoulder widths, so distance and walking don't matter.
    private var trail: [[(time: Double, at: Point, onHead: Bool)]] = [[], []]
    private var quietUntil = 0.0

    /// Takes one picture and says which sign was finished in it, if any.
    mutating func see(_ pose: Pose, at time: Double) -> Sign? {
        let width = pose.width, middle = pose.middle
        // The head's top is above the nose by about half a shoulder's width.
        let top = Point(x: (pose.head.x - middle.x) / width, y: (pose.head.y - middle.y) / width - 0.35)
        for side in trail.indices {
            trail[side].removeAll { time - $0.time > 2.2 }
            guard pose.hands.indices.contains(side), let hand = pose.hands[side] else { continue }
            let at = Point(x: (hand.x - middle.x) / width, y: (hand.y - middle.y) / width)
            trail[side].append((time, at, hypot(at.x - top.x, at.y - top.y) < 0.55 && at.y < top.y + 0.35))
        }
        guard time >= quietUntil else { return nil }
        for side in trail.indices {
            let sign: Sign? = isOnHead(trail[side], time) ? .headTap : isCircling(trail[side], time) ? .circle : nil
            if let sign {
                // One sign is one request. The hand has to come down, or start again, for another.
                quietUntil = time + 3
                trail = [[], []]
                return sign
            }
        }
        return nil
    }

    /// On the top of the head for most of the last 0.7 seconds, whether it taps or rests there.
    private func isOnHead(_ trail: [(time: Double, at: Point, onHead: Bool)], _ time: Double) -> Bool {
        let recent = trail.filter { time - $0.time <= 0.8 }
        guard let first = recent.first, time - first.time >= 0.65, recent.count >= 5, recent.last?.onHead == true else { return false }
        return Double(recent.filter(\.onHead).count) >= Double(recent.count) * 0.65
    }

    /// Around the same middle about one and a half times, one way, in a round path and not a wave or a clap.
    private func isCircling(_ trail: [(time: Double, at: Point, onHead: Bool)], _ time: Double) -> Bool {
        guard trail.count >= 9, let last = trail.last, last.at.y < 1.1 else { return false }
        let points = trail.map(\.at)
        let left = points.map(\.x).min()!, right = points.map(\.x).max()!, top = points.map(\.y).min()!, bottom = points.map(\.y).max()!
        let across = right - left, down = bottom - top
        guard across > 0.22, down > 0.22, across < 2.4, down < 2.4, max(across, down) / min(across, down) < 2.6 else { return false }
        let middle = Point(x: (left + right) / 2, y: (top + bottom) / 2)
        // As a circle seen from the front, with an oval evened out.
        let around = points.map { Point(x: ($0.x - middle.x) / across, y: ($0.y - middle.y) / down) }
        let radii = around.map { hypot($0.x, $0.y) }, mean = radii.reduce(0, +) / Double(radii.count)
        guard Double(radii.filter { $0 > mean * 0.55 && $0 < mean * 1.5 }.count) >= Double(radii.count) * 0.8 else { return false }
        var turned = 0.0, against = 0.0, area = 0.0
        for (one, next) in zip(around, around.dropFirst()) {
            var step = atan2(next.y, next.x) - atan2(one.y, one.x)
            if step > .pi { step -= 2 * .pi } else if step < -.pi { step += 2 * .pi }
            turned += step
            against += abs(step)
            area += (one.x * next.y - next.x * one.y) / 2
        }
        // A strumming or waving arm goes around too, but in a thin line that holds little inside.
        let rounds = abs(turned) / (2 * .pi)
        return rounds > 1.4 && abs(turned) > against * 0.8 && abs(area) / rounds > 0.5
    }
}
