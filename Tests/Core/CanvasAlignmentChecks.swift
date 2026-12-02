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

        // Equal spacing: a third box in a row snaps so its gap matches the gap between the first two.
        let first = SlideObject(id: "first", text: "", x: 0.15, y: 0.8, kind: .rectangle, width: 0.1, height: 0.1)
        let second = SlideObject(id: "second", text: "", x: 0.35, y: 0.8, kind: .rectangle, width: 0.1, height: 0.1)
        let third = SlideObject(id: "third", text: "", x: 0.55, y: 0.8, kind: .rectangle, width: 0.08, height: 0.1)
        let row = StudioSlide(label: "Row", theme: .ink, objects: [first, second, third])
        let spaced = row.placement(moving: [2], primary: third, dx: -0.008, dy: 0, options: CanvasGuideOptions(spacing: true), drawnHeights: [:])
        try check(near((third.x + spaced.dx) * width - third.boxWidth * width / 2, 960, 1e-3), "The third box should land with a 192 pixel gap.")
        try check(spaced.guides.filter { $0.kind == .spacing }.count == 2, "Both equal gaps should be reported.")
        try check(spaced.guides.first { $0.kind == .spacing }?.record["kind"] as? String == "spacing", "Spacing guides should say so in their record.")

        // Matching size: resizing toward another object's width snaps to it and reports size guides.
        let sizing = CanvasTargets(slide: row, excluding: ["third"], options: CanvasGuideOptions(sizing: true), drawnHeights: [:])
        let matched = third.resized(CanvasResize(handle: .right, dx: 35, dy: 0), drawnHeight: nil, targets: sizing)
        try check(near(matched.object.boxWidth * width, 192, 1e-6), "The width should snap to the other boxes' 192 pixels.")
        try check(matched.guides.contains { $0.kind == .size }, "A matching width should report size guides.")

        // Placed guides pull edges and centers, and report themselves as placed.
        let line = PlacedGuide(orientation: .vertical, position: 500)
        let placed = row.placement(moving: [0], primary: first, dx: (500 - 96 - 4 - first.x * width + 96) / width, dy: 0,
                                   options: CanvasGuideOptions(placed: [line]), drawnHeights: [:])
        let landedLeft = (first.x + placed.dx) * width - 96
        try check(near(landedLeft, 500, 1e-6) || near((first.x + placed.dx) * width, 500, 1e-6), "An edge or center should snap to a placed guide.")
        try check(placed.guides.contains { $0.kind == .placed && !$0.onSlide }, "A placed guide should be reported as placed.")
        try check((try? PlacedGuide.validate([PlacedGuide(orientation: .horizontal, position: 1500)])) == nil, "A guide below the slide should be refused.")

        // A drawn path's box fits its points and handles, and every point keeps its place on the canvas.
        var drawn = SlideObject(id: "path", text: "", x: 0.5, y: 0.5, kind: .path, width: 1, height: 1)
        drawn.pathPoints = [PathPoint(x: 0.1, y: 0.6), PathPoint(x: 0.3, y: 0.6, inX: 0.25, inY: 0.75, outX: 0.35, outY: 0.45), PathPoint(x: 0.2, y: 0.9)]
        drawn.fitBoxToPath()
        try check(near(drawn.x, 0.225) && near(drawn.y, 0.675) && near(drawn.boxWidth, 0.25) && near(drawn.boxHeight, 0.45),
                  "The path's box should fit its points and handles.")
        let firstPoint = drawn.pathPoints![0]
        try check(near((drawn.x - drawn.boxWidth / 2 + firstPoint.x * drawn.boxWidth), 0.1) && near((drawn.y - drawn.boxHeight / 2 + firstPoint.y * drawn.boxHeight), 0.6),
                  "The first point should stay where it was drawn.")
        try check((try? PathPoint.parse([["x": 0.1, "y": 0.1]])) == nil, "A path needs at least two points.")
        try check((try? PathPoint.parse([["x": 0.1, "y": 0.1, "in_x": 0.2], ["x": 0.3, "y": 0.3]])) == nil, "A handle needs both coordinates.")

        // Saved files use the same limits as edits, including incomplete handles and reserved guide IDs.
        var fixtureTheme = PresentationTheme.starters[0]
        fixtureTheme.guides = [line, line]
        try check((try? fixtureTheme.validate()) == nil, "A layout cannot contain duplicate guide IDs.")
        var invalidPoint = drawn
        invalidPoint.pathPoints![0].outX = 1
        try check((try? StudioValidation.object(invalidPoint)) == nil, "A saved path with an incomplete handle must fail validation.")
        var reserved = line
        reserved.id = "all"
        try check((try? PlacedGuide.validate([reserved])) == nil, "The remove-all sentinel is not a valid guide ID.")

        var horizontal = SlideObject(text: "", x: 0.5, y: 0.5, kind: .path, width: 1, height: 1)
        horizontal.pathPoints = [PathPoint(x: 0.2, y: 0.3), PathPoint(x: 0.8, y: 0.3)]
        horizontal.fitBoxToPath()
        let fitted = horizontal.pathPoints![0]
        try check(near(horizontal.y + (fitted.y - 0.5) * horizontal.boxHeight, 0.3),
                  "A horizontal path stays on the drawn line even when its box has minimum height.")

        // Web addresses: bare hosts get https, other schemes are refused.
        try check(WebAddress.normalized("example.com") == "https://example.com", "A bare host should get https.")
        try check(WebAddress.normalized("ftp://example.com") == nil, "Only http and https should be accepted.")

        // Visibility: all or any conditions, about other objects' text, the display and the broadcast.
        let title = SlideObject(id: "title", text: "Amazing Grace", kind: .text)
        let empty = SlideObject(id: "empty", text: "  ", kind: .text)
        let rule = try ObjectVisibility.parse(["match": "all", "conditions": [
            ["type": "object_text", "state": "has_text", "object_id": "title"],
            ["type": "display", "state": "is", "output_ids": ["stream"]]
        ]])!
        let titled = StudioSlide(label: "Title", theme: .ink, objects: [title, empty])
        try check(rule.allows(on: titled, facts: VisibilityFacts(outputID: "stream")), "All conditions are met on the stream display.")
        try check(!rule.allows(on: titled, facts: VisibilityFacts(outputID: "main")), "The display condition should hide it elsewhere.")
        var anyRule = rule
        anyRule.match = .any
        try check(anyRule.allows(on: titled, facts: VisibilityFacts(outputID: "main")), "Any condition met should be enough.")
        let quiet = try ObjectVisibility.parse(["conditions": [["type": "object_text", "state": "has_text", "object_id": "empty"],
                                                               ["type": "broadcast", "state": "active"]], "match": "any"])!
        try check(!quiet.allows(on: titled, facts: VisibilityFacts()), "Blank text and no broadcast should keep it hidden.")
        try check(quiet.allows(on: titled, facts: VisibilityFacts(broadcasting: true)), "A running broadcast should show it.")
        try check((try? ObjectVisibility.parse(["conditions": [["type": "broadcast", "state": "playing"]]])) == nil, "A state from another type should be refused.")
        try check(try ObjectVisibility.parse(["conditions": []]) == nil, "An empty list should remove the rule.")

        // Media uses are counted, and clearing them takes the media out of slides, objects and fills.
        let photo = MediaAsset(id: "photo-1", name: "Photo", mimeType: "image/png", data: Data([1]))
        var shown = SlideObject(id: "shown", text: "", kind: .image)
        shown.mediaID = "photo-1"
        var filled = SlideObject(id: "filled", text: "", kind: .rectangle)
        filled.style = ObjectStyle()
        filled.style?.set("fill_style", .text("media"))
        filled.style?.set("fill_media_id", .text("photo-1"))
        var plan = ServicePlan(title: "Uses", items: [ServiceItem(title: "Song", section: "Worship", kind: .song,
            slides: [StudioSlide(label: "One", theme: .ink, objects: [shown, filled], backgroundMediaID: "photo-1")])], media: [photo])
        let uses = plan.uses(ofMedia: "photo-1")
        try check(uses.backgrounds == 1 && uses.objects == 1 && uses.fills == 1 && uses.locations.allSatisfy { $0.slideID == plan.items[0].slides[0].id },
                  "Every use should be counted and identify its slide.")
        plan.clearUses(ofMedia: "photo-1")
        let cleared = plan.items[0].slides[0]
        try check(cleared.backgroundMediaID == nil && cleared.objects.map(\.id) == ["filled"] && cleared.objects[0].style?.text("fill_media_id") == nil,
                  "Clearing should end the media cue, remove the image object and clear the fill.")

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
