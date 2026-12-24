import Foundation

/// Copied objects with the media they use, in a form any slide or layout can take.
struct ObjectClip: Codable {
    let version: Int
    let objects: [SlideObject]
    let media: [MediaAsset]

    func validate() throws {
        guard version == 1, !objects.isEmpty, objects.count <= 500, Set(objects.map(\.id)).count == objects.count else {
            throw StudioError("The copied objects can't be read.")
        }
        guard Set(objects.flatMap(\.referencedMediaIDs)).isSubset(of: Set(media.map(\.id))) else {
            throw StudioError("These copied objects are missing media they use.")
        }
        for object in objects { try StudioValidation.object(object) }
    }
}

extension StudioSlide {
    /// Adds copies in front of everything, keeping their order, with IDs and groups of their own.
    mutating func appendCopies(_ sources: [SlideObject], dx: Double, dy: Double) -> [String] {
        var copies = sources.sorted { $0.z < $1.z }.copyWithNewIDs()
        let top = objects.map(\.z).max() ?? -1
        for index in copies.indices {
            copies[index].z = min(10_000, top + index + 1)
            copies[index].x += dx
            copies[index].y += dy
            copies[index].themeDecoration = nil
        }
        copies.releaseSingleGroups()
        objects.append(contentsOf: copies)
        return copies.map(\.id)
    }
}

extension Array where Element == SlideObject {
    /// A group needs two objects, so one left on its own is no longer grouped.
    mutating func releaseSingleGroups() {
        for index in indices {
            if let group = self[index].groupID, filter({ $0.groupID == group }).count == 1 { self[index].groupID = nil }
        }
    }
}

extension StudioSession {
    /// Edits the objects of the slide or layout a command names. Slides, themes, stage layouts and overlays all go
    /// through here, so an edit works the same in every editor.
    mutating func editObjects<Result>(_ args: CommandValues, bringing media: [MediaAsset] = [], _ change: (inout StudioSlide) throws -> Result) throws -> Result {
        switch (args.raw["slide_id"] as? String, args.raw["theme_id"] as? String) {
        case (let slideID?, nil):
            let p = try slideLocation(slideID)
            let result = try change(&service.items[p.item].slides[p.slide])
            let existing = Set(service.media.map(\.id))
            service.media.append(contentsOf: media.filter { !existing.contains($0.id) })
            return result
        case (nil, let themeID?):
            var theme = try presentationTheme(themeID)
            var canvas = theme.editorSlide
            let result = try change(&canvas)
            theme.elements = canvas.objects
            theme.collectImages(from: media + service.media)
            try storePresentationTheme(theme)
            return result
        default: throw StudioError("Choose exactly one slide or layout.")
        }
    }
}

extension PresentationCommands {
    static let editorCanvasFields = [
        CommandField("slide_id", "string", "Slide ID from get_service.", required: false),
        CommandField("theme_id", "string", "Layout ID from list_presentation_themes: a theme, stage layout or overlay design.", required: false)
    ]
    private static let editorObjectIDs = CommandField("object_ids", "array", "Unique IDs of objects on that slide or layout. An object in a group brings its group.", items: ["type": "string"])
    private static let newObjectIDs = CommandField.structure([CommandField("object_ids", "array", "The new objects, from back to front.", items: ["type": "string"])])
    static let objectClipSchema = CommandField.structure([
        CommandField("version", "integer", "Format version."),
        CommandField("objects", "array", "The copied objects.", items: textSchema),
        CommandField("media", "array", "The media they use.", items: assetDocument)
    ])

    /// Copying, grouping and placing objects, the same on a slide and on every kind of layout.
    static let editorObjectCommands: [CommandDefinition] = [
        CommandDefinition("duplicate_editor_objects", "Make copies of objects on the same slide, or on the same theme, stage layout or overlay design, in one undo step. Groups and stacking order are kept. Choose exactly one slide_id or theme_id.", editorCanvasFields + [
            editorObjectIDs,
            CommandField("dx", "number", "How far right the copies land, as a fraction of the width. Default 0.025.", required: false, min: -1, max: 1),
            CommandField("dy", "number", "How far down the copies land, as a fraction of the height. Default 0.04.", required: false, min: -1, max: 1)
        ], result: newObjectIDs, draftEdit: true) { state, args in
            let ids = try state.session.editObjects(args) { canvas in
                let indices = try canvas.indicesForSelection(args.raw["object_ids"] as? [String] ?? [], includeGroups: true)
                let shift = canvas.constrainedMove(indices, dx: args.number("dx", default: 0.025), dy: args.number("dy", default: 0.04))
                return canvas.appendCopies(indices.map { canvas.objects[$0] }, dx: shift.x, dy: shift.y)
            }
            return ["object_ids": ids]
        },
        CommandDefinition("export_object_clip", "Copy objects and the media they use into a portable payload. Pass it to paste_object_clip to put copies on any slide, theme, stage layout or overlay design. Choose exactly one slide_id or theme_id.",
                          editorCanvasFields + [editorObjectIDs], result: wrap("clip", objectClipSchema), readOnly: true) { state, args in
            var session = state.session
            var layoutMedia: [MediaAsset] = []
            if let id = args.raw["theme_id"] as? String { layoutMedia = try session.presentationTheme(id).media }
            let objects = try session.editObjects(args) { canvas in
                try canvas.indicesForSelection(args.raw["object_ids"] as? [String] ?? [], includeGroups: true).map { canvas.objects[$0] }
            }
            let used = Set(objects.flatMap(\.referencedMediaIDs))
            var seen = Set<String>()
            let media = (layoutMedia + state.session.service.media).filter { used.contains($0.id) && seen.insert($0.id).inserted }
            return ["clip": try StudioJSON.dictionary(ObjectClip(version: 1, objects: objects, media: media))]
        },
        CommandDefinition("paste_object_clip", "Put copied objects on a slide, theme, stage layout or overlay design, in front of what is there, in one undo step. They keep their places, and move over a little when a copy would cover the original. Choose exactly one slide_id or theme_id.",
                          editorCanvasFields + [CommandField("clip", schema: objectClipSchema)], result: newObjectIDs, draftEdit: true) { state, args in
            let clip = try StudioJSON.decode(ObjectClip.self, from: args.raw["clip"] ?? [:])
            try clip.validate()
            let ids = try state.session.editObjects(args, bringing: clip.media) { canvas in
                let places = canvas.objects.map { ($0.x, $0.y) }
                var steps = 0.0
                // Each paste in a row lands a step further, so no copy hides another.
                while steps < 12, clip.objects.contains(where: { object in
                    places.contains { abs($0.0 - object.x - 0.025 * steps) < 0.001 && abs($0.1 - object.y - 0.04 * steps) < 0.001 }
                }) { steps += 1 }
                let shift = StudioSlide(label: "", theme: .ink, objects: clip.objects)
                    .constrainedMove(Array(clip.objects.indices), dx: 0.025 * steps, dy: 0.04 * steps)
                return canvas.appendCopies(clip.objects, dx: shift.x, dy: shift.y)
            }
            return ["object_ids": ids]
        },
        CommandDefinition("group_theme_elements", "Group objects on a theme, stage layout or overlay design so they are selected, moved, copied and deleted together in the editor, as group_slide_objects does on a slide.",
                          [presentationThemeID, CommandField("element_ids", "array", "Unique IDs of objects on this layout.", items: ["type": "string"])],
                          result: CommandField.structure([CommandField("group_id", "string", "Identifier shared by all group members.")]), draftEdit: true) { state, args in
            let group = UUID().uuidString
            try state.session.editObjects(args) { canvas in
                let indices = try canvas.indicesForSelection(args.raw["element_ids"] as? [String] ?? [], includeGroups: true)
                guard indices.count >= 2 else { throw StudioError("Choose at least two objects to group.") }
                for index in indices { canvas.objects[index].groupID = group }
            }
            return ["group_id": group]
        },
        CommandDefinition("ungroup_theme_elements", "Release the groups the chosen objects of a theme, stage layout or overlay design are in, leaving every object where it is.",
                          [presentationThemeID, CommandField("element_ids", "array", "Unique IDs of objects on this layout.", items: ["type": "string"])], result: ack, draftEdit: true) { state, args in
            try state.session.editObjects(args) { canvas in
                for index in try canvas.indicesForSelection(args.raw["element_ids"] as? [String] ?? [], includeGroups: true) { canvas.objects[index].groupID = nil }
            }
            return ["ok": true]
        },
        CommandDefinition("place_editor_media", "Put images or videos on a slide, theme, stage layout or overlay design as objects centered at a point, as dropping them on the canvas and choosing Place here does. New files join the media library in the same undo step. Choose exactly one slide_id or theme_id.", editorCanvasFields + [
            CommandField("assets", "array", "Library media IDs or files.", items: CommandField.structure(placementFields)),
            CommandField("x", "number", "Horizontal center as a fraction of the width.", min: 0, max: 1),
            CommandField("y", "number", "Vertical center as a fraction of the height.", min: 0, max: 1)
        ], result: newObjectIDs, draftEdit: true) { state, args in
            guard let records = args.raw["assets"] as? [JSONRecord], (1...20).contains(records.count) else { throw StudioError("Choose 1 to 20 images or videos.") }
            let theme = args.raw["theme_id"] as? String
            guard (theme == nil) != (args.raw["slide_id"] == nil), let insert = named[theme == nil ? "insert_slide_object" : "add_theme_element"] else {
                throw StudioError("Choose exactly one slide or layout.")
            }
            var ids: [String] = []
            for (index, record) in records.enumerated() {
                let placement = try state.session.service.resolvePlacement(record)
                guard let id = placement.mediaID, let asset = state.session.service.media.first(where: { $0.id == id }) else {
                    throw StudioError("A built-in design can only be a slide's background.")
                }
                var fields: JSONRecord = ["kind": asset.isMovie ? "video" : "image", "media_id": id,
                                          "x": min(1, args.number("x", default: 0.5) + 0.025 * Double(index)),
                                          "y": min(1, args.number("y", default: 0.5) + 0.04 * Double(index))]
                fields[theme == nil ? "slide_id" : "theme_id"] = theme ?? args.string("slide_id")
                let made = try insert.handle(&state, insert.validate(fields))
                if let id = (made["object_id"] ?? made["element_id"]) as? String { ids.append(id) }
            }
            return ["object_ids": ids]
        }
    ]
}
