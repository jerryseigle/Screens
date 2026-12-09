import Foundation

/// A guide line the operator drags out of a ruler, like ProPresenter's guidelines. Slide guides belong to a
/// presentation and show on all its slides; theme guides belong to a theme layout. Objects snap to them.
struct PlacedGuide: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var orientation: CanvasGuide.Orientation
    /// Canvas pixels from the left edge for a vertical guide, or from the top edge for a horizontal one.
    var position: Double

    var record: JSONRecord { ["id": id, "orientation": orientation.rawValue, "position": position] }

    static let maximumCount = 100

    static func validate(_ guides: [PlacedGuide], canvas: CanvasSize = .standard) throws {
        guard guides.count <= maximumCount else { throw StudioError("A presentation or layout holds at most \(maximumCount) guides.") }
        var ids = Set<String>()
        for guide in guides {
            try StudioValidation.name(guide.id, "Guide ID")
            guard guide.id != "all", guide.id != "new", ids.insert(guide.id).inserted else {
                throw StudioError("Guide IDs must be unique and cannot be all or new.")
            }
            let length = guide.orientation == .vertical ? canvas.width : canvas.height
            guard guide.position.isFinite, (0...length).contains(guide.position) else { throw StudioError("Place each guide on the slide.") }
        }
    }
}

extension CanvasGuide.Orientation: Codable {}

extension PresentationCommands {
    static let guideTargetFields = [
        CommandField("item_id", "string", "Presentation whose slide guides to use. Slide guides show on every slide of the presentation. Choose item_id or theme_id.", required: false),
        CommandField("theme_id", "string", "Theme layout whose theme guides to use. Choose item_id or theme_id.", required: false)
    ]
    static let guideRecord = CommandField.structure([
        CommandField("id", "string", "Guide ID."),
        CommandField("orientation", "string", "A vertical guide runs top to bottom; a horizontal one runs left to right.", choices: ["vertical", "horizontal"]),
        CommandField("position", "number", "Canvas pixels from the left edge for a vertical guide, or from the top for a horizontal one.")
    ])

    /// Reads or changes the guides of the presentation or theme layout a command names.
    private static func withGuides(_ state: inout CommandState, _ args: CommandValues, change: (inout [PlacedGuide]) throws -> Void) throws -> [PlacedGuide] {
        let itemID = args.raw["item_id"] as? String, themeID = args.raw["theme_id"] as? String
        switch (itemID, themeID) {
        case (let id?, nil):
            let index = try state.session.itemIndex(id)
            var guides = state.session.service.items[index].guides ?? []
            try change(&guides)
            try PlacedGuide.validate(guides)
            state.session.service.items[index].guides = guides.isEmpty ? nil : guides
            return guides
        case (nil, let id?):
            var theme = try state.session.presentationTheme(id)
            var guides = theme.guides ?? []
            try change(&guides)
            try PlacedGuide.validate(guides, canvas: theme.canvasSize)
            if theme.guides ?? [] != guides {
                theme.guides = guides.isEmpty ? nil : guides
                try state.session.storePresentationTheme(theme)
            }
            return guides
        default:
            throw StudioError("Choose exactly one presentation or theme layout.")
        }
    }

    static let guideCommands: [CommandDefinition] = [
        CommandDefinition("list_canvas_guides", "List the guide lines placed on a presentation's slides or on a theme layout, as the editor's rulers show them.",
                          guideTargetFields, result: CommandField.structure([CommandField("guides", "array", "Placed guides.", items: guideRecord)]), readOnly: true) { state, args in
            var copy = state
            return ["guides": try withGuides(&copy, args) { _ in }.map(\.record)]
        },
        CommandDefinition("add_canvas_guide", "Place a guide line, like dragging one out of a ruler. Objects snap their edges and centers to it while they move or resize.",
                          guideTargetFields + [
                            CommandField("orientation", "string", "A vertical guide comes from the left ruler; a horizontal one from the top ruler.", choices: ["vertical", "horizontal"]),
                            CommandField("position", "number", "Canvas pixels from the left edge (vertical) or from the top (horizontal): up to 1920 by 1080 on slides, or a stage layout's own size.", min: 0, max: CanvasSize.range.upperBound)
                          ], result: CommandField.structure([CommandField("guide_id", "string", "The new guide.")]), draftEdit: true) { state, args in
            guard let orientation = CanvasGuide.Orientation(rawValue: args.string("orientation")) else { throw StudioError("Choose vertical or horizontal.") }
            let guide = PlacedGuide(orientation: orientation, position: args.number("position", default: 0))
            _ = try withGuides(&state, args) { $0.append(guide) }
            return ["guide_id": guide.id]
        },
        CommandDefinition("move_canvas_guide", "Move a placed guide, like dragging it on the canvas.",
                          guideTargetFields + [
                            CommandField("guide_id", "string", "Guide ID from list_canvas_guides."),
                            CommandField("position", "number", "New position in canvas pixels.", min: 0, max: CanvasSize.range.upperBound)
                          ], result: ack, draftEdit: true) { state, args in
            _ = try withGuides(&state, args) { guides in
                guard let index = guides.firstIndex(where: { $0.id == args.string("guide_id") }) else { throw StudioError("Choose a placed guide.") }
                guides[index].position = args.number("position", default: guides[index].position)
            }
            return ["ok": true]
        },
        CommandDefinition("remove_canvas_guide", "Remove a placed guide, like dragging it back onto a ruler, or all of them with guide_id all.",
                          guideTargetFields + [CommandField("guide_id", "string", "Guide ID from list_canvas_guides, or all.")], result: ack, draftEdit: true) { state, args in
            let id = args.string("guide_id")
            _ = try withGuides(&state, args) { guides in
                if id == "all" { guides.removeAll(); return }
                guard guides.contains(where: { $0.id == id }) else { throw StudioError("Choose a placed guide.") }
                guides.removeAll { $0.id == id }
            }
            return ["ok": true]
        }
    ]
}
