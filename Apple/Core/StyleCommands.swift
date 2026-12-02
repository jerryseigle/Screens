import Foundation

extension PresentationCommands {
    private static let styleTarget = [
        CommandField("object_id", "string", "Slide object ID. Use this or theme_id with element_id.", required: false),
        CommandField("theme_id", "string", "Layout ID from list_presentation_themes, with element_id.", required: false),
        CommandField("element_id", "string", "Object in that layout, from get_presentation_theme.", required: false)
    ]
    private static let copiedFormatting = (textFields + elementFields).filter {
        ["color", "opacity", "animation", "duration", "font_size", "typeface", "font_family", "weight", "alignment"].contains($0.name)
    }
    private static let clipboardResult = CommandField.structure(copiedFormatting + [
        CommandField("has_style", "boolean", "Copy Style has stored a style."),
        CommandField("source_kind", "string", "Kind of object the style came from.", required: false, choices: SlideElementKind.allCases.map(\.rawValue)),
        CommandField("style", schema: ObjectStyleOptions.schema, required: false)
    ])

    private static func clipboard(_ session: StudioSession) -> JSONRecord {
        guard let source = session.copiedObjectStyle else { return ["has_style": false] }
        var result: JSONRecord = ["has_style": true, "source_kind": source.elementKind.rawValue]
        let record = (try? StudioJSON.dictionary(source)) ?? [:]
        for field in copiedFormatting { result[field.name] = record[field.name] }
        result["style"] = record["style"]
        return result
    }

    private enum StyleTarget {
        case slide(item: Int, slide: Int, object: Int)
        case theme(PresentationTheme, Int)
    }

    private static func target(_ session: StudioSession, _ args: CommandValues) throws -> (StyleTarget, SlideObject) {
        if let objectID = args.raw["object_id"] as? String {
            guard args.raw["theme_id"] == nil, args.raw["element_id"] == nil else { throw StudioError("Choose a slide object or a layout object, not both.") }
            let p = try session.objectLocation(objectID)
            return (.slide(item: p.item, slide: p.slide, object: p.object), session.service.items[p.item].slides[p.slide].objects[p.object])
        }
        let theme = try session.presentationTheme(args.string("theme_id"))
        guard let index = theme.elements.firstIndex(where: { $0.id == args.string("element_id") }) else {
            throw StudioError("Choose an object in this layout.")
        }
        return (.theme(theme, index), theme.elements[index])
    }

    static let styleCommands: [CommandDefinition] = [
        CommandDefinition("get_object_format", "Read a slide or theme object's editor formatting, including defaults for controls the operator has never changed. Use edit_slide_object or edit_theme_element to change them. Coordinates and sizes are fractions of the canvas. For the measured height of auto-sized text use get_editor_object_geometry.", styleTarget,
                          result: CommandField.structure([
                            CommandField("object", schema: textSchema),
                            CommandField("style_overrides", "array", "Style options explicitly saved on this object.", items: ["type": "string"]),
                            CommandField("unset_style", "array", "Options with no chosen value. An unset text_shadow_enabled is Standard, text_background_color means no highlight, and exit_after means no exit.", items: ["type": "string"])
                          ]), readOnly: true) { state, args in
            let (_, object) = try target(state.session, args)
            let resolved = object.inspectorStyle
            var format = try StudioJSON.dictionary(object)
            format["style"] = try StudioJSON.dictionary(resolved)
            format["kind"] = object.elementKind.rawValue
            format["width"] = object.boxWidth
            if object.elementKind != .text { format["height"] = object.boxHeight }
            format["angle"] = object.angle ?? 0
            format["opacity"] = object.opacity ?? 1
            format["hidden"] = object.hidden ?? false
            if object.elementKind == .text {
                format["typeface"] = (object.typeface ?? .sans).rawValue
                format["weight"] = object.effectiveWeight.rawValue
                format["alignment"] = (object.alignment ?? .center).rawValue
            }
            return ["object": format, "style_overrides": object.styling.values.keys.sorted(),
                    "unset_style": ObjectStyleOptions.names.subtracting(resolved.values.keys).sorted()]
        },
        CommandDefinition("copy_object_style", "Copy an object's color, opacity, build, fill, outline, shadow and text formatting so Paste Style can apply it to another slide or layout object.",
                          styleTarget, result: clipboardResult) { state, args in
            state.session.copiedObjectStyle = try target(state.session, args).1
            return clipboard(state.session)
        },
        CommandDefinition("get_copied_object_style", "Read the copied color, opacity, entrance, text formatting and extended style. An omitted setting uses the object's default. Pasting preserves the destination lock.", [], result: clipboardResult, readOnly: true) { state, _ in
            clipboard(state.session)
        },
        CommandDefinition("paste_object_style", "Apply the copied style to a slide or layout object. Its words, position, size and lock are kept. Font settings are pasted only between text objects. Undo restores a slide object's previous style.",
                          styleTarget, result: ack, draftEdit: true) { state, args in
            guard let source = state.session.copiedObjectStyle else { throw StudioError("Copy a style first.") }
            let (location, _) = try target(state.session, args)
            switch location {
            case .slide(let item, let slide, let object):
                state.session.service.items[item].slides[slide].objects[object].pasteStyle(from: source)
                try StudioValidation.object(state.session.service.items[item].slides[slide].objects[object])
            case .theme(var theme, let index):
                theme.elements[index].pasteStyle(from: source)
                try state.session.storePresentationTheme(theme)
            }
            return ["ok": true]
        }
    ]
}
