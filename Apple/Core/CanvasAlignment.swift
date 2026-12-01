import Foundation

/// Geometry for moving and resizing objects on the slide and theme canvases.
/// Distances are canvas pixels on the 1920 × 1080 slide, so a guide pulls from the same distance at any editor size,
/// and a chatbot's drag lands exactly where the same drag with the pointer would.
enum CanvasAlignment {
    static let width = 1920.0
    static let height = 1080.0
    /// How close an edge or center must come to a guide before it snaps.
    static let reach = 16.0
    /// Lines closer than this count as lined up and are drawn.
    static let tolerance = 0.5
    /// How close an object's center must come to a grid line or the canvas center before it snaps to the grid.
    static let gridReach = 12.0

    /// The nearest grid line or canvas center within reach of a center position, as a fraction of the slide.
    static func gridPosition(_ value: Double, along length: Double, spacing: Double) -> Double? {
        let reach = gridReach / length
        if abs(value - 0.5) < reach { return 0.5 }
        let step = spacing / length
        let nearest = (value / step).rounded() * step
        return abs(nearest - value) < reach ? min(1, max(0, nearest)) : nil
    }
}

/// Which lines pull a dragged object into place. All off means the object moves freely.
struct CanvasGuideOptions: Equatable {
    /// Line up centers with the slide's center and with other objects' centers.
    var centers = false
    /// Line up edges with the slide's edges and with other objects' edges.
    var edges = false
    /// Grid spacing in canvas pixels when objects snap to the grid.
    var gridSpacing: Double?

    static let free = CanvasGuideOptions()
    var usesGuides: Bool { centers || edges }
}

/// An object's upright extent in canvas pixels. A rotated object uses the box that encloses it.
struct CanvasBox: Equatable {
    var minX: Double
    var minY: Double
    var maxX: Double
    var maxY: Double

    var midX: Double { (minX + maxX) / 2 }
    var midY: Double { (minY + maxY) / 2 }

    static let slide = CanvasBox(minX: 0, minY: 0, maxX: CanvasAlignment.width, maxY: CanvasAlignment.height)

    func offset(_ dx: Double, _ dy: Double) -> CanvasBox {
        CanvasBox(minX: minX + dx, minY: minY + dy, maxX: maxX + dx, maxY: maxY + dy)
    }

    func union(_ other: CanvasBox) -> CanvasBox {
        CanvasBox(minX: min(minX, other.minX), minY: min(minY, other.minY), maxX: max(maxX, other.maxX), maxY: max(maxY, other.maxY))
    }
}

/// A line that a moving or resized object has lined up with. The editor draws it, and the drag and resize commands report it.
struct CanvasGuide: Equatable {
    enum Orientation: String { case vertical, horizontal }

    var orientation: Orientation
    /// Canvas pixels from the left edge for a vertical line, or from the top edge for a horizontal one.
    var position: Double
    /// Where the line starts and ends along its length, in canvas pixels.
    var start: Double
    var end: Double
    /// The other objects on this line.
    var objectIDs: [String]
    /// The line is also the slide's center or one of its edges.
    var onSlide: Bool

    var record: JSONRecord {
        let length = orientation == .vertical ? CanvasAlignment.height : CanvasAlignment.width
        return ["orientation": orientation.rawValue,
         "position": position / (orientation == .vertical ? CanvasAlignment.width : CanvasAlignment.height),
         "start": start / length, "end": end / length,
         "object_ids": objectIDs, "slide": onSlide]
    }

    static let schema = CommandField.structure([
        CommandField("orientation", "string", "A vertical line lines up left edges, centers or right edges. A horizontal line lines up tops, middles or bottoms.",
                     choices: ["vertical", "horizontal"]),
        CommandField("position", "number", "Where the line crosses the slide, as a fraction of its width for a vertical line or its height for a horizontal one."),
        CommandField("start", "number", "Start of the guide along its length, measured from the top for a vertical guide or the left for a horizontal guide, as a fraction of that canvas dimension."),
        CommandField("end", "number", "End of the guide in the same units as start."),
        CommandField("object_ids", "array", "Other objects whose center or edge is on this line.", items: ["type": "string"]),
        CommandField("slide", "boolean", "The line is the slide’s center or one of its edges.")
    ])
}

/// One of the eight handles around a selected object.
enum CanvasHandle: String, CaseIterable {
    case topLeft = "top_left", top, topRight = "top_right", right, bottomRight = "bottom_right", bottom, bottomLeft = "bottom_left", left

    /// Corner handles draw last so they stay on top when an element is small.
    static func handles(for kind: SlideElementKind, width: Double, height: Double) -> [CanvasHandle] {
        if kind == .line { return [.left, .right] }
        let sides: [CanvasHandle] = [.top, .right, .bottom, .left]
        return sides.filter { ($0.x != 0 || width >= 24) && ($0.y != 0 || height >= 24) }
            + [.topLeft, .topRight, .bottomRight, .bottomLeft]
    }

    /// −1 for a handle on the left side, 1 on the right side and 0 in the middle.
    var x: Double {
        switch self {
        case .topLeft, .left, .bottomLeft: -1
        case .top, .bottom: 0
        case .topRight, .right, .bottomRight: 1
        }
    }

    /// −1 for a handle on the top side, 1 on the bottom side and 0 in the middle.
    var y: Double {
        switch self {
        case .topLeft, .top, .topRight: -1
        case .left, .right: 0
        case .bottomLeft, .bottom, .bottomRight: 1
        }
    }
}

/// A drag of one handle. Distances are canvas pixels.
struct CanvasResize {
    var handle: CanvasHandle
    var dx: Double
    var dy: Double
    var proportional = false
    /// Grow or shrink both opposite sides together, keeping the center in place.
    var fromCenter = false
}

/// Where dragged objects land: the change in center as fractions of the slide, and the lines they now share.
struct CanvasPlacement {
    var dx: Double
    var dy: Double
    var guides: [CanvasGuide]
}

/// The lines on a slide that a moving object can line up with.
struct CanvasTargets {
    fileprivate struct Line {
        var position: Double
        var center: Bool
        var box: CanvasBox
        var objectID: String?
    }

    let options: CanvasGuideOptions
    private var vertical: [Line] = []
    private var horizontal: [Line] = []

    /// Collects the slide's center and edges and every other visible object's center and edges, as the options allow.
    /// Text drawn at its natural height uses the height the editor drew, keyed by object ID, in canvas pixels.
    init(slide: StudioSlide, excluding moving: Set<String>, options: CanvasGuideOptions, drawnHeights: [String: Double]) {
        self.options = options
        var boxes: [(CanvasBox, String?)] = [(.slide, nil)]
        for object in slide.objects where !moving.contains(object.id) && object.hidden != true {
            boxes.append((object.canvasBounds(drawnHeight: drawnHeights[object.id]), object.id))
        }
        for (box, id) in boxes {
            if options.edges {
                vertical += [Line(position: box.minX, center: false, box: box, objectID: id), Line(position: box.maxX, center: false, box: box, objectID: id)]
                horizontal += [Line(position: box.minY, center: false, box: box, objectID: id), Line(position: box.maxY, center: false, box: box, objectID: id)]
            }
            if options.centers {
                vertical.append(Line(position: box.midX, center: true, box: box, objectID: id))
                horizontal.append(Line(position: box.midY, center: true, box: box, objectID: id))
            }
        }
    }

    /// Offsets in canvas pixels that line a moving box up with the nearest guide on each axis, or nil where none is in reach.
    func snap(moving box: CanvasBox) -> (dx: Double?, dy: Double?) {
        let lines = candidates(box)
        return (offset(lines.vertical, vertical), offset(lines.horizontal, horizontal))
    }

    /// The guides a moving box sits on.
    func guides(moving box: CanvasBox) -> [CanvasGuide] {
        let lines = candidates(box)
        return guides(.vertical, lines.vertical, box) + guides(.horizontal, lines.horizontal, box)
    }

    /// The offset that brings a resized edge onto the nearest edge or slide center in reach.
    func snap(edge: Double, orientation: CanvasGuide.Orientation) -> Double? {
        offset([(edge, false)], orientation == .vertical ? vertical : horizontal)
    }

    /// The guides a resized box's moving edges sit on.
    func guides(resized box: CanvasBox, movingX: Double?, movingY: Double?) -> [CanvasGuide] {
        guides(.vertical, movingX.map { [($0, false)] } ?? [], box) + guides(.horizontal, movingY.map { [($0, false)] } ?? [], box)
    }

    private func candidates(_ box: CanvasBox) -> (vertical: [(Double, Bool)], horizontal: [(Double, Bool)]) {
        var vertical: [(Double, Bool)] = [], horizontal: [(Double, Bool)] = []
        if options.edges {
            vertical += [(box.minX, false), (box.maxX, false)]
            horizontal += [(box.minY, false), (box.maxY, false)]
        }
        if options.centers {
            vertical.append((box.midX, true))
            horizontal.append((box.midY, true))
        }
        return (vertical, horizontal)
    }

    /// Centers line up with centers. Edges line up with edges and with the slide's center.
    private func matches(_ center: Bool, _ line: Line) -> Bool {
        center ? line.center : (!line.center || line.objectID == nil)
    }

    private func offset(_ candidates: [(Double, Bool)], _ lines: [Line]) -> Double? {
        var best: Double?
        for (value, center) in candidates {
            for line in lines where matches(center, line) {
                let distance = line.position - value
                if abs(distance) <= CanvasAlignment.reach, abs(distance) < abs(best ?? .infinity) { best = distance }
            }
        }
        return best
    }

    private func guides(_ orientation: CanvasGuide.Orientation, _ candidates: [(Double, Bool)], _ box: CanvasBox) -> [CanvasGuide] {
        let lines = orientation == .vertical ? vertical : horizontal
        var result: [CanvasGuide] = []
        for line in lines where candidates.contains(where: { abs($0.0 - line.position) <= CanvasAlignment.tolerance && matches($0.1, line) }) {
            // A slide line crosses the whole slide. A line shared with an object runs from one object to the other.
            let span = line.objectID == nil
                ? (orientation == .vertical ? (0, CanvasAlignment.height) : (0, CanvasAlignment.width))
                : (orientation == .vertical ? (min(box.minY, line.box.minY), max(box.maxY, line.box.maxY))
                                            : (min(box.minX, line.box.minX), max(box.maxX, line.box.maxX)))
            if let index = result.firstIndex(where: { abs($0.position - line.position) <= CanvasAlignment.tolerance }) {
                result[index].start = min(result[index].start, span.0)
                result[index].end = max(result[index].end, span.1)
                if let id = line.objectID, !result[index].objectIDs.contains(id) { result[index].objectIDs.append(id) }
                if line.objectID == nil { result[index].onSlide = true }
            } else {
                result.append(CanvasGuide(orientation: orientation, position: line.position, start: span.0, end: span.1,
                                          objectIDs: line.objectID.map { [$0] } ?? [], onSlide: line.objectID == nil))
            }
        }
        return result
    }
}

extension SlideObject {
    /// Scrolling and text-fitting modes have a fixed box. Container sizing always follows the words.
    var usesNaturalCanvasHeight: Bool {
        guard elementKind == .text, styling.choice("scroll_direction", TextScrollDirection.none) == .none else { return false }
        let scaling = styling.choice("scaling", TextScaling.none)
        return scaling == .container || (scaling == .none && height == nil)
    }

    /// The object's upright size in canvas pixels, with wrapped text measured by the shared renderer.
    func canvasSize(drawnHeight: Double?) -> (width: Double, height: Double) {
        let storedHeight = boxHeight * CanvasAlignment.height
        return (boxWidth * CanvasAlignment.width, usesNaturalCanvasHeight ? drawnHeight ?? storedHeight : storedHeight)
    }

    func canvasBounds(drawnHeight: Double?) -> CanvasBox {
        let size = canvasSize(drawnHeight: drawnHeight)
        let radians = (angle ?? 0) * .pi / 180
        let halfWidth = (abs(size.width * cos(radians)) + abs(size.height * sin(radians))) / 2
        let halfHeight = (abs(size.width * sin(radians)) + abs(size.height * cos(radians))) / 2
        let x = x * CanvasAlignment.width, y = y * CanvasAlignment.height
        return CanvasBox(minX: x - halfWidth, minY: y - halfHeight, maxX: x + halfWidth, maxY: y + halfHeight)
    }

    /// The object after one of its handles is dragged. The opposite side or corner stays where it was, unless the resize is from the center.
    /// Text at its natural height keeps it when only its width changes. Rotated objects resize along their own sides and do not snap.
    func resized(_ change: CanvasResize, drawnHeight: Double?, targets: CanvasTargets?,
                 remeasureHeight: ((SlideObject) -> Double?)? = nil) -> (object: SlideObject, guides: [CanvasGuide]) {
        let width = CanvasAlignment.width, height = CanvasAlignment.height
        let start = canvasSize(drawnHeight: drawnHeight)
        let w0 = max(1, start.width), h0 = max(1, start.height)
        let hx = change.handle.x, hy = change.handle.y
        let radians = (angle ?? 0) * .pi / 180
        // The pointer's travel measured along the object's own sides.
        let along = change.dx * cos(radians) + change.dy * sin(radians)
        let across = -change.dx * sin(radians) + change.dy * cos(radians)
        let growth = change.fromCenter ? 2.0 : 1.0
        let widths = 0.01 * width...2 * width, heights = 0.01 * height...2 * height
        let setsHeight = !usesNaturalCanvasHeight || hy != 0
        let proportional = change.proportional && setsHeight
        var w = hx == 0 ? w0 : clamp(w0 + growth * hx * along, widths)
        var h = hy == 0 ? h0 : clamp(h0 + growth * hy * across, heights)
        if proportional {
            if hx != 0, hy != 0 {
                if abs(w / w0 - 1) >= abs(h / h0 - 1) { h = h0 * w / w0 } else { w = w0 * h / h0 }
            } else if hx != 0 {
                h = h0 * w / w0
            } else {
                w = w0 * h / h0
            }
        }

        let centerX = x * width, centerY = y * height
        let upright = abs(angle ?? 0) < 0.001
        let snapping = upright && !change.fromCenter ? targets : nil
        if let snapping {
            let left = centerX - w0 / 2, right = centerX + w0 / 2, top = centerY - h0 / 2, bottom = centerY + h0 / 2
            func snappedWidth() -> (value: Double, distance: Double)? {
                guard hx != 0 else { return nil }
                let edge = hx > 0 ? left + w : right - w
                guard let distance = snapping.snap(edge: edge, orientation: .vertical) else { return nil }
                return (hx > 0 ? edge + distance - left : right - edge - distance, abs(distance))
            }
            func snappedHeight() -> (value: Double, distance: Double)? {
                guard hy != 0 else { return nil }
                let edge = hy > 0 ? top + h : bottom - h
                guard let distance = snapping.snap(edge: edge, orientation: .horizontal) else { return nil }
                return (hy > 0 ? edge + distance - top : bottom - edge - distance, abs(distance))
            }
            let snapX = snappedWidth(), snapY = snappedHeight()
            if proportional {
                // Keep the proportions by snapping whichever moving edge is closer to a guide.
                if let snapX, snapX.distance <= snapY?.distance ?? .infinity {
                    w = snapX.value
                    h = h0 * w / w0
                } else if let snapY {
                    h = snapY.value
                    w = w0 * h / h0
                }
            } else {
                if let snapX { w = snapX.value }
                if let snapY { h = snapY.value }
            }
        }
        if proportional {
            // Both dimensions must accept the same scale, including after snapping.
            let smallest = max(widths.lowerBound / w0, heights.lowerBound / h0)
            let largest = min(widths.upperBound / w0, heights.upperBound / h0)
            if smallest <= largest {
                let scale = clamp(w / w0, smallest...largest)
                w = w0 * scale
                h = h0 * scale
            }
        }
        w = clamp(w, widths)
        h = clamp(h, heights)

        // Limit the resize itself when its center reaches a canvas edge. Moving the
        // center separately would shift the side or corner that was meant to stay put.
        let shiftAlong = change.fromCenter ? 0 : hx * (w - w0) / 2
        let shiftAcross = change.fromCenter || !setsHeight ? 0 : hy * (h - h0) / 2
        let shiftX = (shiftAlong * cos(radians) - shiftAcross * sin(radians)) / width
        let shiftY = (shiftAlong * sin(radians) + shiftAcross * cos(radians)) / height
        func allowedFraction(from origin: Double, by shift: Double) -> Double {
            if shift > 0 { return min(1, (1 - origin) / shift) }
            if shift < 0 { return min(1, -origin / shift) }
            return 1
        }
        var xFraction = allowedFraction(from: x, by: shiftX)
        var yFraction = allowedFraction(from: y, by: shiftY)
        if proportional || radians != 0 {
            // Rotated sides affect both axes; a proportional resize also has just one scale.
            let fraction = min(xFraction, yFraction)
            xFraction = fraction
            yFraction = fraction
        }
        var next = self
        next.x = clamp(x + shiftX * xFraction, 0...1)
        next.y = clamp(y + shiftY * yFraction, 0...1)
        next.width = clamp((w0 + (w - w0) * xFraction) / width, 0.01...2)
        if setsHeight {
            next.height = clamp((h0 + (h - h0) * yFraction) / height, 0.01...2)
            // A vertical handle explicitly sizes a text container that previously followed its contents.
            if usesNaturalCanvasHeight, styling.choice("scaling", TextScaling.none) == .container {
                next.style?.set("scaling", .text(TextScaling.none.rawValue))
            }
        }

        guard let snapping else { return (next, []) }
        // Changing a text box's width can rewrap its words and change the span of its guide.
        let finalHeight = next.usesNaturalCanvasHeight && next.boxWidth != boxWidth ? remeasureHeight?(next) : nil
        let box = next.canvasBounds(drawnHeight: finalHeight ?? drawnHeight)
        let movingX = hx == 0 ? nil : (hx > 0 ? box.maxX : box.minX)
        let movingY = hy == 0 ? nil : (hy > 0 ? box.maxY : box.minY)
        return (next, snapping.guides(resized: box, movingX: movingX, movingY: movingY))
    }
}

extension StudioSlide {
    /// Where objects land when dragged by a distance given as fractions of the slide. Centers stay on the slide.
    /// The nearest guide or grid line in reach pulls the primary object or group into line on each axis.
    func placement(moving members: [Int], primary: SlideObject, dx: Double, dy: Double,
                   options: CanvasGuideOptions, drawnHeights: [String: Double], constrainAxis: Bool = false) -> CanvasPlacement {
        let width = CanvasAlignment.width, height = CanvasAlignment.height
        let horizontal = abs(dx * width) >= abs(dy * height)
        let allowX = !constrainAxis || horizontal
        let allowY = !constrainAxis || !horizontal
        var shift = constrainedMove(members, dx: allowX ? dx : 0, dy: allowY ? dy : 0)
        guard options.usesGuides || options.gridSpacing != nil, !members.isEmpty else { return CanvasPlacement(dx: shift.x, dy: shift.y, guides: []) }
        let start = members.map { objects[$0].canvasBounds(drawnHeight: drawnHeights[objects[$0].id]) }.reduce(nil) { $0?.union($1) ?? $1 }!
        let targets = options.usesGuides
            ? CanvasTargets(slide: self, excluding: Set(members.map { objects[$0].id }), options: options, drawnHeights: drawnHeights) : nil
        let guide: (dx: Double?, dy: Double?) = targets?.snap(moving: start.offset(shift.x * width, shift.y * height)) ?? (nil, nil)
        let gridX = options.gridSpacing.flatMap { CanvasAlignment.gridPosition(primary.x + shift.x, along: width, spacing: $0) }
        let gridY = options.gridSpacing.flatMap { CanvasAlignment.gridPosition(primary.y + shift.y, along: height, spacing: $0) }
        var x = shift.x, y = shift.y
        // Whichever pull is nearer wins on each axis. A tie goes to the grid, which lands on an exact position.
        if let offset = guide.dx, abs(offset) < abs(((gridX ?? .infinity) - primary.x - x) * width) { x += offset / width } else if let gridX { x = gridX - primary.x }
        if let offset = guide.dy, abs(offset) < abs(((gridY ?? .infinity) - primary.y - y) * height) { y += offset / height } else if let gridY { y = gridY - primary.y }
        shift = constrainedMove(members, dx: allowX ? x : 0, dy: allowY ? y : 0)
        return CanvasPlacement(dx: shift.x, dy: shift.y, guides: targets?.guides(moving: start.offset(shift.x * width, shift.y * height)) ?? [])
    }
}

private func clamp(_ value: Double, _ range: ClosedRange<Double>) -> Double {
    min(range.upperBound, max(range.lowerBound, value))
}
