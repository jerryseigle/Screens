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
    /// Line up edges, like ProPresenter's Align Objects: Left, Right, Top and Bottom.
    case alignLeft = "align_left", alignRight = "align_right", alignTop = "align_top", alignBottom = "align_bottom"

    var name: String {
        switch self {
        case .alignLeft: return "Line up left edges"
        case .alignRight: return "Line up right edges"
        case .alignTop: return "Line up top edges"
        case .alignBottom: return "Line up bottom edges"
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
        case .alignX, .alignY, .alignLeft, .alignRight, .alignTop, .alignBottom: return 2
        case .distributeX, .distributeY: return 3
        case .centerX, .centerY: return 1
        }
    }

    func apply(to indices: [Int], in slide: inout StudioSlide) throws {
        guard indices.count >= minimumObjects else {
            throw StudioError("Select at least \(minimumObjects) objects for this arrangement.")
        }
        // Edges use each object's box, measured from its center.
        if [.alignLeft, .alignRight, .alignTop, .alignBottom].contains(self) {
            let horizontal = self == .alignLeft || self == .alignRight
            func half(_ object: SlideObject) -> Double { (horizontal ? object.boxWidth : object.boxHeight) / 2 }
            let edges = indices.map { index -> Double in
                let object = slide.objects[index], center = horizontal ? object.x : object.y
                return self == .alignLeft || self == .alignTop ? center - half(object) : center + half(object)
            }
            let target = self == .alignLeft || self == .alignTop ? edges.min()! : edges.max()!
            for index in indices {
                let size = half(slide.objects[index])
                let center = min(1, max(0, self == .alignLeft || self == .alignTop ? target + size : target - size))
                if horizontal { slide.objects[index].x = center } else { slide.objects[index].y = center }
            }
            return
        }
        let axis: WritableKeyPath<SlideObject, Double>
        switch self {
        case .alignX, .distributeX, .centerX: axis = \.x
        case .alignY, .distributeY, .centerY: axis = \.y
        default: return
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
            default:
                break
            }
        }
    }
}

extension PresentationCommands {
    static let arrangeObjects = CommandDefinition("arrange_slide_objects", "Line up selected objects' left, right, top or bottom edges or their centers, distribute their centers evenly, or shift the group to the center of the slide, like ProPresenter's Align Objects. Each arrangement is one draft undo step.", [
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
