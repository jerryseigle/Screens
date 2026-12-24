import Foundation

extension PresentationCommands {
    /// Deleting several objects is one undoable edit, on a slide and on every kind of layout: themes, stage layouts
    /// and overlays.
    static let deleteObjects = CommandDefinition("delete_editor_objects", "Delete one or more objects from a slide, or from a theme, stage or overlay layout, in one undo step, as selecting them and pressing Delete does. An object in a group takes its group with it. Locked objects stay; when every object is locked nothing is deleted. Choose exactly one slide_id or theme_id.", [
        CommandField("slide_id", "string", "Slide ID from get_service.", required: false),
        CommandField("theme_id", "string", "Layout ID from list_presentation_themes.", required: false),
        CommandField("object_ids", "array", "Unique IDs of objects on that slide or layout.", items: ["type": "string"])
    ], result: CommandField.structure([
        CommandField("deleted", "array", "IDs of the objects deleted.", items: ["type": "string"]),
        CommandField("locked", "integer", "How many locked objects were left.")
    ]), draftEdit: true) { state, args in
        let requested = args.raw["object_ids"] as? [String] ?? []

        func remove(from canvas: StudioSlide) throws -> (kept: [SlideObject], deleted: [String], locked: Int) {
            let chosen = try canvas.indicesForSelection(requested, includeGroups: true)
            let deleted = chosen.filter { !canvas.objects[$0].isLocked }.map { canvas.objects[$0].id }
            guard !deleted.isEmpty else { throw StudioError("This object is locked. Unlock it to delete it.") }
            let gone = Set(deleted)
            var kept = canvas.objects.filter { !gone.contains($0.id) }
            kept.releaseSingleGroups()
            return (kept, deleted, chosen.count - deleted.count)
        }

        switch (args.raw["slide_id"] as? String, args.raw["theme_id"] as? String) {
        case (let slideID?, nil):
            let p = try state.session.slideLocation(slideID)
            let result = try remove(from: state.session.service.items[p.item].slides[p.slide])
            state.session.service.items[p.item].slides[p.slide].objects = result.kept
            return ["deleted": result.deleted, "locked": result.locked]
        case (nil, let themeID?):
            var theme = try state.session.presentationTheme(themeID)
            let result = try remove(from: theme.editorSlide)
            // Nothing is selected afterward, so pressing Delete again never takes an object nobody chose.
            let clearsSelection = state.session.selectedThemeID == theme.id
                && state.session.selectedThemeElement.map { result.deleted.contains($0.id) } ?? true
            theme.elements = result.kept
            theme.collectImages(from: [])
            try state.session.storePresentationTheme(theme)
            if clearsSelection { state.session.selectedThemeElementID = "" }
            return ["deleted": result.deleted, "locked": result.locked]
        default: throw StudioError("Choose exactly one slide or layout.")
        }
    }
}
