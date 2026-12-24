import Foundation

extension PresentationCommands {
    static let presentationThemeID = CommandField("theme_id", "string", "Presentation theme ID from list_presentation_themes.")
    private static let themeElementID = CommandField("element_id", "string", "Theme object ID from get_presentation_theme.")
    private static let themeName = CommandField("name", "string", "Name shown in the Themes library.")
    private static let themeIdentity = CommandField.structure([presentationThemeID, themeName, galleryID])
    private static let themeBackgroundColor = CommandField("background_color", "string", "Color drawn on formatted slides above Media and behind their objects. Six-digit RGB starting with #. An empty string removes it.", required: false)
    private static let themeBackgroundOpacity = CommandField("background_opacity", "number", "Opacity of the background color from 0 to 1.", required: false, min: 0, max: 1)
    private static let themeMediaAction = CommandField("media_action", "string", "Media a formatted slide starts when media actions are applied: a media_id from list_media, or theme:<name> for a built-in design. An empty string removes it.", required: false)
    private static let themeRecordSchema = CommandField.structure([
        presentationThemeID, themeName, galleryID, CommandField("elements", "array", "Ordered text slots and artwork.", items: textSchema),
        CommandField("media", "array", "Photo and video assets used by this theme.", items: assetSummary),
        CommandField("guides", "array", "Canvas guides on this layout.", items: guideRecord),
        themeBackgroundColor, themeBackgroundOpacity, themeMediaAction,
        CommandField("canvas_size", schema: CommandField.structure([
            CommandField("width", "number", "Width in pixels."), CommandField("height", "number", "Height in pixels."),
            CommandField("ratio", "string", "Its usual name, such as 16:9, or custom."), CommandField("title", "string", "As the stage designer shows it.")
        ]), required: false)
    ])
    private static let themeElementInputs = textFields + elementEditFields
    private static let themeElementResult = CommandField.structure([presentationThemeID, themeElementID])

    static let presentationThemeCommands: [CommandDefinition] = [
        CommandDefinition("list_presentation_themes", "List reusable slide layouts and the theme editor selection. Pass gallery_id from list_theme_galleries to see only that gallery, or omit it for the full library. For built-in Media backgrounds use get_media_browser.", [optionalGalleryID],
                          result: CommandField.structure([
                            CommandField("themes", "array", "Available layouts in library order, with their gallery IDs.", items: themeIdentity), selectedGallery,
                            CommandField("editor_mode", "string", "The theme canvas shows the editable layout or a preview of the selected slide.", choices: ["layout", "preview"]),
                            CommandField("selected_theme_id", "string", "Theme selected in the theme editor.", required: false),
                            CommandField("selected_element_id", "string", "Object selected in the theme editor.", required: false),
                            CommandField("recent_theme_ids", "array", "Layouts applied most recently, newest first.", items: ["type": "string"]),
                            CommandField("apply_media_actions", "boolean", "Whether applying a layout also starts its media action.")
                          ]), readOnly: true) { state, args in
            let themes: [PresentationTheme]
            if let id = args.raw["gallery_id"] as? String {
                _ = try state.session.themeGalleryIndex(id)
                themes = state.session.presentationThemes(in: id)
            } else {
                themes = state.session.availablePresentationThemes
            }
            var result: JSONRecord = ["themes": themes.map(\.identityRecord)]
            result["selected_gallery_id"] = state.session.editedThemeGalleryID
            result["editor_mode"] = state.session.themeEditorPreview == true ? "preview" : "layout"
            result["selected_theme_id"] = state.session.selectedPresentationTheme?.id
            result["selected_element_id"] = state.session.selectedThemeElement?.id
            result["recent_theme_ids"] = state.session.recentPresentationThemes.map(\.id)
            result["apply_media_actions"] = state.session.appliesThemeMediaActions ?? true
            return result
        },
        CommandDefinition("set_theme_options", "Choose whether applying a layout also starts its media action, or clear the recently applied layouts.", [
            CommandField("apply_media_actions", "boolean", "Apply each layout's media action with it.", required: false),
            CommandField("clear_recents", "boolean", "Empty the list of recently applied layouts.", required: false)
        ], result: CommandField.structure([
            CommandField("apply_media_actions", "boolean", "Whether applying a layout also starts its media action."),
            CommandField("recent_theme_ids", "array", "Layouts applied most recently, newest first.", items: ["type": "string"])
        ])) { state, args in
            if let apply = args.raw["apply_media_actions"] as? Bool { state.session.appliesThemeMediaActions = apply }
            if args.flag("clear_recents") { state.session.recentThemeIDs = nil }
            return ["apply_media_actions": state.session.appliesThemeMediaActions ?? true,
                    "recent_theme_ids": state.session.recentPresentationThemes.map(\.id)]
        },
        CommandDefinition("set_theme_editor_mode", "Switch the theme canvas between editing the layout and previewing the selected slide.", [
            CommandField("mode", "string", "Canvas mode.", choices: ["layout", "preview"])
        ], result: ack) { state, args in
            state.session.themeEditorPreview = args.string("mode") == "preview"
            return ["ok": true]
        },
        CommandDefinition("get_presentation_theme", "Read a theme's ordered text slots, layout, styling and decorative artwork.", [presentationThemeID],
                          result: themeRecordSchema, readOnly: true) { state, args in
            let theme = try state.session.presentationTheme(args.string("theme_id"))
            var result = theme.identityRecord
            result["elements"] = try theme.elements.map(StudioJSON.dictionary)
            result["media"] = theme.media.map(\.summary)
            result["guides"] = (theme.guides ?? []).map(\.record)
            result["background_color"] = theme.backgroundColor
            result["background_opacity"] = theme.backgroundOpacity
            result["media_action"] = theme.mediaAction
            // Stage layouts can be another shape than 16:9 (set_stage_layout_size).
            result["canvas_size"] = theme.canvasSize.record
            return result
        },
        CommandDefinition("select_presentation_theme", "Select a layout in its gallery and optionally an object in the theme editor.", [
            presentationThemeID, CommandField("element_id", "string", "Object to inspect. An empty string clears the inspector. Omitting it uses the layout’s default object.", required: false)
        ], result: ack) { state, args in
            let theme = try state.session.presentationTheme(args.string("theme_id"))
            let element = args.raw["element_id"] as? String
            if let element, !element.isEmpty, !theme.elements.contains(where: { $0.id == element }) {
                throw StudioError("Choose an object in this theme.")
            }
            state.session.selectThemeLayout(theme, element: element)
            return ["ok": true]
        },
        CommandDefinition("preview_presentation_theme", "Preview what the source slide would look like with this theme. Omit slide_id to preview the selected slide. Returns slide objects and asset IDs without changing live output or the draft.", [
            presentationThemeID, CommandField("slide_id", schema: slideID.schema, required: false)
        ], result: wrap("slide", slideSchema), readOnly: true) { state, args in
            let theme = try state.session.presentationTheme(args.string("theme_id"))
            let id = args.raw["slide_id"] as? String ?? state.session.selectedSlideID
            let slide = try id.map { id in
                let p = try state.session.slideLocation(id)
                return state.session.service.items[p.item].slides[p.slide]
            }
            return ["slide": try StudioJSON.dictionary(theme.previewSlide(using: slide))]
        },
        CommandDefinition("create_presentation_theme", "Create and select a reusable layout in a gallery. If gallery_id is omitted, use the open gallery, then the copied layout's gallery, or the default gallery. Start with a text slot, copy a theme, or capture a slide’s editable text, shapes and images.", [
            themeName, optionalGalleryID, CommandField("source_slide_id", "string", "Use this draft slide as the theme layout.", required: false),
            CommandField("copy_theme_id", "string", "Duplicate this theme's layout and artwork.", required: false)
        ], result: themeIdentity, draftEdit: true) { state, args in
            let name = args.string("name")
            let slideID = args.raw["source_slide_id"] as? String
            let themeID = args.raw["copy_theme_id"] as? String
            guard slideID == nil || themeID == nil else { throw StudioError("Choose one starting layout.") }
            var theme: PresentationTheme
            if let slideID {
                let p = try state.session.slideLocation(slideID)
                theme = .capturing(state.session.service.items[p.item].slides[p.slide], name: name, assets: state.session.service.media)
            } else if let themeID {
                theme = try state.session.presentationTheme(themeID)
                theme.id = UUID().uuidString
                theme.name = name
            } else {
                theme = PresentationTheme(name: name, elements: [SlideObject(text: "Text 1")])
            }
            let destination = args.raw["gallery_id"] as? String ?? state.session.selectedThemeGalleryID ?? theme.resolvedGalleryID
            _ = try state.session.themeGalleryIndex(destination)
            theme.galleryID = destination
            try state.session.storePresentationTheme(theme)
            state.session.selectThemeLayout(theme)
            return theme.identityRecord
        },
        CommandDefinition("update_presentation_theme", "Rename a layout or change its background color and media action.", [
            presentationThemeID, CommandField("name", schema: themeName.schema, required: false), themeBackgroundColor, themeBackgroundOpacity, themeMediaAction
        ], result: themeIdentity, draftEdit: true) { state, args in
            var theme = try state.session.presentationTheme(args.string("theme_id"))
            theme.name = args.string("name", default: theme.name)
            if let color = args.raw["background_color"] as? String { theme.backgroundColor = color.isEmpty ? nil : color }
            if let opacity = args.raw["background_opacity"] as? NSNumber { theme.backgroundOpacity = opacity.doubleValue }
            if theme.backgroundColor == nil { theme.backgroundOpacity = nil }
            if let action = args.raw["media_action"] as? String {
                if action.isEmpty || action.hasPrefix("theme:") {
                    guard action.isEmpty || SlideTheme(rawValue: String(action.dropFirst(6))) != nil else {
                        throw StudioError("Choose a built-in design: " + SlideTheme.allCases.map { "theme:" + $0.rawValue }.joined(separator: ", ") + ".")
                    }
                    theme.mediaAction = action.isEmpty ? nil : action
                } else {
                    guard state.session.service.media.contains(where: { $0.id == action }) || theme.media.contains(where: { $0.id == action }) else {
                        throw StudioError("Choose an item from the service's media library.")
                    }
                    theme.mediaAction = action
                }
                theme.collectImages(from: state.session.service.media)
            }
            try state.session.storePresentationTheme(theme)
            return theme.identityRecord
        },
        CommandDefinition("delete_presentation_theme", "Delete a reusable theme. Choose a different theme in any display or saved Look using it first. Slides already formatted with this theme keep their design.", [presentationThemeID], result: ack, draftEdit: true) { state, args in
            let theme = try state.session.presentationTheme(args.string("theme_id"))
            guard !state.session.usesPresentationTheme(theme.id) else {
                throw StudioError("This theme is assigned to a display or saved Look. Choose another theme there first.")
            }
            let wasSelected = state.session.selectedPresentationTheme?.id == theme.id
            state.session.presentationThemeLibrary = state.session.availablePresentationThemes.filter { $0.id != theme.id }
            if wasSelected {
                state.session.selectedThemeID = state.session.presentationThemes(in: theme.resolvedGalleryID).first?.id
                state.session.selectedThemeElementID = nil
            }
            return ["ok": true]
        },
        CommandDefinition("add_theme_element", "Add a text slot, shape, pen path, photo, video, live camera or web page to a reusable theme. Set the object's style, fill and visibility rules here. Source words fill text slots in list order. The text field labels a slot in the editor.", [
            presentationThemeID, CommandField("kind", "string", "Type of theme object.", choices: SlideElementKind.allCases.map(\.rawValue))
        ] + themeElementInputs, result: themeElementResult, draftEdit: true) { state, args in
            var theme = try state.session.presentationTheme(args.string("theme_id"))
            let kind = SlideElementKind(rawValue: args.string("kind")) ?? .text
            var element = SlideObject(text: kind == .text ? "Text " + String(theme.elements.filter { $0.elementKind == .text }.count + 1) : "",
                                      z: min(10_000, (theme.elements.map(\.z).max() ?? -1) + 1), kind: kind)
            if kind.isShape { element.color = "#609BE9" }
            if kind != .text { element.width = 0.32; element.height = kind == .line ? 0.02 : 0.32 }
            try element.applyEditorValues(args)
            theme.elements.append(element)
            theme.collectImages(from: state.session.service.media)
            try state.session.storePresentationTheme(theme)
            state.session.selectThemeLayout(theme, element: element.id)
            return ["theme_id": theme.id, "element_id": element.id]
        },
        CommandDefinition("move_theme_elements", "Move one or more theme objects, with the rest of their groups, in one undoable edit. The group stops when a center reaches the artboard edge. To use editor snapping, call drag_editor_object.", [
            presentationThemeID,
            CommandField("element_ids", "array", "Distinct objects on this layout.", items: ["type": "string"]),
            CommandField("dx", "number", "Horizontal distance as a fraction of canvas width."),
            CommandField("dy", "number", "Vertical distance as a fraction of canvas height.")
        ], result: ack, draftEdit: true) { state, args in
            var theme = try state.session.presentationTheme(args.string("theme_id"))
            let slide = theme.editorSlide
            let indices = try slide.movableIndices(args.raw["element_ids"] as? [String] ?? [], includeGroups: true)
            let distance = slide.constrainedMove(indices, dx: args.number("dx", default: 0), dy: args.number("dy", default: 0))
            for index in indices {
                theme.elements[index].x += distance.x
                theme.elements[index].y += distance.y
            }
            try state.session.storePresentationTheme(theme)
            return ["ok": true]
        },
        CommandDefinition("reorder_theme_element", "Move a theme object to an exact stacking position while preserving the order of its text slots.", [
            presentationThemeID, themeElementID, CommandField("to_index", "integer", "Final stacking position, starting at zero at the back.", min: 0)
        ], result: ack, draftEdit: true) { state, args in
            var theme = try state.session.presentationTheme(args.string("theme_id"))
            var order = theme.elements.indices.sorted { theme.elements[$0].z < theme.elements[$1].z }
            let destination = args.integer("to_index", default: 0)
            guard order.indices.contains(destination), let origin = order.firstIndex(where: { theme.elements[$0].id == args.string("element_id") }) else {
                throw StudioError("Choose an object and a stacking position within this layout.")
            }
            if origin != destination {
                order.insert(order.remove(at: origin), at: destination)
                for (depth, index) in order.enumerated() { theme.elements[index].z = depth }
                try state.session.storePresentationTheme(theme)
            }
            return ["ok": true]
        },
        CommandDefinition("arrange_theme_elements", "Line up several theme objects' left, right, top or bottom edges or their centers, distribute their centers evenly, or center the group on the slide, like Align Objects in the theme editor. One undo step.", [
            presentationThemeID,
            CommandField("element_ids", "array", "Unique IDs of objects on this layout.", items: ["type": "string"]),
            CommandField("mode", "string", "How to arrange them.", choices: ObjectArrangement.allCases.map(\.rawValue))
        ], result: ack, draftEdit: true) { state, args in
            var theme = try state.session.presentationTheme(args.string("theme_id"))
            guard let requested = args.raw["element_ids"] as? [String], Set(requested).count == requested.count,
                  let mode = ObjectArrangement(rawValue: args.string("mode")) else { throw StudioError("Choose different objects on this layout.") }
            var canvas = theme.editorSlide
            let indices = canvas.objects.indices.filter { requested.contains(canvas.objects[$0].id) }
            guard indices.count == requested.count else { throw StudioError("One of the selected objects is no longer on this layout.") }
            guard !indices.contains(where: { canvas.objects[$0].isLocked }) else { throw StudioError("A selected object is locked. Unlock it before arranging it.") }
            try mode.apply(to: indices, in: &canvas)
            theme.elements = canvas.objects
            try state.session.storePresentationTheme(theme)
            return ["ok": true]
        },
        CommandDefinition("edit_theme_element", "Change a theme object's position, styling, artwork, slot label or animation. Unspecified properties are preserved.", [presentationThemeID, themeElementID] + themeElementInputs,
                          result: themeElementResult, draftEdit: true) { state, args in
            var theme = try state.session.presentationTheme(args.string("theme_id"))
            let id = args.string("element_id")
            guard let i = theme.elements.firstIndex(where: { $0.id == id }) else { throw StudioError("Choose an object in this theme.") }
            try theme.elements[i].applyEditorValues(args)
            theme.collectImages(from: state.session.service.media)
            try state.session.storePresentationTheme(theme)
            return ["theme_id": theme.id, "element_id": id]
        },
        CommandDefinition("remove_theme_element", "Remove a text slot or artwork from a reusable theme.", [presentationThemeID, themeElementID],
                          result: ack, draftEdit: true) { state, args in
            var theme = try state.session.presentationTheme(args.string("theme_id"))
            let id = args.string("element_id")
            guard let i = theme.elements.firstIndex(where: { $0.id == id }) else { throw StudioError("Choose an object in this theme.") }
            theme.elements.remove(at: i)
            theme.elements.releaseSingleGroups()
            theme.collectImages(from: [])
            try state.session.storePresentationTheme(theme)
            if state.session.selectedThemeID == theme.id && state.session.selectedThemeElementID == id { state.session.selectedThemeElementID = nil }
            return ["ok": true]
        },
        CommandDefinition("apply_presentation_theme", "Apply a theme's layout, editable text styles, background and artwork to a draft slide or every current slide in a presentation. Keeps each slide's words. Its media action replaces the slides' Media cues when media actions are on (see set_theme_options) or apply_media is true. Undo restores the previous formatting.", [
            presentationThemeID, CommandField("slide_id", schema: slideID.schema, required: false), CommandField("item_id", schema: itemID.schema, required: false),
            CommandField("apply_media", "boolean", "Apply the layout's media action this time, overriding the saved option.", required: false)
        ], result: CommandField.structure([CommandField("slide_count", "integer", "Number of formatted slides.")]), draftEdit: true) { state, args in
            let theme = try state.session.presentationTheme(args.string("theme_id"))
            let slideID = args.raw["slide_id"] as? String
            let itemID = args.raw["item_id"] as? String
            guard (slideID == nil) != (itemID == nil) else { throw StudioError("Choose exactly one slide or presentation.") }
            let item: Int
            let slides: [Int]
            if let slideID {
                let p = try state.session.slideLocation(slideID)
                item = p.item
                slides = [p.slide]
            } else {
                item = try state.session.itemIndex(args.string("item_id"))
                slides = Array(state.session.service.items[item].slides.indices)
            }
            guard !slides.isEmpty else { throw StudioError("Add a slide to the presentation first.") }
            let withMedia = theme.mediaAction != nil && (args.raw["apply_media"] as? Bool ?? state.session.appliesThemeMediaActions ?? true)
            for index in slides {
                let source = state.session.service.items[item].slides[index]
                let formatted = theme.applying(to: source)
                state.session.service.items[item].slides[index] = withMedia ? theme.applyingMediaAction(to: formatted) : formatted
            }
            let existing = Set(state.session.service.media.map(\.id))
            state.session.service.media.append(contentsOf: theme.media.filter { !existing.contains($0.id) })
            state.session.recentThemeIDs = Array(([theme.id] + (state.session.recentThemeIDs ?? []).filter { $0 != theme.id }).prefix(6))
            return ["slide_count": slides.count]
        }
    ]
}

extension PresentationTheme {
    fileprivate var identityRecord: JSONRecord { ["theme_id": id, "name": name, "gallery_id": resolvedGalleryID] }

    func previewSlide(using slide: StudioSlide?) -> StudioSlide {
        let text = elements.filter { $0.elementKind == .text }.map { SlideObject(id: $0.id, text: $0.text) }
        let sample = StudioSlide(id: "theme-preview", label: name, theme: .ink, objects: text, triggersTheme: false)
        return applying(to: slide ?? sample)
    }
}
