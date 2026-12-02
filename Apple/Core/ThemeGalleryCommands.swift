import Foundation

extension PresentationCommands {
    static let galleryID = CommandField("gallery_id", "string", "Stable gallery ID from list_theme_galleries.")
    static let optionalGalleryID = CommandField("gallery_id", schema: galleryID.schema, required: false)
    private static let galleryName = CommandField("name", "string", "Name shown on the gallery.")
    private static let galleryIdentity = CommandField.structure([galleryID, galleryName])
    private static let galleryIndex = CommandField("index", "integer", "Position in the gallery list, starting at zero.", min: 0)
    private static let gallerySummary = CommandField.structure([
        galleryID, galleryName, galleryIndex,
        CommandField("theme_count", "integer", "Number of layouts in this gallery."),
        CommandField("is_default", "boolean", "The permanent gallery for existing layouts and layouts from a deleted gallery.")
    ])
    static let selectedGallery = CommandField("selected_gallery_id", "string", "Gallery shown in the theme editor.", required: false)

    static let themeGalleryCommands: [CommandDefinition] = [
        CommandDefinition("list_theme_galleries", "List theme galleries in library order. Pass a gallery_id to list_presentation_themes to read its layouts.", [],
                          result: CommandField.structure([CommandField("galleries", "array", "All galleries, including empty ones.", items: gallerySummary), selectedGallery]),
                          readOnly: true) { state, _ in
            let counts = Dictionary(grouping: state.session.availablePresentationThemes, by: \.resolvedGalleryID).mapValues(\.count)
            let galleries: [JSONRecord] = state.session.availableThemeGalleries.enumerated().map { index, gallery in
                ["gallery_id": gallery.id, "name": gallery.name, "index": index, "theme_count": counts[gallery.id, default: 0],
                 "is_default": gallery.id == PresentationThemeGallery.defaultID]
            }
            var result: JSONRecord = ["galleries": galleries]
            result["selected_gallery_id"] = state.session.editedThemeGalleryID
            return result
        },
        CommandDefinition("open_theme_gallery", "Choose the gallery shown in the theme editor, or omit gallery_id for the first gallery. To show the editor, call open_workspace_view with view themes. To browse galleries in the Themes pop-up instead, use show_theme_browser.", [optionalGalleryID],
                          result: ack) { state, args in
            try state.session.openThemeGallery(args.raw["gallery_id"] as? String)
            return ["ok": true]
        },
        CommandDefinition("create_theme_gallery", "Create an empty gallery at the end of the library and open it in the theme editor.", [galleryName],
                          result: galleryIdentity, draftEdit: true) { state, args in
            let gallery = try PresentationThemeGallery(name: state.session.themeGalleryName(args.string("name")))
            state.session.themeGalleryLibrary = state.session.availableThemeGalleries + [gallery]
            try state.session.openThemeGallery(gallery.id)
            return ["gallery_id": gallery.id, "name": gallery.name]
        },
        CommandDefinition("rename_theme_gallery", "Rename a gallery. Its layouts and display assignments keep their IDs.", [galleryID, galleryName],
                          result: galleryIdentity, draftEdit: true) { state, args in
            var galleries = state.session.availableThemeGalleries
            let id = args.string("gallery_id")
            let index = try state.session.themeGalleryIndex(id)
            let name = try state.session.themeGalleryName(args.string("name"), except: id)
            galleries[index].name = name
            state.session.themeGalleryLibrary = galleries
            return ["gallery_id": id, "name": name]
        },
        CommandDefinition("move_theme_gallery", "Move a gallery to a final zero-based index in the library. The largest index is the gallery count minus one.", [galleryID, galleryIndex],
                          result: ack, draftEdit: true) { state, args in
            var galleries = state.session.availableThemeGalleries
            let from = try state.session.themeGalleryIndex(args.string("gallery_id"))
            let to = args.integer("index", default: -1)
            guard galleries.indices.contains(to) else { throw StudioError("Choose a position within the gallery list.") }
            if from != to {
                let gallery = galleries.remove(at: from)
                galleries.insert(gallery, at: to)
                state.session.themeGalleryLibrary = galleries
            }
            return ["ok": true]
        },
        CommandDefinition("delete_theme_gallery", "Remove a gallery. With delete_layouts true its layouts are deleted with it, unless a display or saved Look still uses one. Otherwise its layouts are appended to the default gallery and keep their IDs and Look assignments. The default gallery cannot be removed. The operator's Delete buttons ask first through request_operator_removal.", [
            galleryID, CommandField("delete_layouts", "boolean", "Delete the gallery's layouts instead of moving them to the default gallery.", required: false)
        ], result: CommandField.structure([
            CommandField("ok", "boolean", "Command completed."),
            CommandField("deleted_theme_count", "integer", "Layouts deleted with the gallery."),
            CommandField("moved_theme_count", "integer", "Layouts moved to the default gallery.")
        ]), draftEdit: true) { state, args in
            let id = args.string("gallery_id")
            let index = try state.session.themeGalleryIndex(id)
            guard id != PresentationThemeGallery.defaultID else { throw StudioError("Keep the default gallery for layouts without another gallery.") }
            let layouts = state.session.presentationThemes(in: id)
            let deleting = args.raw["delete_layouts"] as? Bool == true
            let remaining = state.session.availablePresentationThemes.filter { $0.resolvedGalleryID != id }
            if deleting {
                if let assigned = state.session.assignedPresentationTheme(in: id) {
                    throw StudioError("“\(assigned.name)” is assigned to a display or saved Look. Choose another theme there first.")
                }
                if !layouts.isEmpty { state.session.presentationThemeLibrary = remaining }
            } else if !layouts.isEmpty {
                state.session.presentationThemeLibrary = remaining + layouts.map { theme in
                    var layout = theme
                    layout.galleryID = PresentationThemeGallery.defaultID
                    return layout
                }
            }
            var galleries = state.session.availableThemeGalleries
            galleries.remove(at: index)
            state.session.themeGalleryLibrary = galleries
            if state.session.selectedThemeGalleryID == id {
                state.session.selectedThemeGalleryID = nil
                try state.session.openThemeGallery(nil)
            }
            return ["ok": true, "deleted_theme_count": deleting ? layouts.count : 0, "moved_theme_count": deleting ? 0 : layouts.count]
        },
        CommandDefinition("move_presentation_theme", "Move a layout to the end of another gallery. Its ID, artwork, and display assignments stay the same.", [presentationThemeID, galleryID],
                          result: ack, draftEdit: true) { state, args in
            var theme = try state.session.presentationTheme(args.string("theme_id"))
            let id = args.string("gallery_id")
            _ = try state.session.themeGalleryIndex(id)
            guard theme.resolvedGalleryID != id else { return ["ok": true] }
            let sourceID = theme.resolvedGalleryID
            let wasSelected = state.session.selectedPresentationTheme?.id == theme.id
            theme.galleryID = id
            state.session.presentationThemeLibrary = state.session.availablePresentationThemes.filter { $0.id != theme.id } + [theme]
            if wasSelected {
                state.session.selectedThemeID = state.session.presentationThemes(in: sourceID).first?.id
                state.session.selectedThemeElementID = nil
            }
            return ["ok": true]
        }
    ]
}
