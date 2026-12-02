import Foundation

/// How Sync keeps slides in step: a playback app's song and playhead, MIDI section markers, the spoken guide
/// track, or the singer's voice. All of it listens on this Mac only, and nothing is sent anywhere.
struct BandSyncSetup: Codable, Equatable {
    /// Playback apps send song, playhead and section messages to this port. Screens also advertises it with Bonjour.
    var playbackEnabled = false
    var playbackPort = 7730
    /// Move slides along the song's timing as the playhead moves.
    var followTiming = true
    var midiSectionsEnabled = false
    var midiSectionsChannel = 16
    /// MIDI note or program numbers mapped to section names, such as 1: Verse 1.
    var midiSections: [String: String] = BandSyncSetup.standardSections
    var guideEnabled = false
    var guideDeviceUID = ""
    /// The input channel the guide track arrives on, counting from 1.
    var guideChannel = 1
    var vocalEnabled = false
    var vocalDeviceUID = ""
    var vocalChannel = 1
    /// Put the next slide up when the singer reaches this many words from the end of the current one.
    var vocalLeadWords = 2
    /// The guide or vocal recognizer's language.
    var language = "en-US"

    static let standardSections: [String: String] = [
        "1": "Intro", "2": "Verse 1", "3": "Verse 2", "4": "Verse 3", "5": "Verse 4", "6": "Pre-Chorus", "7": "Chorus",
        "8": "Chorus 2", "9": "Bridge", "10": "Bridge 2", "11": "Tag", "12": "Instrumental", "13": "Interlude",
        "14": "Vamp", "15": "Outro", "16": "Ending", "17": "Turnaround", "18": "Breakdown"
    ]

    var record: JSONRecord {
        ["playback": ["enabled": playbackEnabled, "port": playbackPort, "follow_timing": followTiming],
         "midi_sections": ["enabled": midiSectionsEnabled, "channel": midiSectionsChannel, "map": midiSections],
         "guide": ["enabled": guideEnabled, "device_uid": guideDeviceUID, "channel": guideChannel],
         "vocal": ["enabled": vocalEnabled, "device_uid": vocalDeviceUID, "channel": vocalChannel, "lead_words": vocalLeadWords],
         "language": language]
    }
}

/// When each slide comes in a song's recording, so slides land where the words are sung.
struct SongTiming: Codable, Equatable {
    struct Cue: Codable, Equatable {
        var slideID: String
        var occurrence: Int
        var time: Double
        var record: JSONRecord { ["slide_id": slideID, "occurrence": occurrence, "time": time] }
    }
    var cues: [Cue] = []
    /// manual, audio (heard from the recording) or playback (from a playback app's song map).
    var source = "manual"
    var duration: Double?
    var record: JSONRecord {
        var result: JSONRecord = ["source": source, "cues": cues.map(\.record)]
        result["duration"] = duration
        return result
    }

    /// The slide that should be up at a moment of the song.
    func cue(at time: Double) -> Cue? { cues.last { $0.time <= time + 0.05 } }
}

struct BackupSettings: Codable, Equatable {
    var enabled = true
    var keep = 30
    var intervalHours = 24.0
    var record: JSONRecord { ["enabled": enabled, "keep": keep, "interval_hours": intervalHours] }
}

struct LibrarySettings: Codable, Equatable {
    /// The last automatic backup, so a new one is made only when it is due.
    var lastBackup: Date?
}

extension ShowCommands {
    static let bandSettingsCommands: [CommandDefinition] = [
        CommandDefinition("get_band_sync", "Read the Sync settings: how slides keep in step with a playback app, MIDI section markers, the guide track and the singer's voice.", [],
                          result: CommandField.structure([CommandField("band", "object", "Band following settings.")]), readOnly: true) { state, _ in
            ["band": state.session.showSetup.band.record]
        },
        CommandDefinition("set_band_sync", "Change the Sync settings: how slides keep in step with the music. Each way listens on this Mac only.",
                          [CommandField("playback_enabled", "boolean", "Listen for a playback app's song, playhead and sections.", required: false),
                           CommandField("playback_port", "integer", "Port for playback apps.", required: false, min: 1024, max: 65535),
                           CommandField("follow_timing", "boolean", "Move slides along a timed song as the playhead moves.", required: false),
                           CommandField("midi_sections_enabled", "boolean", "Go to a section when a MIDI marker arrives.", required: false),
                           CommandField("midi_sections_channel", "integer", "Channel the markers come on.", required: false, min: 1, max: 16),
                           CommandField("guide_enabled", "boolean", "Listen to the guide track's spoken calls, such as \"Chorus\".", required: false),
                           CommandField("guide_device_uid", "string", "Audio input from list_audio_devices the guide track comes in on.", required: false),
                           CommandField("guide_channel", "integer", "Input channel of the guide track.", required: false, min: 1, max: 64),
                           CommandField("vocal_enabled", "boolean", "Follow the singer's voice and move slides as the words are sung.", required: false),
                           CommandField("vocal_device_uid", "string", "Audio input with the isolated vocal.", required: false),
                           CommandField("vocal_channel", "integer", "Input channel of the vocal.", required: false, min: 1, max: 64),
                           CommandField("vocal_lead_words", "integer", "Put the next slide up this many words before the end of the current one.", required: false, min: 1, max: 6),
                           CommandField("language", "string", "Recognizer language, such as en-US or es-ES.", required: false)],
                          result: CommandField.structure([CommandField("band", "object", "Band following settings.")]), draftEdit: true) { state, args in
            var band = state.session.showSetup.band
            if let v = args.optionalFlag("playback_enabled") { band.playbackEnabled = v }
            if let v = args.optionalNumber("playback_port") { band.playbackPort = Int(v) }
            if let v = args.optionalFlag("follow_timing") { band.followTiming = v }
            if let v = args.optionalFlag("midi_sections_enabled") { band.midiSectionsEnabled = v }
            if let v = args.optionalNumber("midi_sections_channel") { band.midiSectionsChannel = Int(v) }
            if let v = args.optionalFlag("guide_enabled") { band.guideEnabled = v }
            if let v = args.optionalString("guide_device_uid") { band.guideDeviceUID = v }
            if let v = args.optionalNumber("guide_channel") { band.guideChannel = Int(v) }
            if let v = args.optionalFlag("vocal_enabled") { band.vocalEnabled = v }
            if let v = args.optionalString("vocal_device_uid") { band.vocalDeviceUID = v }
            if let v = args.optionalNumber("vocal_channel") { band.vocalChannel = Int(v) }
            if let v = args.optionalNumber("vocal_lead_words") { band.vocalLeadWords = Int(v) }
            if let v = args.optionalString("language") { band.language = v }
            state.session.showSetup.band = band
            return ["band": band.record]
        },
        CommandDefinition("set_midi_section_map", "Choose which MIDI note or program number means which section, for playback apps that send a marker at each section.",
                          [CommandField("map", "object", "Numbers (as text) mapped to section names, such as {\"7\": \"Chorus\"}."),
                           CommandField("replace", "boolean", "Replace the whole map instead of changing only these numbers.", required: false)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let changes = (args.raw["map"] as? JSONRecord ?? [:]).compactMapValues { $0 as? String }
            for key in changes.keys { guard let n = Int(key), (0...127).contains(n) else { throw StudioError("Use numbers 0 to 127.") } }
            if args.flag("replace") { state.session.showSetup.band.midiSections = changes }
            else { for (key, name) in changes { state.session.showSetup.band.midiSections[key] = name.isEmpty ? nil : name } }
            return ["ok": true]
        },
        CommandDefinition("get_song_timing", "Read when each slide of a song comes in its recording.", [songItem],
                          result: CommandField.structure([CommandField("timing", "object", "Timing.", required: false)]), readOnly: true) { state, args in
            let item = state.session.service.items[try state.session.itemIndex(args.string("item_id"))]
            return item.timing.map { ["timing": $0.record] } ?? [:]
        },
        CommandDefinition("set_song_timing", "Set when each slide comes in a song's recording, in seconds from the start. Slides then follow a playback app's playhead.",
                          [songItem, CommandField("cues", "array", "Each slide's time.", items: CommandField.structure([
                            CommandField("slide_id", "string", "Slide."), CommandField("occurrence", "integer", "Which time the slide comes, for repeated sections. Defaults to 1.", required: false, min: 1),
                            CommandField("time", "number", "Seconds from the start.", min: 0)])),
                           CommandField("source", "string", "manual, audio or playback.", required: false, choices: ["manual", "audio", "playback"]),
                           CommandField("duration", "number", "Length of the recording.", required: false, min: 0)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.itemIndex(args.string("item_id"))
            let slides = Set(state.session.service.items[index].slides.map(\.id))
            let cues = try (args.raw["cues"] as? [JSONRecord] ?? []).map { record -> SongTiming.Cue in
                let id = record["slide_id"] as? String ?? ""
                guard slides.contains(id) else { throw StudioError("Each timing cue needs a slide of this song.") }
                return SongTiming.Cue(slideID: id, occurrence: (record["occurrence"] as? NSNumber)?.intValue ?? 1, time: (record["time"] as? NSNumber)?.doubleValue ?? 0)
            }.sorted { $0.time < $1.time }
            state.session.service.items[index].timing = cues.isEmpty ? nil : SongTiming(cues: cues, source: args.string("source", default: "manual"), duration: args.optionalNumber("duration"))
            return ["ok": true]
        },
        CommandDefinition("nudge_song_timing", "Move some or all of a song's slide times earlier or later.",
                          [songItem, CommandField("seconds", "number", "Seconds later (positive) or earlier (negative).", min: -60, max: 60),
                           CommandField("slide_ids", "array", "Only these slides. Omit for all.", required: false, items: ["type": "string"])],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.itemIndex(args.string("item_id"))
            guard var timing = state.session.service.items[index].timing else { throw StudioError("This song has no timing yet.") }
            let only = args.strings("slide_ids").map(Set.init)
            let shift = args.number("seconds", default: 0)
            for cue in timing.cues.indices where only?.contains(timing.cues[cue].slideID) ?? true { timing.cues[cue].time = max(0, timing.cues[cue].time + shift) }
            timing.cues.sort { $0.time < $1.time }
            timing.source = "manual"
            state.session.service.items[index].timing = timing
            return ["ok": true]
        }
    ]

    static let backupSettingsCommands: [CommandDefinition] = [
        CommandDefinition("get_backup_settings", "Read whether Screens backs up the library automatically, how often, and how many backups it keeps.", [],
                          result: CommandField.structure([CommandField("backups", "object", "Backup settings."), CommandField("last_backup", "string", "When the last automatic backup was made.", required: false)]), readOnly: true) { state, _ in
            var result: JSONRecord = ["backups": state.session.showSetup.backups.record]
            result["last_backup"] = state.session.showSetup.library.lastBackup.map { ISO8601DateFormatter().string(from: $0) }
            return result
        },
        CommandDefinition("set_backup_settings", "Turn automatic backups on or off, and choose how often they are made and how many are kept.",
                          [CommandField("enabled", "boolean", "Back up automatically.", required: false),
                           CommandField("keep", "integer", "Backups kept; older ones are removed.", required: false, min: 1, max: 365),
                           CommandField("interval_hours", "number", "Hours between automatic backups.", required: false, min: 1, max: 168)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            if let v = args.optionalFlag("enabled") { state.session.showSetup.backups.enabled = v }
            if let v = args.optionalNumber("keep") { state.session.showSetup.backups.keep = Int(v) }
            if let v = args.optionalNumber("interval_hours") { state.session.showSetup.backups.intervalHours = v }
            return ["ok": true]
        }
    ]

    static let serviceFolderCommands: [CommandDefinition] = [
        CommandDefinition("replace_presentation", "Replace a presentation in the service with a complete new version that keeps its ID and place, in one undo step, such as filling a song from Planning Center.",
                          [CommandField("item", schema: PresentationCommands.itemSchema)], result: CommandField.structure([PresentationCommands.itemID]), draftEdit: true) { state, args in
            let item = try StudioJSON.decode(ServiceItem.self, from: args.raw["item"] ?? [:])
            let index = try state.session.itemIndex(item.id)
            state.session.service.items[index] = item
            if state.session.selectedItemID == item.id { state.session.selectedSlideID = item.slides.first?.id }
            return ["item_id": item.id]
        },
        CommandDefinition("add_library_presentation", "Save a prepared presentation straight into the library for reuse, without adding it to a service, as importing a ProPresenter library does.",
                          [CommandField("item", schema: PresentationCommands.itemSchema)],
                          result: CommandField.structure([CommandField("presentation_id", "string", "Library presentation.")]), draftEdit: true) { state, args in
            let item = try StudioJSON.decode(ServiceItem.self, from: args.raw["item"] ?? [:])
            guard item.usedMediaIDs.isEmpty else { throw StudioError("Add presentations with pictures to the service first, then save them to the library.") }
            let entry = LibraryPresentation(sourceServiceID: "import", item: item, media: [])
            state.session.savedPresentations = (state.session.savedPresentations ?? []) + [entry]
            return ["presentation_id": entry.id]
        },
        CommandDefinition("list_service_folders", "List folders of services, such as Sunday mornings, Youth and Special events.", [],
                          result: CommandField.structure([CommandField("folders", "array", "Folders with their service IDs in order.", items: ShowGroup.schema)]), readOnly: true) { state, _ in
            ["folders": state.session.showSetup.serviceFolders.map(\.record)]
        },
        CommandDefinition("set_service_folders", "Replace the folders of services. A service in no folder is listed on its own.",
                          [CommandField("folders", "array", "Every folder, in order, with the services it holds.", items: ShowGroup.schema)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            state.session.showSetup.serviceFolders = try groups(args.raw["folders"], "service")
            return ["ok": true]
        },
        CommandDefinition("add_placeholder", "Leave a placeholder in the service order for something to fill later, such as the sermon or a song not chosen yet.",
                          [CommandField("title", "string", "What will go here."), CommandField("section", "string", "Service section.", required: false),
                           CommandField("kind", "string", "What it will be.", required: false, choices: ItemKind.allCases.map(\.rawValue)),
                           CommandField("index", "integer", "Position in the service. Omit for the end.", required: false, min: 0)],
                          result: CommandField.structure([PresentationCommands.itemID]), draftEdit: true) { state, args in
            try StudioValidation.name(args.string("title"), "Placeholder title")
            var item = ServiceItem(title: args.string("title"), section: args.string("section", default: state.session.service.items.last?.section ?? "Service"),
                                   kind: ItemKind(rawValue: args.string("kind")) ?? .message, slides: [])
            item.placeholder = true
            let position = min(args.integer("index", default: state.session.service.items.count), state.session.service.items.count)
            state.session.service.items.insert(item, at: position)
            return ["item_id": item.id]
        },
        CommandDefinition("fill_placeholder", "Replace a placeholder with a presentation from the library, keeping its place in the service.",
                          [PresentationCommands.itemID, CommandField("presentation_id", "string", "Library presentation from list_library_presentations.")],
                          result: CommandField.structure([PresentationCommands.itemID]), draftEdit: true) { state, args in
            let index = try state.session.itemIndex(args.string("item_id"))
            guard state.session.service.items[index].placeholder == true else { throw StudioError("That item is not a placeholder.") }
            guard let saved = state.session.savedPresentations?.first(where: { $0.id == args.string("presentation_id") }) else { throw StudioError("Choose a presentation from the library.") }
            var item = saved.item.independentCopy()
            item.section = state.session.service.items[index].section
            for asset in saved.media where !state.session.service.media.contains(where: { $0.id == asset.id }) { state.session.service.media.append(asset) }
            state.session.service.items[index] = item
            return ["item_id": item.id]
        }
    ]
}
