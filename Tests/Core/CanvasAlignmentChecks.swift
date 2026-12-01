import Foundation

/// Build with Apple/Core/*.swift. Checks the eight-handle resize, alignment guides and snapping shared by the slide and theme editors.
@main
struct CanvasAlignmentChecks {
    static func check(_ condition: Bool, _ detail: String) throws {
        if !condition { throw StudioError(detail) }
    }

    static func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-6) -> Bool { abs(a - b) <= tolerance }

    static func main() throws {
        let width = CanvasAlignment.width, height = CanvasAlignment.height
        let box = SlideObject(id: "box", text: "", x: 0.5, y: 0.5, kind: .rectangle, width: 0.25, height: 0.25)
        let bounds = box.canvasBounds(drawnHeight: nil)

        // The right handle moves only the right edge.
        var result = box.resized(CanvasResize(handle: .right, dx: 96, dy: 40), drawnHeight: nil, targets: nil).object
        var after = result.canvasBounds(drawnHeight: nil)
        try check(near(after.minX, bounds.minX) && near(after.maxX, bounds.maxX + 96) && after.minY == bounds.minY && after.maxY == bounds.maxY,
                  "The right handle should keep the left edge and the height.")

        // A corner keeps the opposite corner in place.
        result = box.resized(CanvasResize(handle: .topLeft, dx: -50, dy: -30), drawnHeight: nil, targets: nil).object
        after = result.canvasBounds(drawnHeight: nil)
        try check(near(after.maxX, bounds.maxX) && near(after.maxY, bounds.maxY) && near(after.minX, bounds.minX - 50) && near(after.minY, bounds.minY - 30),
                  "The top-left handle should keep the bottom-right corner.")

        // Every handle keeps its opposite point, including on a rotated object.
        var turned = box
        turned.angle = 30
        for handle in CanvasHandle.allCases {
            let change = CanvasResize(handle: handle, dx: 37, dy: -23)
            let next = turned.resized(change, drawnHeight: nil, targets: nil).object
            try check(near(anchor(of: turned, opposite: handle).x, anchor(of: next, opposite: handle).x, 1e-3)
                      && near(anchor(of: turned, opposite: handle).y, anchor(of: next, opposite: handle).y, 1e-3),
                      "The \(handle.rawValue) handle should keep the opposite point of a rotated object in place.")
        }

        // From the center, both sides move and the center stays.
        result = box.resized(CanvasResize(handle: .right, dx: 50, dy: 0, fromCenter: true), drawnHeight: nil, targets: nil).object
        try check(result.x == box.x && near(result.boxWidth * width, box.boxWidth * width + 100), "A resize from the center should grow both sides.")

        // Kept proportions follow the larger change and keep the anchor.
        result = box.resized(CanvasResize(handle: .bottomRight, dx: 120, dy: 10, proportional: true), drawnHeight: nil, targets: nil).object
        after = result.canvasBounds(drawnHeight: nil)
        try check(near((after.maxX - after.minX) / (after.maxY - after.minY), (bounds.maxX - bounds.minX) / (bounds.maxY - bounds.minY))
                  && near(after.minX, bounds.minX) && near(after.minY, bounds.minY), "A proportional corner drag should keep the shape and the top-left corner.")

        // Dragging past the opposite side stops at the smallest size.
        result = box.resized(CanvasResize(handle: .right, dx: -5000, dy: 0), drawnHeight: nil, targets: nil).object
        try check(near(result.boxWidth, 0.01) && near(result.canvasBounds(drawnHeight: nil).minX, bounds.minX), "A collapsed resize should keep the anchor.")

        // A free corner drag can keep growing down after the center hits the right edge.
        var atEdge = box
        atEdge.x = 0.94
        let fixedCorner = anchor(of: atEdge, opposite: .bottomRight)
        result = atEdge.resized(CanvasResize(handle: .bottomRight, dx: 0.6 * width, dy: 80), drawnHeight: nil, targets: nil).object
        var remaining = anchor(of: result, opposite: .bottomRight)
        try check(near(result.x, 1) && near(remaining.x, fixedCorner.x) && near(remaining.y, fixedCorner.y)
                  && near(result.boxHeight * height, box.boxHeight * height + 80), "Hitting the canvas edge must hold the opposite corner and allow free travel on the other axis.")

        atEdge.angle = 30
        let rotatedAnchor = anchor(of: atEdge, opposite: .right)
        result = atEdge.resized(CanvasResize(handle: .right, dx: width, dy: height), drawnHeight: nil, targets: nil).object
        remaining = anchor(of: result, opposite: .right)
        try check(near(result.x, 1) && near(remaining.x, rotatedAnchor.x) && near(remaining.y, rotatedAnchor.y),
                  "A rotated object's fixed side must stay in place when its center reaches the edge.")

        // Reaching either size limit should preserve the original aspect ratio.
        var tall = box
        tall.width = 0.1
        tall.height = 1
        let grown = tall.resized(CanvasResize(handle: .right, dx: width, dy: 0, proportional: true, fromCenter: true), drawnHeight: nil, targets: nil).object
        let shrunk = tall.resized(CanvasResize(handle: .top, dx: 0, dy: 2 * height, proportional: true), drawnHeight: nil, targets: nil).object
        try check(near(grown.boxHeight, 2) && near(grown.boxWidth, 0.2) && grown.x == tall.x && grown.y == tall.y,
                  "A proportional centered resize must stop both dimensions when one reaches its maximum.")
        try check(near(shrunk.boxWidth, 0.01) && near(shrunk.boxHeight, 0.1)
                  && near(anchor(of: shrunk, opposite: .top).y, anchor(of: tall, opposite: .top).y),
                  "A proportional resize must stop both dimensions when one reaches its minimum.")

        // Text at its natural height keeps it from the side and gets a height from the top or bottom.
        let words = SlideObject(id: "words", text: "Amazing grace", x: 0.5, y: 0.3, width: 0.5)
        let side = words.resized(CanvasResize(handle: .left, dx: -100, dy: 0, proportional: true), drawnHeight: 120, targets: nil).object
        try check(side.height == nil && side.y == words.y, "A side handle should leave natural-height text at its natural height.")
        let bottom = words.resized(CanvasResize(handle: .bottom, dx: 0, dy: 60), drawnHeight: 120, targets: nil).object
        try check(near(bottom.boxHeight * height, 180) && near(bottom.y * height - 90, words.y * height - 60),
                  "A bottom handle should give natural-height text a height and keep its top edge.")

        // A resized edge snaps to another object's edge and reports the guide.
        let neighbor = SlideObject(id: "neighbor", text: "", x: 0.82, y: 0.5, kind: .ellipse, width: 0.1, height: 0.1)
        let slide = StudioSlide(id: "slide", label: "Test", theme: .ink, objects: [box, neighbor, words], triggersTheme: false)
        let all = CanvasGuideOptions(centers: true, edges: true)
        let targets = CanvasTargets(slide: slide, excluding: [box.id], options: all, drawnHeights: [words.id: 120])
        let neighborLeft = neighbor.canvasBounds(drawnHeight: nil).minX
        let snapped = box.resized(CanvasResize(handle: .right, dx: neighborLeft - bounds.maxX - 9, dy: 0), drawnHeight: nil, targets: targets)
        try check(near(snapped.object.canvasBounds(drawnHeight: nil).maxX, neighborLeft), "The right edge should snap to the neighbor's left edge.")
        try check(snapped.guides.contains { $0.orientation == .vertical && near($0.position, neighborLeft) && $0.objectIDs == [neighbor.id] },
                  "The resize should report the neighbor's edge guide.")
        let unsnapped = box.resized(CanvasResize(handle: .right, dx: neighborLeft - bounds.maxX - 9, dy: 0), drawnHeight: nil, targets: nil)
        try check(near(unsnapped.object.canvasBounds(drawnHeight: nil).maxX, neighborLeft - 9) && unsnapped.guides.isEmpty, "A free resize should not snap.")

        // A dragged object's center snaps to the slide's center, with a full-height guide.
        let index = slide.objects.firstIndex { $0.id == box.id }!
        let centered = slide.placement(moving: [index], primary: box, dx: 0.004, dy: 0.15, options: all, drawnHeights: [:])
        try check(near(centered.dx, 0), "A center within reach should snap to the slide center.")
        try check(centered.guides.contains { $0.orientation == .vertical && $0.position == width / 2 && $0.start == 0 && $0.end == height && $0.onSlide && $0.objectIDs == [words.id] },
                  "The slide center guide should cross the whole slide.")

        // A dragged object's bottom lines up with a neighbor's bottom.
        let neighborBottom = neighbor.canvasBounds(drawnHeight: nil).maxY
        let aim = (neighborBottom - bounds.maxY + 7) / height
        let lined = slide.placement(moving: [index], primary: box, dx: 0.2, dy: aim, options: CanvasGuideOptions(edges: true), drawnHeights: [:])
        try check(near(bounds.maxY + lined.dy * height, neighborBottom), "The bottom edge should snap to the neighbor's bottom edge.")
        try check(lined.guides.contains { $0.orientation == .horizontal && near($0.position, neighborBottom) && $0.objectIDs == [neighbor.id] },
                  "The edge guide should name the neighbor.")

        // Natural-height text uses its drawn height for its edges.
        let textBottom = words.y * height + 60
        let byText = slide.placement(moving: [index], primary: box, dx: 0.1, dy: (textBottom - bounds.minY + 5) / height,
                                     options: CanvasGuideOptions(edges: true), drawnHeights: [words.id: 120])
        try check(near(bounds.minY + byText.dy * height, textBottom), "The top edge should snap to the drawn bottom of natural-height text.")

        let textTargets = CanvasTargets(slide: slide, excluding: [words.id], options: all, drawnHeights: [:])
        let widthChange = neighborLeft - words.canvasBounds(drawnHeight: 120).maxX
        let reflow = words.resized(CanvasResize(handle: .right, dx: widthChange, dy: 0), drawnHeight: 120, targets: textTargets) { _ in 60 }
        try check(reflow.guides.contains { $0.orientation == .vertical && $0.objectIDs.contains(neighbor.id) && near($0.start, words.y * height - 30) },
                  "A guide beside resized text should start at its new wrapped height.")

        // Without guides or a grid, objects move freely. With the grid, the center snaps to a grid line.
        let free = slide.placement(moving: [index], primary: box, dx: 0.004, dy: 0, options: .free, drawnHeights: [:])
        try check(free.dx == 0.004 && free.guides.isEmpty, "Free placement should not snap.")
        let grid = slide.placement(moving: [index], primary: box, dx: 0.124 - box.x, dy: 0, options: CanvasGuideOptions(gridSpacing: 120), drawnHeights: [:])
        try check(near(box.x + grid.dx, 0.125), "Grid placement should snap the center to a grid line.")

        // Guide records report positions as fractions of the slide.
        let record = centered.guides.first { $0.orientation == .vertical }!.record
        try check(record["position"] as? Double == 0.5 && record["orientation"] as? String == "vertical" && record["slide"] as? Bool == true,
                  "Guide records should use fractions and mark slide lines.")

        print("Canvas alignment checks passed.")
    }

    /// The point opposite a handle, in canvas pixels, after rotation.
    static func anchor(of object: SlideObject, opposite handle: CanvasHandle) -> (x: Double, y: Double) {
        let size = object.canvasSize(drawnHeight: nil)
        let radians = (object.angle ?? 0) * .pi / 180
        let localX = -handle.x * size.width / 2, localY = -handle.y * size.height / 2
        return (object.x * CanvasAlignment.width + localX * cos(radians) - localY * sin(radians),
                object.y * CanvasAlignment.height + localX * sin(radians) + localY * cos(radians))
    }
}
