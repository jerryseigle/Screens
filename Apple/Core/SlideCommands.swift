import Foundation

extension PresentationCommands {
    static let slideCommands: [CommandDefinition] = [
        CommandDefinition("add_slide", "Append a slide to a presentation, optionally with one text object. Selects the new draft slide.", [
            itemID, CommandField("label", "string", "Slide cue label. Defaults to Slide.", required: false),
            CommandField("text", "string", "Initial slide text. Omitting the theme leaves the Media layer untouched.", required: false), theme()
        ], result: draftResult, draftEdit: true) { state, args in
            let i = try state.session.itemIndex(args.string("item_id"))
            let content = args.string("text")
            let slide = StudioSlide(label: args.string("label", default: "Slide"), theme: SlideTheme(rawValue: args.string("theme")) ?? .aurora,
                                    objects: content.isEmpty ? [] : [TextObject(text: content)], triggersTheme: args.raw["theme"] != nil)
            state.session.service.items[i].slides.append(slide)
            state.session.selectedSlideID = slide.id
            state.session.selectedItemID = state.session.service.items[i].id
            return selectedResult(state.session)
        },
        CommandDefinition("edit_slide", "Edit a draft slide’s label, assigned Media, background color, individual announcement designation, whether it is disabled, its destination or its hot key, as the slide menu's Disable slide, Slide destination and Hot key… do.", [
            slideID, CommandField("label", "string", "Slide cue label.", required: false), theme(), announcementMode("announcement_mode"),
            CommandField("disabled", "boolean", "Disable the slide so it never goes live and Next and auto-advance pass over it, or false to enable it again.", required: false),
            CommandField("destination", "string", "all sends the slide to every display following the service. stage sends it only to stage screens, and the audience keeps the slide it has.", required: false, choices: SlideDestination.allCases.map(\.rawValue)),
            CommandField("background_color", "string", "Color drawn above Media and behind the slide's objects. Six-digit RGB starting with #. An empty string removes it.", required: false),
            CommandField("background_opacity", "number", "Opacity of the background color from 0 to 1.", required: false, min: 0, max: 1),
            CommandField("hot_key", "string", "A letter, A to Z, that shows the slide when pressed in Run, as the slide menu's Hot key… sets it. Empty removes it. Each letter belongs to one slide of a presentation.", required: false),
            CommandField("replace", "boolean", "With hot_key: when another slide of the presentation has that letter, move it to this slide instead of refusing.", required: false)
        ], result: ack, draftEdit: true) { state, args in
            let p = try state.session.slideLocation(args.string("slide_id"))
            if let key = args.raw["hot_key"] as? String {
                try state.session.service.items[p.item].setHotKey(key, forSlideAt: p.slide, replace: args.flag("replace"))
            }
            var slide = state.session.service.items[p.item].slides[p.slide]
            slide.label = args.string("label", default: slide.label)
            if let color = args.raw["background_color"] as? String { slide.backgroundColor = color.isEmpty ? nil : color }
            if let opacity = args.raw["background_opacity"] as? NSNumber { slide.backgroundOpacity = opacity.doubleValue }
            if slide.backgroundColor == nil { slide.backgroundOpacity = nil }
            try StudioValidation.background(color: slide.backgroundColor, opacity: slide.backgroundOpacity)
            if let mode = AnnouncementMode(rawValue: args.string("announcement_mode")) { slide.announcementMode = mode }
            if args.raw["disabled"] != nil { slide.disabled = args.flag("disabled") ? true : nil }
            if let destination = SlideDestination(rawValue: args.string("destination")) { slide.destination = destination == .all ? nil : destination }
            slide.theme = SlideTheme(rawValue: args.string("theme")) ?? slide.theme
            if args.raw["theme"] != nil {
                slide.backgroundMediaID = nil
                slide.triggersTheme = true
            }
            state.session.service.items[p.item].slides[p.slide] = slide
            return ["ok": true]
        },
        CommandDefinition("update_slide", "Save one complete slide edit in one undo step. Supply every slide object in the desired order. The existing live snapshot is unaffected.", [
            slideID, CommandField("label", "string", "Slide cue label."), theme(true),
            CommandField("media_id", "string", "Optional background photo ID. An empty string clears a photo and omission preserves it.", required: false),
            CommandField("objects", "array", "Complete slide objects with stable IDs, as returned by get_service. Supply a new unique ID for each new object.", items: textSchema)
        ], result: ack, draftEdit: true) { state, args in
            let p = try state.session.slideLocation(args.string("slide_id"))
            let objects = try StudioJSON.decode([TextObject].self, from: args.raw["objects"] ?? [])
            var slide = state.session.service.items[p.item].slides[p.slide]
            slide.label = args.string("label")
            if let theme = SlideTheme(rawValue: args.string("theme")), theme != slide.theme {
                slide.theme = theme
                slide.triggersTheme = true
            }
            slide.objects = objects
            if let mediaID = args.raw["media_id"] as? String {
                slide.backgroundMediaID = mediaID.isEmpty ? nil : mediaID
                if mediaID.isEmpty { slide.triggersTheme = false }
            }
            state.session.service.items[p.item].slides[p.slide] = slide
            return ["ok": true]
        },
        CommandDefinition("delete_slide", "Remove a draft slide. Its live snapshot stays on screen until another cue is sent.",
                          [slideID], result: ack, draftEdit: true) { state, args in
            let p = try state.session.slideLocation(args.string("slide_id"))
            state.session.service.items[p.item].slides.remove(at: p.slide)
            state.session.repairSelection()
            return ["ok": true]
        },
        CommandDefinition("move_slide", "Move a draft slide within its presentation. The next live take follows the updated order.", [
            slideID, CommandField("to_index", "integer", "Final zero-based position in this presentation.", min: 0)
        ], result: ack, draftEdit: true) { state, args in
            let p = try state.session.slideLocation(args.string("slide_id"))
            let target = args.integer("to_index", default: 0)
            guard state.session.service.items[p.item].slides.indices.contains(target) else { throw StudioError("The destination must be in this presentation.") }
            let slide = state.session.service.items[p.item].slides.remove(at: p.slide)
            state.session.service.items[p.item].slides.insert(slide, at: target)
            return ["ok": true]
        },
        CommandDefinition("add_text", "Add a centered text object to a draft slide and return its ID for precise editing.", [
            slideID, CommandField("text", "string", "Initial text.")
        ], result: objectResult, draftEdit: true) { state, args in
            let p = try state.session.slideLocation(args.string("slide_id"))
            let object = TextObject(text: args.string("text"))
            state.session.service.items[p.item].slides[p.slide].objects.append(object)
            return ["object_id": object.id]
        },
        CommandDefinition("edit_text", "Change any supplied text properties. Coordinates refer to the 1920 × 1080 slide canvas. This edits the draft.",
                          [objectID] + textFields, result: objectResult, draftEdit: true) { state, args in
            let p = try state.session.objectLocation(args.string("object_id"))
            try state.session.service.items[p.item].slides[p.slide].objects[p.object].applyEditorValues(args)
            return ["object_id": args.string("object_id")]
        }
    ]
}
