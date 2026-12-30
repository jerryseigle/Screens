import Foundation

/// How Director keeps slides in step: a playback app's song and playhead, MIDI section markers, the spoken guide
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
    /// Every channel of the device Director follows, such as the lead vocal's and the preacher's. Nil is the one channel
    /// chosen before there could be several.
    var vocalChannels: [Int]?
    var followedChannels: [Int] { vocalChannels ?? [vocalChannel] }
    /// What each of those channels is for. One that isn't here is a leading microphone.
    var vocalRoles: [String: MicrophoneRole]?
    func role(of channel: Int) -> MicrophoneRole { vocalRoles?["\(channel)"] ?? .lead }
    func channels(for role: MicrophoneRole) -> [Int] { followedChannels.filter { self.role(of: $0) == role } }
    /// The channels Director listens to. The control room's do nothing yet, so their microphones aren't even opened.
    var heardChannels: [Int] { followedChannels.filter { role(of: $0) != .control } }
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
         "vocal": ["enabled": vocalEnabled, "device_uid": vocalDeviceUID, "channel": vocalChannel, "channels": followedChannels, "background_channels": channels(for: .background), "control_channels": channels(for: .control), "lead_words": vocalLeadWords],
         "language": language]
    }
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
        CommandDefinition("get_band_sync", "Read the Director settings: how slides keep in step with a playback app, MIDI section markers, the guide track and the singer's voice.", [],
                          result: CommandField.structure([CommandField("band", "object", "Band following settings.")]), readOnly: true) { state, _ in
            ["band": state.session.showSetup.band.record]
        },
        CommandDefinition("set_band_sync", "Change the Director settings: how slides keep in step with the music. Each computer has its own; set_up_computer runs this for another computer, on or off.",
                          [CommandField("playback_enabled", "boolean", "Listen for a playback app's song, playhead and sections.", required: false),
                           CommandField("playback_port", "integer", "Port for playback apps.", required: false, min: 1024, max: 65535),
                           CommandField("follow_timing", "boolean", "Move slides along a timed song as the playhead moves.", required: false),
                           CommandField("midi_sections_enabled", "boolean", "Go to a section when a MIDI marker arrives.", required: false),
                           CommandField("midi_sections_channel", "integer", "Channel the markers come on.", required: false, min: 1, max: 16),
                           CommandField("guide_enabled", "boolean", "Listen to the guide track's spoken calls, such as \"Chorus\".", required: false),
                           CommandField("guide_device_uid", "string", "Audio input from list_audio_devices the guide track comes in on.", required: false),
                           CommandField("guide_channel", "integer", "Input channel of the guide track.", required: false, min: 1, max: 64),
                           CommandField("vocal_enabled", "boolean", "Turn on Director, which follows whoever sings or speaks. The same switch as set_director enabled.", required: false),
                           CommandField("vocal_device_uid", "string", "Audio input Director hears, from list_audio_devices. Empty uses the default input.", required: false),
                           CommandField("vocal_channel", "integer", "Follow only this input channel. vocal_channels follows several.", required: false, min: 1, max: 64),
                           CommandField("vocal_channels", "array", "Every input channel Director follows, such as the lead vocal's and the preacher's microphones, up to 8. list_audio_devices says how many the input has.", required: false, items: ["type": "integer", "minimum": 1, "maximum": 128]),
                           CommandField("background_channels", "array", "Which of vocal_channels are the background singers' or choir's. Director follows them before the leading microphones whenever they sing. The channels in neither list are leading microphones: the worship leader's, the preacher's and anyone else's who speaks.", required: false, items: ["type": "integer", "minimum": 1, "maximum": 128]),
                           CommandField("control_channels", "array", "Which of vocal_channels are the control room's. For now this only names them: Director doesn't listen to them, and nothing said there does anything.", required: false, items: ["type": "integer", "minimum": 1, "maximum": 128]),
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
            if let v = args.optionalFlag("vocal_enabled") { band.vocalEnabled = v; state.session.showSetup.director.enabled = v }
            if let v = args.optionalString("vocal_device_uid"), v != band.vocalDeviceUID {
                band.vocalDeviceUID = v
                // Another device's channels are other microphones.
                band.vocalChannel = 1
                band.vocalChannels = nil
                band.vocalRoles = nil
            }
            if let v = args.optionalNumber("vocal_channel") { band.vocalChannel = Int(v); band.vocalChannels = nil }
            if let list = args.raw["vocal_channels"] as? [Any] {
                let channels = Set(list.compactMap { ($0 as? NSNumber)?.intValue }).sorted()
                guard channels.count == Set(list.compactMap { $0 as? NSNumber }).count, channels.allSatisfy({ (1...128).contains($0) }) else { throw StudioError("Use channel numbers from 1.") }
                // Each one is listened to by itself, which takes work, so a whole mixer isn't.
                guard channels.count <= 8 else { throw StudioError("Choose up to 8 channels.") }
                band.vocalChannels = channels
                if let first = channels.first { band.vocalChannel = first }
            }
            for (name, role) in [("background_channels", MicrophoneRole.background), ("control_channels", .control)] {
                guard let list = args.raw[name] as? [Any] else { continue }
                let channels = list.compactMap { ($0 as? NSNumber)?.intValue }
                guard channels.allSatisfy(band.followedChannels.contains) else { throw StudioError("Put those channels in vocal_channels too, so Director hears them.") }
                var roles = (band.vocalRoles ?? [:]).filter { $0.value != role }
                for channel in channels { roles["\(channel)"] = role }
                band.vocalRoles = roles
            }
            if let roles = band.vocalRoles { band.vocalRoles = roles.filter { band.followedChannels.map(String.init).contains($0.key) } }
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
        CommandDefinition("add_library_presentation", "Save a prepared presentation straight into the library for reuse, without adding it to a service, as importing files to the library does.",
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
