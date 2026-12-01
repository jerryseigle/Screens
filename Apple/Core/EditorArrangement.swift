import Foundation

/// Align one object's unrotated box to the canvas, in both the slide and layout editors.
enum SlideAlignment: String, CaseIterable {
    case left, center, right, top, middle, bottom

    var horizontal: Bool { self == .left || self == .center || self == .right }

    func apply(to object: inout SlideObject) {
        let halfWidth = min(0.5, object.boxWidth / 2)
        let halfHeight = min(0.5, object.boxHeight / 2)
        switch self {
        case .left: object.x = halfWidth
        case .center: object.x = 0.5
        case .right: object.x = 1 - halfWidth
        case .top: object.y = halfHeight
        case .middle: object.y = 0.5
        case .bottom: object.y = 1 - halfHeight
        }
    }
}

enum ObjectArrangement: String, CaseIterable {
    case alignX = "align_x", alignY = "align_y"
    case distributeX = "distribute_x", distributeY = "distribute_y"
    case centerX = "center_on_slide_x", centerY = "center_on_slide_y"

    var name: String {
        switch self {
        case .alignX: return "Line up horizontal centers"
        case .alignY: return "Line up vertical centers"
        case .distributeX: return "Space centers horizontally"
        case .distributeY: return "Space centers vertically"
        case .centerX: return "Center group horizontally on slide"
        case .centerY: return "Center group vertically on slide"
        }
    }
    var minimumObjects: Int {
        switch self {
        case .alignX, .alignY: return 2
        case .distributeX, .distributeY: return 3
        case .centerX, .centerY: return 1
        }
    }

    func apply(to indices: [Int], in slide: inout StudioSlide) throws {
        guard indices.count >= minimumObjects else {
            throw StudioError("Select at least \(minimumObjects) objects for this arrangement.")
        }
        let axis: WritableKeyPath<SlideObject, Double>
        switch self {
        case .alignX, .distributeX, .centerX: axis = \.x
        case .alignY, .distributeY, .centerY: axis = \.y
        }
        let ordered = indices.sorted { slide.objects[$0][keyPath: axis] < slide.objects[$1][keyPath: axis] }
        let first = slide.objects[ordered[0]][keyPath: axis]
        let last = slide.objects[ordered[ordered.count - 1]][keyPath: axis]
        let middle = (first + last) / 2
        for (offset, index) in ordered.enumerated() {
            switch self {
            case .alignX, .alignY:
                slide.objects[index][keyPath: axis] = middle
            case .distributeX, .distributeY:
                slide.objects[index][keyPath: axis] = first + Double(offset) * (last - first) / Double(ordered.count - 1)
            case .centerX, .centerY:
                slide.objects[index][keyPath: axis] += 0.5 - middle
            }
        }
    }
}

extension PresentationCommands {
    static let arrangeObjects = CommandDefinition("arrange_slide_objects", "Align selected object centers, distribute their centers evenly, or shift the group to the center of the slide. Each arrangement is one draft undo step.", [
        slideID, CommandField("object_ids", "array", "Unique IDs of objects on this slide.", items: ["type": "string"]),
        CommandField("mode", "string", "Apply to the horizontal x axis or vertical y axis.", choices: ObjectArrangement.allCases.map(\.rawValue))
    ], result: ack, draftEdit: true) { state, args in
        let location = try state.session.slideLocation(args.string("slide_id"))
        var slide = state.session.service.items[location.item].slides[location.slide]
        guard let requested = args.raw["object_ids"] as? [String], Set(requested).count == requested.count,
              let mode = ObjectArrangement(rawValue: args.string("mode")) else { throw StudioError("Choose different objects on this slide.") }
        let ids = Set(requested)
        let indices = slide.objects.indices.filter { ids.contains(slide.objects[$0].id) }
        guard indices.count == ids.count else { throw StudioError("One of the selected objects is no longer on this slide.") }
        guard !indices.contains(where: { slide.objects[$0].isLocked }) else { throw StudioError("A selected object is locked. Unlock it before arranging it.") }
        try mode.apply(to: indices, in: &slide)
        state.session.service.items[location.item].slides[location.slide] = slide
        return ["ok": true]
    }
}
