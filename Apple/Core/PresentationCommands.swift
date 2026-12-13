import Foundation

enum PresentationCommands {
    static let all = queryCommands + serviceCommands + slideCommands + outputCommands + mediaCommands + songImportCommands + editorCommands + styleCommands + transitionOverrideCommands
        + presentationThemeCommands + themeGalleryCommands + serviceChannelCommands + slideTimingCommands + ShowCommands.all
    static let named = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })

    static let itemID = CommandField("item_id", "string", "Stable presentation ID returned by get_service.")
    static let slideID = CommandField("slide_id", "string", "Stable slide ID returned by get_service or add_slide.")
    static let objectID = CommandField("object_id", "string", "Stable slide object ID within the service.")
    static let outputID = CommandField("output_id", "string", "Configured display ID from list_outputs.")
    static let background = CommandField("background_only", "boolean", "Take only the Media linked to this slide. Defaults to false.", required: false)
    static let textFields = [
        CommandField("text", "string", "Text to display, including line breaks.", required: false),
        CommandField("x", "number", "Horizontal center of the text box, 0 left to 1 right.", required: false, min: 0, max: 1),
        CommandField("y", "number", "Vertical center of the text box, 0 top to 1 bottom.", required: false, min: 0, max: 1),
        CommandField("z", "integer", "Drawing order. Higher numbers appear on top.", required: false, min: -10000, max: 10000),
        CommandField("color", "string", "Six-digit RGB color starting with #.", required: false),
        CommandField("font_size", "number", "Font size in pixels on the canvas: 1920 × 1080 for slides and themes, or a stage layout's own size.", required: false, min: 8, max: 400),
        CommandField("typeface", "string", "Font family. Defaults to sans.", required: false, choices: SlideTypeface.allCases.map(\.rawValue)),
        CommandField("animation", "string", "Text entrance effect.", required: false, choices: TextAnimation.allCases.map(\.rawValue)),
        CommandField("duration", "number", "Entrance duration in seconds.", required: false, min: 0, max: 30)
    ]
    static let textSchema = CommandField.structure([CommandField("id", "string", "Stable slide object ID.")] + textFields.map {
        CommandField($0.name, schema: $0.schema, required: $0.name != "typeface")
    } + elementFields.filter { !ObjectStyleOptions.names.contains($0.name) && $0.name != ObjectStyleOptions.resetField.name }
      + [CommandField("style", schema: ObjectStyleOptions.schema, required: false),
         CommandField("group_id", "string", "Stable group within this slide.", required: false),
         CommandField("spans", "array", "Formatting on parts of the words. Use format_text to change it.", required: false, items: ["type": "object"]),
                          CommandField("theme_decoration", "boolean", "Decoration placed by a presentation theme.", required: false),
                          CommandField("kind", "string", "Slide object type. Omitted on existing text objects.", required: false, choices: SlideElementKind.allCases.map(\.rawValue))])
    static func theme(_ required: Bool = false) -> CommandField {
        CommandField("theme", "string", "Built-in Media design.", required: required, choices: SlideTheme.allCases.map(\.rawValue))
    }
    static func kind(_ required: Bool = false) -> CommandField {
        CommandField("kind", "string", "Presentation type.", required: required, choices: ItemKind.allCases.map(\.rawValue))
    }
    static func announcementMode(_ name: String) -> CommandField {
        CommandField(name, "string", "Include plays this content on Announcements during normal playback. Exclude plays it on Slide. Automatic inherits the presentation’s destination for a slide and uses Slide for a presentation. Legacy announcement-type presentations are also suggested in the Announcements picker.",
                     required: false, choices: AnnouncementMode.allCases.map(\.rawValue))
    }
    static let slideSchema = CommandField.structure([
        CommandField("id", "string", "Stable slide ID."), CommandField("label", "string", "Cue label."),
        theme(true), CommandField("objects", "array", "Editable slide objects, including media, web pages and paths.", items: textSchema),
        CommandField("backgroundMediaID", "string", "Library media to trigger when this slide is taken.", required: false),
        CommandField("autoAdvanceSeconds", "number", "Seconds to hold this slide when taken. Omit for manual advance.", required: false, min: SlideTiming.minimum, max: SlideTiming.maximum),
        CommandField("triggersTheme", "boolean", "Whether this slide triggers its built-in Media design when no library media is attached.", required: false),
        transitionOverridesField, announcementMode("announcementMode"),
        CommandField("stageNotes", "string", "Private stage notes for this slide.", required: false),
        CommandField("chords", "string", "Chord cues for a song slide.", required: false),
        CommandField("backgroundColor", "string", "Color drawn above Media and behind the slide's objects.", required: false),
        CommandField("backgroundOpacity", "number", "Opacity of the slide background color.", required: false, min: 0, max: 1),
        CommandField("actions", "array", "Steps the slide runs each time it goes live.", required: false, items: ShowAction.schema),
        CommandField("groupID", "string", "Song section this slide belongs to, from list_song_sections.", required: false),
        CommandField("builds", "array", "Objects revealed one Next press at a time.", required: false, items: SlideBuild.schema),
        CommandField("disabled", "boolean", "A disabled slide never goes live, and Next and auto-advance pass over it.", required: false),
        CommandField("destination", "string", "Where the slide goes when taken for the service: all following displays, or stage screens only. Omitted means all.", required: false, choices: SlideDestination.allCases.map(\.rawValue)),
        CommandField("hotKey", "string", "The letter, A to Z, that shows this slide when pressed in Run (press_slide_hot_key). Set with edit_slide hot_key.", required: false)
    ])
    static let itemSchema = CommandField.structure([
        CommandField("id", "string", "Stable presentation ID."), CommandField("title", "string", "Presentation name."),
        CommandField("section", "string", "Service section."), kind(true),
        CommandField("slides", "array", "Slides in cue order.", items: slideSchema),
        CommandField("guides", "array", "Canvas guides shared by the slides in this presentation.", required: false, items: guideRecord),
        CommandField("loopsSlides", "boolean", "A timed last slide returns to the beginning of this presentation.", required: false),
        CommandField("sections", "array", "Song sections such as Verse 1 and Chorus.", required: false, items: ShowCommands.sectionsSchema),
        CommandField("arrangements", "array", "Running orders of sections.", required: false, items: ["type": "object"]),
        CommandField("arrangementID", "string", "The arrangement that plays.", required: false),
        CommandField("chartKey", "string", "Key the chords are written in.", required: false),
        CommandField("playingKey", "string", "Key the band plays.", required: false),
        CommandField("timing", "object", "When each slide comes in the song's recording.", required: false),
        CommandField("notes", "string", "Presentation notes for the whole presentation, which stage layouts can show. Set them with edit_presentation.", required: false),
        transitionOverridesField, announcementMode("announcementMode"),
        CommandField("songCredits", schema: CommandField.structure([
            CommandField("authors", "array", "Writers credited by the song provider.", items: ["type": "string"]),
            CommandField("copyright", "string", "Supplied copyright text.", required: false),
            CommandField("ccliNumber", "string", "CCLI work identifier.", required: false),
            CommandField("source", "string", "Song import source."),
            CommandField("licenseNumber", "string", "Church license number printed in the imported text.", required: false),
            CommandField("sourceFooter", "string", "Original footer supplied by the provider, including rights and publishers.", required: false)
        ]), required: false)
    ])
    static func serviceStructure(media: JSONRecord) -> JSONRecord {
        CommandField.structure([
            CommandField("id", "string", "Local or provider service identifier. An imported older file receives a new ID.", required: false),
            CommandField("scheduledDate", "string", "Local service date, YYYY-MM-DD.", required: false),
            CommandField("version", "integer", "Portable Screens service format version, currently 1."),
            CommandField("title", "string", "Service title."), CommandField("items", "array", "Service order.", items: itemSchema),
            CommandField("media", "array", "Reusable photo library.", required: false, items: media)
        ])
    }
    static let serviceSchema = serviceStructure(media: assetDocument)
    static let outputSchema = CommandField.structure([
        CommandField("id", "string", "Stable configured output ID."), CommandField("name", "string", "Display name."),
        CommandField("look", schema: lookSchema),
        CommandField("screen_number", "integer", "One-based number for this display."),
        CommandField("assignedScreen", "string", "The screen it goes to, from list_screens, as computer ID / display key.", required: false),
        CommandField("computer", "string", "The computer it belongs to until it has a screen. With neither, it shows on every Mac.", required: false),
        CommandField("playback_slide_id", "string", "Service cue used by this output’s Next and Previous controls.", required: false),
        CommandField("live", schema: CommandField.structure([
            CommandField("serviceID", "string", "Source service ID for this cue.", required: false),
            CommandField("itemID", "string", "Source presentation ID."), CommandField("itemTitle", "string", "Title when sent live."),
            CommandField("itemKind", "string", "Presentation kind when the cue went live; used for display theme exceptions.", required: false, choices: ItemKind.allCases.map(\.rawValue)),
            CommandField("slide", schema: slideSchema), CommandField("backgroundOnly", "boolean", "True when the text is hidden."),
            CommandField("takeID", "string", "Unique ID for this playback of the slide."),
            transitionOverridesField,
            CommandField("mediaHidden", "boolean", "The media channel was cleared on this display.", required: false),
            CommandField("restoreTextOnStep", "boolean", "The text was cleared for this cue only.", required: false)
        ]), required: false),
        CommandField("channels", schema: channelStateSchema, required: false)
    ])
    static let ack = CommandField.structure([CommandField("ok", "boolean", "Command completed.")])
    static let draftResult = CommandField.structure([itemID, CommandField("slide_id", "string", "Selected slide ID, if any.", required: false)])
    static let objectResult = CommandField.structure([objectID])

    static func selectedResult(_ session: StudioSession) -> JSONRecord {
        var result: JSONRecord = [:]
        if let id = session.selectedItemID { result["item_id"] = id }
        if let id = session.selectedSlideID { result["slide_id"] = id }
        return result
    }

    static let queryCommands: [CommandDefinition] = [
        CommandDefinition("get_service", "Read the complete editable service, cue order and text objects. Use their IDs in later edits.", [],
                          result: wrap("service", serviceStructure(media: assetSummary)), readOnly: true) { state, _ in
            var service = state.session.service
            let assets = service.media.map(\.summary)
            service.media = []
            var result = try StudioJSON.dictionary(service)
            result["media"] = assets
            return ["service": result]
        },
        CommandDefinition("get_edit_history", "Check whether Undo or Redo is available for service, library and theme edits, including any display assignment preventing an undo or redo.", [],
                          result: CommandField.structure([CommandField("can_undo", "boolean", "A draft edit is available to undo."),
                                                          CommandField("can_redo", "boolean", "An undone edit is available to redo."),
                                                          CommandField("undo_blocked_reason", "string", "Why the latest edit cannot currently be undone.", required: false),
                                                          CommandField("redo_blocked_reason", "string", "Why the latest undone edit cannot currently be reapplied.", required: false)]),
                          readOnly: true) { state, _ in
            var result: JSONRecord = ["can_undo": state.canUndo, "can_redo": state.canRedo]
            result["undo_blocked_reason"] = state.undo.last?.blockedReason(in: state.session)
            result["redo_blocked_reason"] = state.redo.last?.blockedReason(in: state.session)
            return result
        },
        CommandDefinition("get_selection", "Read the current operator selection. A selected slide may differ from what is live.", [],
                          result: CommandField.structure([
                            CommandField("item_id", "string", "Selected presentation.", required: false),
                            CommandField("slide_id", "string", "Selected slide.", required: false),
                            CommandField("output_id", "string", "Selected output.", required: false)
                          ]), readOnly: true) { state, _ in
            var result = selectedResult(state.session)
            if let id = state.session.selectedOutputID { result["output_id"] = id }
            return result
        },
        CommandDefinition("list_outputs", "List configured display IDs, numbers, names and their live content. Read channels for independent live content.", [],
                          result: CommandField.structure([CommandField("outputs", "array", "Configured outputs.", items: outputSchema)]), readOnly: true) { state, _ in
            ["outputs": try state.session.outputs.indices.map { try state.session.outputRecord($0) }]
        },
        CommandDefinition("get_output_state", "Read the snapshot being sent to a configured output. Read channels for independent live content.",
                          [outputID], result: wrap("output", outputSchema), readOnly: true) { state, args in
            ["output": try state.session.outputRecord(state.session.outputIndex(args.string("output_id")))]
        },
        CommandDefinition("export_service", "Return the portable service document, containing all presentations and slides. Display setup stays on this device. Linked videos up to 64 MiB are carried inside it; longer ones stay linked to this Mac (list_media shows them with linked true), to copy along and relink with relink_media.", [],
                          result: wrap("document", serviceSchema), readOnly: true) { state, _ in
            ["document": try StudioJSON.dictionary(state.session.service.portable().service)]
        }
    ]

    static func wrap(_ key: String, _ schema: JSONRecord) -> JSONRecord {
        CommandField.structure([CommandField(key, schema: schema)])
    }
}

extension StudioSession {
    func itemIndex(_ id: String) throws -> Int {
        guard let index = service.items.firstIndex(where: { $0.id == id }) else { throw StudioError("Presentation not found: \(id).") }
        return index
    }

    func slideLocation(_ id: String) throws -> (item: Int, slide: Int) {
        for (i, item) in service.items.enumerated() {
            if let j = item.slides.firstIndex(where: { $0.id == id }) { return (i, j) }
        }
        throw StudioError("Slide not found: \(id).")
    }

    func objectLocation(_ id: String) throws -> (item: Int, slide: Int, object: Int) {
        for (i, item) in service.items.enumerated() {
            for (j, slide) in item.slides.enumerated() {
                if let k = slide.objects.firstIndex(where: { $0.id == id }) { return (i, j, k) }
            }
        }
        throw StudioError("Text object not found: \(id).")
    }

    func outputIndex(_ id: String) throws -> Int {
        guard let index = outputs.firstIndex(where: { $0.id == id }) else { throw StudioError("Display not found: \(id).") }
        return index
    }

    func outputRecord(_ index: Int, preview: StudioOutput? = nil) throws -> JSONRecord {
        let effective = preview ?? effectiveOutput(outputs[index])
        var snapshot = effective
        // Discovery and live-state reads never serialize the photo bytes.
        snapshot.channels = nil
        snapshot.announcementPlayback = nil
        snapshot.live?.backgroundMedia = nil
        snapshot.live?.objectMedia = nil
        snapshot.live?.followsServiceTiming = nil
        snapshot.live?.hasExplicitDestination = nil
        var output = try StudioJSON.dictionary(snapshot)
        output["look"] = effective.displayLook.record
        output["channels"] = effective.channelRecord
        output["screen_number"] = index + 1
        output["playback_slide_id"] = effective.playbackSlideID(in: service)
        return output
    }
}
