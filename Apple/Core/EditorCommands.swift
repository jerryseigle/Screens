import Foundation

extension PresentationCommands {
    static let elementFields = [
        CommandField("width", "number", "Object width as a fraction of slide width.", required: false, min: 0.01, max: 2),
        CommandField("height", "number", "Object height as a fraction of slide height. Text uses its natural height when omitted.", required: false, min: 0.01, max: 2),
        CommandField("angle", "number", "Clockwise rotation in degrees.", required: false, min: -180, max: 180),
        CommandField("opacity", "number", "Opacity from transparent to opaque.", required: false, min: 0, max: 1),
        CommandField("alignment", "string", "Text alignment inside the object.", required: false, choices: SlideTextAlignment.allCases.map(\.rawValue)),
        CommandField("weight", "string", "Text weight.", required: false, choices: SlideFontWeight.allCases.map(\.rawValue)),
        CommandField("media_id", "string", "Service photo or video ID shown by an image or video object.", required: false),
        PathPoint.field,
        CommandField("visibility", schema: ObjectVisibility.schema, required: false),
        CommandField("font_family", "string", "Installed font family name from list_font_families. An empty string restores the built-in typeface.", required: false),
        CommandField("hidden", "boolean", "Hide the object on this draft and on future takes.", required: false),
        CommandField("object_name", "string", "A name for the object, such as Translation, shown in the editor's Name field. A stage layout box linked to the current or next slide box by name shows the words of the slide's object with this name. Empty clears it.", required: false)
    ] + ObjectStyleOptions.fields

    static let elementEditFields = elementFields + [
        CommandField("align_to_canvas", "string", "Position the object's box at a canvas edge or center after resizing. Center is horizontal, middle is vertical. Keep the coordinate on that axis unspecified.", required: false, choices: SlideAlignment.allCases.map(\.rawValue))
    ]

    private static let listShapePresets = CommandDefinition("list_editor_shape_presets", "List the choices in both editors’ Shape menus. Pass a preset’s fields plus slide_id to insert_slide_object, or its fields plus theme_id to add_theme_element, to insert exactly that menu choice.", [],
        result: CommandField.structure([CommandField("presets", "array", "Choices in the order shown in the Shape menu.", items: CommandField.structure([
            CommandField("name", "string", "Visible menu name."),
            CommandField("fields", schema: CommandField.structure([
                CommandField("kind", "string", "The shape’s element type."),
                CommandField("corner_radius", "number", "Initial corner radius in pixels.", required: false),
                CommandField("height", "number", "Initial height as a fraction of the canvas.", required: false)
            ]))
        ]))]), readOnly: true) { _, _ in
            ["presets": ShapeChoice.allCases.map { ["name": $0.title, "fields": $0.fields] as JSONRecord }]
        }

    static let editorCommands: [CommandDefinition] = [
        listFonts, arrangeObjects, unlockAllObjects, deleteObjects, listShapePresets,
        CommandDefinition("insert_slide_object", "Place a text box, shape, imported photo or video, live video, web page or pen-drawn path above existing objects in a slide. Choose the shape in kind. A path needs path_points. An image or video needs a media_id from list_media: a photo for image, a video for video. Optional initial styling and geometry are applied in one undo step.", [
            slideID, CommandField("kind", "string", "Element to insert.", choices: SlideElementKind.allCases.map(\.rawValue))
        ] + textFields + elementEditFields, result: objectResult, draftEdit: true) { state, args in
            let p = try state.session.slideLocation(args.string("slide_id"))
            let slide = state.session.service.items[p.item].slides[p.slide]
            let kind = SlideElementKind(rawValue: args.string("kind")) ?? .text
            var object = SlideObject(text: kind == .text ? "New text" : "", z: min(10_000, (slide.objects.map(\.z).max() ?? -1) + 1), kind: kind)
            if kind.isShape { object.color = "#609BE9" }
            if kind != .text { object.width = 0.32; object.height = kind == .line ? 0.02 : 0.32 }
            try object.applyEditorValues(args)
            state.session.service.items[p.item].slides[p.slide].objects.append(object)
            return ["object_id": object.id]
        },
        CommandDefinition("edit_slide_object", "Change specified properties of one slide object. Missing properties and other objects are preserved. A new take is required to show draft changes live.",
                          [objectID] + textFields + elementEditFields, result: objectResult, draftEdit: true) { state, args in
            let p = try state.session.objectLocation(args.string("object_id"))
            try state.session.service.items[p.item].slides[p.slide].objects[p.object].applyEditorValues(args)
            return ["object_id": args.string("object_id")]
        },
        CommandDefinition("duplicate_slide_object", "Duplicate an object on its slide with a slight positional offset.", [objectID], result: objectResult, draftEdit: true) { state, args in
            let p = try state.session.objectLocation(args.string("object_id"))
            var slide = state.session.service.items[p.item].slides[p.slide]
            var object = slide.objects[p.object]
            object.id = UUID().uuidString
            object.remapVisibilityReferences(using: [slide.objects[p.object].id: object.id])
            object.groupID = nil
            object.x = min(1, object.x + 0.025)
            object.y = min(1, object.y + 0.04)
            object.z = min(10_000, (slide.objects.map(\.z).max() ?? 0) + 1)
            slide.objects.append(object)
            state.session.service.items[p.item].slides[p.slide] = slide
            return ["object_id": object.id]
        },
        CommandDefinition("delete_slide_object", "Remove an object from its draft slide.", [objectID], result: ack, draftEdit: true) { state, args in
            let p = try state.session.objectLocation(args.string("object_id"))
            var slide = state.session.service.items[p.item].slides[p.slide]
            let removed = slide.objects.remove(at: p.object)
            if let group = removed.groupID {
                let remaining = slide.objects.indices.filter { slide.objects[$0].groupID == group }
                if remaining.count == 1 { slide.objects[remaining[0]].groupID = nil }
            }
            state.session.service.items[p.item].slides[p.slide] = slide
            return ["ok": true]
        },
        CommandDefinition("reorder_slide_object", "Place an object at a zero-based position in the slide's visual stacking order. Zero is the back.", [
            objectID, CommandField("to_index", "integer", "Final stacking position, counting from the back.", min: 0)
        ], result: ack, draftEdit: true) { state, args in
            let p = try state.session.objectLocation(args.string("object_id"))
            var objects = state.session.service.items[p.item].slides[p.slide].objects.sorted { $0.z < $1.z }
            let destination = args.integer("to_index", default: 0)
            guard objects.indices.contains(destination), let origin = objects.firstIndex(where: { $0.id == args.string("object_id") }) else {
                throw StudioError("Choose a stacking position within this slide.")
            }
            objects.insert(objects.remove(at: origin), at: destination)
            for i in objects.indices { objects[i].z = i }
            state.session.service.items[p.item].slides[p.slide].objects = objects
            return ["ok": true]
        },
        CommandDefinition("set_slide_notes", "Write a slide’s stage notes or a song slide’s chord cues. Empty text clears the chosen field.", [
            slideID, CommandField("stage_notes", "string", "Notes for the stage display.", required: false),
            CommandField("chords", "string", "Chord cues, available for songs.", required: false)
        ], result: ack, draftEdit: true) { state, args in
            let p = try state.session.slideLocation(args.string("slide_id"))
            if let chords = args.raw["chords"] as? String {
                guard state.session.service.items[p.item].kind == .song else { throw StudioError("Chord cues are available for songs.") }
                state.session.service.items[p.item].slides[p.slide].chords = chords.isEmpty ? nil : chords
            }
            if let notes = args.raw["stage_notes"] as? String {
                state.session.service.items[p.item].slides[p.slide].stageNotes = notes.isEmpty ? nil : notes
            }
            return ["ok": true]
        },
        CommandDefinition("duplicate_slide", "Insert an independently editable copy immediately after this slide and select it.", [slideID], result: draftResult, draftEdit: true) { state, args in
            let p = try state.session.slideLocation(args.string("slide_id"))
            let slide = state.session.service.items[p.item].slides[p.slide].independentCopy()
            state.session.service.items[p.item].slides.insert(slide, at: p.slide + 1)
            state.session.selectedItemID = state.session.service.items[p.item].id
            state.session.selectedSlideID = slide.id
            return selectedResult(state.session)
        }
    ] + clipboardCommands + objectGroupCommands + editorObjectCommands + guideCommands

    /// Unlock All is one undoable edit even when the slide or layout contains many locked objects.
    private static let unlockAllObjects = CommandDefinition("unlock_all_editor_objects", "Unlock every locked object on a slide or theme layout, like Unlock All in the Edit menu’s Arrange submenu. Choose exactly one slide_id or theme_id.", [
        CommandField("slide_id", "string", "Slide ID from get_service.", required: false),
        CommandField("theme_id", "string", "Layout ID from list_presentation_themes.", required: false)
    ], result: CommandField.structure([CommandField("unlocked", "integer", "How many objects were unlocked.")]), draftEdit: true) { state, args in
        func unlock(_ objects: inout [SlideObject]) throws -> Int {
            let locked = objects.indices.filter { objects[$0].isLocked }
            let change = CommandValues(raw: ["locked": false])
            for index in locked { try objects[index].applyEditorValues(change) }
            return locked.count
        }

        switch (args.raw["slide_id"] as? String, args.raw["theme_id"] as? String) {
        case (let slideID?, nil):
            let location = try state.session.slideLocation(slideID)
            return ["unlocked": try unlock(&state.session.service.items[location.item].slides[location.slide].objects)]
        case (nil, let themeID?):
            var theme = try state.session.presentationTheme(themeID)
            let count = try unlock(&theme.elements)
            if count > 0 { try state.session.storePresentationTheme(theme) }
            return ["unlocked": count]
        default: throw StudioError("Choose exactly one slide or theme layout.")
        }
    }

}

extension SlideObject {
    mutating func applyEditorValues(_ args: CommandValues) throws {
        // A locked object keeps its place unless the same change unlocks it.
        let geometry = ["x", "y", "width", "height", "angle", "align_to_canvas", "path_points"].filter { args.raw[$0] != nil }
        if isLocked, !geometry.isEmpty, args.raw["locked"] as? Bool != false {
            throw StudioError("This object is locked. Unlock it before moving, resizing or rotating it.")
        }
        let proportional = args.raw["keep_proportions"] as? Bool ?? styling.flag("keep_proportions")
        let previousWidth = boxWidth, previousHeight = boxHeight
        let previousText = text
        text = args.string("text", default: text)
        // Formatting on parts of the words follows the edit: kept words keep their look.
        if let spans, previousText != text {
            let moved = TextSpan.adjust(spans, from: previousText, to: text)
            self.spans = moved.isEmpty ? nil : moved
        }
        x = args.number("x", default: x)
        y = args.number("y", default: y)
        z = args.integer("z", default: z)
        color = args.string("color", default: color)
        fontSize = args.number("font_size", default: fontSize)
        if let value = args.raw["typeface"] as? String {
            typeface = SlideTypeface(rawValue: value)
            fontFamily = nil
        }
        if let value = args.raw["font_family"] as? String {
            guard value.utf8.count <= 256 else { throw StudioError("Enter a font family name no longer than 256 bytes.") }
            fontFamily = value.isEmpty ? nil : value
        }
        animation = TextAnimation(rawValue: args.string("animation")) ?? animation
        duration = args.number("duration", default: duration)
        if let value = args.raw["width"] as? NSNumber { width = value.doubleValue }
        if let value = args.raw["height"] as? NSNumber { height = value.doubleValue }
        if let value = args.raw["angle"] as? NSNumber { angle = value.doubleValue }
        if let value = args.raw["opacity"] as? NSNumber { opacity = value.doubleValue }
        if let value = args.raw["alignment"] as? String { alignment = SlideTextAlignment(rawValue: value) }
        if let value = args.raw["weight"] as? String { weight = SlideFontWeight(rawValue: value) }
        if let value = args.raw["hidden"] as? Bool { hidden = value }
        if let value = args.raw["object_name"] as? String {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count <= 80 else { throw StudioError("Give the object a name of up to 80 characters.") }
            name = trimmed.isEmpty ? nil : trimmed
        }
        if let value = args.raw["media_id"] as? String {
            guard elementKind.showsMedia else { throw StudioError("Choose an image or video object before assigning media.") }
            mediaID = value
        }
        if proportional, previousWidth > 0, previousHeight > 0 {
            let ratio = previousHeight / previousWidth
            if args.raw["width"] != nil, args.raw["height"] == nil, height != nil || elementKind != .text {
                height = min(2, max(0.01, boxWidth * ratio))
            } else if args.raw["height"] != nil, args.raw["width"] == nil {
                width = min(2, max(0.01, boxHeight / ratio))
            }
        }
        if let edge = SlideAlignment(rawValue: args.string("align_to_canvas")) {
            guard args.raw[edge.horizontal ? "x" : "y"] == nil else {
                throw StudioError("Choose canvas alignment or an exact coordinate on the same axis.")
            }
            edge.apply(to: &self)
        }
        try ObjectStyleOptions.apply(args, to: &style)
        if args.raw["visibility"] != nil { visibility = try ObjectVisibility.parse(args.raw["visibility"]) }
        if args.raw["path_points"] != nil {
            guard elementKind == .path else { throw StudioError("Only a path object has points. Insert one with kind path.") }
            pathPoints = try PathPoint.parse(args.raw["path_points"])
            fitBoxToPath()
        }
        if let address = args.raw["web_url"] as? String, !address.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let url = WebAddress.normalized(address) else { throw StudioError("Enter an http or https web address.") }
            style?.set("web_url", .text(url))
        }
    }
}

/// Web objects accept a full http or https address, or a bare host such as example.com, which gets https.
enum WebAddress {
    static func normalized(_ text: String) -> String? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false else { return nil }
        return url.absoluteString
    }
}

/// The shapes offered by both editors' Shape menus. A rounded rectangle is a rectangle with a corner radius.
enum ShapeChoice: CaseIterable, Identifiable {
    case roundedRectangle, rectangle, ellipse, triangle, rightTriangle, rhombus, polygon, star, doubleArrow, arrow, line

    var id: Self { self }
    var kind: SlideElementKind {
        switch self {
        case .roundedRectangle, .rectangle: .rectangle
        case .ellipse: .ellipse
        case .triangle: .triangle
        case .rightTriangle: .rightTriangle
        case .rhombus: .rhombus
        case .polygon: .polygon
        case .star: .star
        case .doubleArrow: .doubleArrow
        case .arrow: .arrow
        case .line: .line
        }
    }
    var title: String { self == .roundedRectangle ? "Rounded rectangle" : kind.displayName }
    /// The command fields that insert this shape.
    var fields: JSONRecord {
        var fields: JSONRecord = ["kind": kind.rawValue]
        if self == .roundedRectangle { fields["corner_radius"] = 40 }
        if self == .line { fields["height"] = 0.02 }
        return fields
    }
}
