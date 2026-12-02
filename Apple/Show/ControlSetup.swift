import Foundation

/// How other equipment drives Screens: MIDI, the MIDI note map, network commands and the mappings that turn
/// an incoming message into steps. Everything that listens is off until the operator turns it on.
struct ControlSetup: Codable, Equatable {
    var midiEnabled = false
    /// MIDI sources to listen to, by name. Empty listens to every source.
    var midiSources: [String] = []
    /// Where send_midi goes when a step names no destination.
    var midiOutput = ""
    var noteMap = MIDINoteMap()
    var mappings: [ControlMapping] = []
    var network = NetworkControlSetup()
    /// Lightkey's address for lighting cues.
    var lightkeyHost = "127.0.0.1"
    var lightkeyPort = 21600

    init() {}
    private enum CodingKeys: String, CodingKey { case midiEnabled, midiSources, midiOutput, noteMap, mappings, network, lightkeyHost, lightkeyPort }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        midiEnabled = (try? values.decode(Bool.self, forKey: .midiEnabled)) ?? false
        midiSources = (try? values.decode([String].self, forKey: .midiSources)) ?? []
        midiOutput = (try? values.decode(String.self, forKey: .midiOutput)) ?? ""
        noteMap = (try? values.decode(MIDINoteMap.self, forKey: .noteMap)) ?? MIDINoteMap()
        mappings = (try? values.decode([ControlMapping].self, forKey: .mappings)) ?? []
        network = (try? values.decode(NetworkControlSetup.self, forKey: .network)) ?? NetworkControlSetup()
        lightkeyHost = (try? values.decode(String.self, forKey: .lightkeyHost)) ?? "127.0.0.1"
        lightkeyPort = (try? values.decode(Int.self, forKey: .lightkeyPort)) ?? 21600
    }

    var record: JSONRecord {
        ["midi_enabled": midiEnabled, "midi_sources": midiSources, "midi_output": midiOutput, "note_map": noteMap.record,
         "mappings": mappings.map(\.record), "network": network.record, "lightkey_host": lightkeyHost, "lightkey_port": lightkeyPort]
    }
}

/// Ports Screens listens on. Other computers are refused unless allowed, and then only from listed addresses.
struct NetworkControlSetup: Codable, Equatable {
    var tcpEnabled = false, tcpPort = 7720
    var udpEnabled = false, udpPort = 7721
    var oscEnabled = false, oscPort = 7722
    var httpEnabled = false, httpPort = 7723
    var rossTalkEnabled = false, rossTalkPort = 7788
    /// Answer the requests ProPresenter's published network API documents, so apps built for it can drive Screens.
    var apiEnabled = false, apiPort = 50050
    /// Playback apps send song, playhead and section messages here (see BandSyncSetup).
    var allowOtherComputers = false
    /// With other computers allowed, only these addresses. Empty allows any address on the network.
    var allowedAddresses: [String] = []
    /// HTTP and the API ask for this password when it is set. Kept in the keychain, never in the saved file.
    var requiresPassword = false

    var record: JSONRecord {
        ["tcp": ["enabled": tcpEnabled, "port": tcpPort], "udp": ["enabled": udpEnabled, "port": udpPort],
         "osc": ["enabled": oscEnabled, "port": oscPort], "http": ["enabled": httpEnabled, "port": httpPort],
         "rosstalk": ["enabled": rossTalkEnabled, "port": rossTalkPort], "presentation_api": ["enabled": apiEnabled, "port": apiPort],
         "allow_other_computers": allowOtherComputers, "allowed_addresses": allowedAddresses, "requires_password": requiresPassword]
    }

    var ports: [(name: String, enabled: Bool, port: Int)] {
        [("tcp", tcpEnabled, tcpPort), ("udp", udpEnabled, udpPort), ("osc", oscEnabled, oscPort), ("http", httpEnabled, httpPort),
         ("rosstalk", rossTalkEnabled, rossTalkPort), ("presentation_api", apiEnabled, apiPort)]
    }
}

/// The MIDI note map: each function on its own note, on one channel, with the velocity as the number for the
/// indexed functions (velocity 3 on Trigger macro runs the third macro). The default note numbers follow the
/// layout ProPresenter publishes in its MIDI settings, so a controller set up for that layout works unchanged.
struct MIDINoteMap: Codable, Equatable {
    enum Function: String, CaseIterable {
        case clearAll = "clear_all", clearSlide = "clear_slide", clearMedia = "clear_media", clearAnnouncements = "clear_announcements"
        case clearOverlays = "clear_overlays", clearMessages = "clear_messages", clearAudio = "clear_audio", clearToLogo = "clear_to_logo"
        case startTimer = "start_timer", stopTimer = "stop_timer", resetTimer = "reset_timer"
        case selectService = "select_service", selectItem = "select_item", triggerSlide = "trigger_slide"
        case triggerMedia = "trigger_media", selectMusicPlaylist = "select_music_playlist", triggerMusic = "trigger_music"
        case selectOverlayGroup = "select_overlay_group", toggleOverlay = "toggle_overlay", selectMacroGroup = "select_macro_group", triggerMacro = "trigger_macro"

        /// The published layout's note numbers, counted from its base of 100.
        var defaultOffset: Int {
            switch self {
            case .clearAll: 0
            case .clearSlide: 1
            case .clearMedia: 2
            case .clearAnnouncements: 3
            case .clearOverlays: 4
            case .clearMessages: 5
            case .clearAudio: 6
            case .clearToLogo: 7
            case .startTimer: 8
            case .stopTimer: 9
            case .resetTimer: 10
            case .selectService: 17
            case .selectItem: 18
            case .triggerSlide: 19
            case .triggerMedia: 21
            case .selectMusicPlaylist: 22
            case .triggerMusic: 23
            case .selectOverlayGroup: 24
            case .toggleOverlay: 25
            case .selectMacroGroup: 26
            case .triggerMacro: 27
            }
        }
        var title: String { rawValue.replacingOccurrences(of: "_", with: " ").capitalized }
        /// Functions that use the velocity as the number of the thing they act on.
        var indexed: Bool { ![.clearAll, .clearSlide, .clearMedia, .clearAnnouncements, .clearOverlays, .clearMessages, .clearAudio, .clearToLogo].contains(self) }
    }

    var enabled = false
    var channel = 2
    var base = 100
    /// Changed notes by function. A missing function uses its default; -1 turns it off.
    var notes: [String: Int] = [:]
    /// Listen only to this MIDI source. Empty listens to every source.
    var source = ""

    func note(_ function: Function) -> Int? {
        let note = notes[function.rawValue] ?? base + function.defaultOffset
        return (0...127).contains(note) ? note : nil
    }

    func function(for note: Int) -> Function? { Function.allCases.first { self.note($0) == note } }

    var record: JSONRecord {
        ["enabled": enabled, "channel": channel, "base": base, "source": source,
         "notes": Dictionary(uniqueKeysWithValues: Function.allCases.map { ($0.rawValue, note($0) ?? -1) })]
    }

    static func noteName(_ note: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        return (0...127).contains(note) ? names[note % 12] + String(note / 12 - 2) : "off"
    }
}

/// What an incoming message must be to run a mapping's steps.
struct ControlTrigger: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case midiNote = "midi_note", midiControl = "midi_cc", midiProgram = "midi_program"
        case osc, text, rossTalkGPI = "rosstalk_gpi", rossTalkCC = "rosstalk_cc"
    }
    var kind: Kind
    /// MIDI channel 1 to 16, or nil for any.
    var channel: Int?
    /// Note, controller, program, GPI or custom control number.
    var number: Int?
    /// For a controller: the value that triggers, or nil for any value above zero. For RossTalk CC: the bank.
    var value: Int?
    /// OSC address or text command.
    var text: String?

    var title: String {
        switch kind {
        case .midiNote: "MIDI note \(number ?? 0) (\(MIDINoteMap.noteName(number ?? 0)))" + (channel.map { " ch \($0)" } ?? "")
        case .midiControl: "MIDI CC \(number ?? 0)" + (value.map { " = \($0)" } ?? "") + (channel.map { " ch \($0)" } ?? "")
        case .midiProgram: "MIDI program \(number ?? 0)" + (channel.map { " ch \($0)" } ?? "")
        case .osc: "OSC " + (text ?? "")
        case .text: "Text \u{201C}" + (text ?? "") + "\u{201D}"
        case .rossTalkGPI: "RossTalk GPI \(number ?? 0)"
        case .rossTalkCC: "RossTalk CC \(value ?? 0):\(number ?? 0)"
        }
    }

    var record: JSONRecord {
        var result: JSONRecord = ["kind": kind.rawValue, "title": title]
        result["channel"] = channel; result["number"] = number; result["value"] = value; result["text"] = text
        return result
    }

    static let schema = CommandField.structure([
        CommandField("kind", "string", "midi_note, midi_cc, midi_program, osc (an address), text (a TCP or UDP line), rosstalk_gpi or rosstalk_cc.", choices: Kind.allCases.map(\.rawValue)),
        CommandField("channel", "integer", "MIDI channel 1 to 16. Omit for any.", required: false, min: 1, max: 16),
        CommandField("number", "integer", "Note, controller, program, GPI or custom control number.", required: false, min: 0, max: 16383),
        CommandField("value", "integer", "Controller value that triggers (omit for any above zero), or RossTalk CC bank.", required: false, min: 0, max: 16383),
        CommandField("text", "string", "OSC address or text line.", required: false)
    ])

    static func parse(_ record: JSONRecord) throws -> ControlTrigger {
        guard let kind = Kind(rawValue: record["kind"] as? String ?? "") else { throw StudioError("Choose a trigger kind.") }
        func int(_ key: String) -> Int? { (record[key] as? NSNumber)?.intValue }
        let trigger = ControlTrigger(kind: kind, channel: int("channel"), number: int("number"), value: int("value"), text: record["text"] as? String)
        switch kind {
        case .osc, .text: guard !(trigger.text ?? "").isEmpty else { throw StudioError("Give the trigger its address or text.") }
        default: guard trigger.number != nil else { throw StudioError("Give the trigger its number.") }
        }
        return trigger
    }

    /// Whether an incoming message matches. A missing channel accepts any channel; a controller without a
    /// value accepts any value above zero.
    func matches(_ incoming: ControlTrigger) -> Bool {
        guard kind == incoming.kind else { return false }
        if let channel, channel != incoming.channel { return false }
        switch kind {
        case .midiNote, .midiProgram, .rossTalkGPI: return number == incoming.number
        case .midiControl: return number == incoming.number && (value.map { $0 == incoming.value } ?? ((incoming.value ?? 0) > 0))
        case .rossTalkCC: return number == incoming.number && value == incoming.value
        case .osc, .text: return text?.trimmingCharacters(in: .whitespaces).lowercased() == incoming.text?.trimmingCharacters(in: .whitespaces).lowercased()
        }
    }
}

struct ControlMapping: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var trigger: ControlTrigger
    var actions: [ShowAction]
    var enabled = true
    var record: JSONRecord { ["id": id, "name": name, "trigger": trigger.record, "actions": actions.map(\.record), "enabled": enabled] }
}

/// Following ProPresenter, and its address for importing.
struct ProPresenterLink: Codable, Equatable {
    var followEnabled = false
    var host = "127.0.0.1"
    var port = 1025
    /// Displays that show ProPresenter's live slide. Empty uses every display following the service.
    var outputIDs: [String] = []
    /// Show ProPresenter's slide text in this app's own theme when the song is not in the library.
    var showUnmatchedText = true
    var record: JSONRecord { ["follow_enabled": followEnabled, "host": host, "port": port, "output_ids": outputIDs, "show_unmatched_text": showUnmatchedText] }
}

extension ShowCommands {
    static let controlSettingsCommands: [CommandDefinition] = [
        CommandDefinition("get_control_settings", "Read everything that lets other equipment drive Screens: MIDI, the MIDI note map, network ports, who may connect, mappings and Lightkey.", [],
                          result: CommandField.structure([CommandField("control", "object", "Control settings.")]), readOnly: true) { state, _ in
            ["control": state.session.showSetup.control.record]
        },
        CommandDefinition("set_midi_settings", "Turn MIDI control on or off, choose which MIDI sources it listens to, and the default MIDI output for send_midi.",
                          [CommandField("enabled", "boolean", "Listen to MIDI.", required: false),
                           CommandField("sources", "array", "Source names from list_midi_devices. Empty listens to all.", required: false, items: ["type": "string"]),
                           CommandField("output", "string", "Default destination name for send_midi.", required: false)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            if let v = args.optionalFlag("enabled") { state.session.showSetup.control.midiEnabled = v }
            if let v = args.strings("sources") { state.session.showSetup.control.midiSources = v }
            if let v = args.optionalString("output") { state.session.showSetup.control.midiOutput = v }
            return ["ok": true]
        },
        CommandDefinition("set_midi_note_map", "Set up the MIDI note map: one note per function on one channel, with the velocity as the number for indexed functions. Defaults follow the layout ProPresenter publishes, starting at note 100.",
                          [CommandField("enabled", "boolean", "Use the note map.", required: false),
                           CommandField("channel", "integer", "MIDI channel 1 to 16.", required: false, min: 1, max: 16),
                           CommandField("base", "integer", "Where the default notes start. 100 is the published layout.", required: false, min: 0, max: 127),
                           CommandField("notes", "object", "Function names mapped to notes (0 to 127, or -1 to turn one off): " + MIDINoteMap.Function.allCases.map(\.rawValue).joined(separator: ", ") + ".", required: false),
                           CommandField("source", "string", "Listen only to this MIDI source. Empty listens to every source.", required: false),
                           CommandField("reset_notes", "boolean", "Return every note to its default first.", required: false)],
                          result: CommandField.structure([CommandField("note_map", "object", "The note map.")]), draftEdit: true) { state, args in
            var map = state.session.showSetup.control.noteMap
            if args.flag("reset_notes") { map.notes = [:] }
            if let v = args.optionalFlag("enabled") { map.enabled = v }
            if let v = args.optionalNumber("channel") { map.channel = Int(v) }
            if let v = args.optionalNumber("base") { map.base = Int(v) }
            if let v = args.optionalString("source") { map.source = v }
            for (name, value) in args.raw["notes"] as? JSONRecord ?? [:] {
                guard MIDINoteMap.Function(rawValue: name) != nil, let note = (value as? NSNumber)?.intValue, (-1...127).contains(note) else {
                    throw StudioError("Give each function a note from 0 to 127, or -1 to turn it off.")
                }
                map.notes[name] = note
            }
            state.session.showSetup.control.noteMap = map
            return ["note_map": map.record]
        },
        CommandDefinition("set_network_control", "Turn the listening ports on or off and choose their numbers, and decide whether other computers may control Screens and from which addresses.",
                          [CommandField("tcp", "object", "{enabled, port}: text commands, one per line.", required: false),
                           CommandField("udp", "object", "{enabled, port}: text commands in datagrams.", required: false),
                           CommandField("osc", "object", "{enabled, port}: OSC messages.", required: false),
                           CommandField("http", "object", "{enabled, port}: GET /command?text=next, and POST /api/commands.", required: false),
                           CommandField("rosstalk", "object", "{enabled, port}: RossTalk from a Ross switcher or DashBoard.", required: false),
                           CommandField("presentation_api", "object", "{enabled, port}: the requests ProPresenter's published network API documents.", required: false),
                           CommandField("allow_other_computers", "boolean", "Accept control from other computers. Off, only this Mac can connect.", required: false),
                           CommandField("allowed_addresses", "array", "With other computers allowed, only these addresses. Empty allows any.", required: false, items: ["type": "string"])],
                          result: CommandField.structure([CommandField("network", "object", "Network control.")]), draftEdit: true) { state, args in
            var network = state.session.showSetup.control.network
            func port(_ key: String, _ enabled: inout Bool, _ number: inout Int) throws {
                guard let record = args.raw[key] as? JSONRecord else { return }
                if let flag = record["enabled"] as? Bool { enabled = flag }
                if let value = (record["port"] as? NSNumber)?.intValue {
                    guard (1024...65535).contains(value) else { throw StudioError("Use a port from 1024 to 65535.") }
                    number = value
                }
            }
            try port("tcp", &network.tcpEnabled, &network.tcpPort)
            try port("udp", &network.udpEnabled, &network.udpPort)
            try port("osc", &network.oscEnabled, &network.oscPort)
            try port("http", &network.httpEnabled, &network.httpPort)
            try port("rosstalk", &network.rossTalkEnabled, &network.rossTalkPort)
            try port("presentation_api", &network.apiEnabled, &network.apiPort)
            if let v = args.optionalFlag("allow_other_computers") { network.allowOtherComputers = v }
            if let v = args.strings("allowed_addresses") { network.allowedAddresses = v.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
            let used = network.ports.filter(\.enabled).map(\.port)
            guard Set(used).count == used.count else {
                throw StudioError("Give each turned-on port its own number.")
            }
            state.session.showSetup.control.network = network
            return ["network": network.record]
        },
        CommandDefinition("list_control_mappings", "List the mappings that turn a MIDI message, OSC address, text line or RossTalk signal into steps.", [],
                          result: CommandField.structure([CommandField("mappings", "array", "Mappings.", items: ["type": "object"])]), readOnly: true) { state, _ in
            ["mappings": state.session.showSetup.control.mappings.map(\.record)]
        },
        CommandDefinition("create_control_mapping", "Run steps when a MIDI message, OSC address, text line or RossTalk signal arrives. learn_control_trigger can capture the trigger from the device.",
                          [CommandField("name", "string", "Mapping name."), CommandField("trigger", schema: ControlTrigger.schema),
                           CommandField("actions", "array", "Steps to run.", items: ShowAction.schema)],
                          result: CommandField.structure([CommandField("mapping_id", "string", "Mapping.")]), draftEdit: true) { state, args in
            let mapping = ControlMapping(name: args.string("name"), trigger: try ControlTrigger.parse(args.raw["trigger"] as? JSONRecord ?? [:]), actions: try actions(args.raw["actions"]))
            state.session.showSetup.control.mappings.append(mapping)
            return ["mapping_id": mapping.id]
        },
        CommandDefinition("update_control_mapping", "Change a mapping's name, trigger, steps or whether it is on.",
                          [CommandField("mapping_id", "string", "Mapping."), CommandField("name", "string", "Name.", required: false),
                           CommandField("trigger", schema: ControlTrigger.schema, required: false),
                           CommandField("actions", "array", "Steps.", required: false, items: ShowAction.schema), CommandField("enabled", "boolean", "On.", required: false)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.showSetup.control.mappings.index(of: args.string("mapping_id"), "Mapping")
            var mapping = state.session.showSetup.control.mappings[index]
            if let v = args.optionalString("name") { mapping.name = v }
            if let v = args.raw["trigger"] as? JSONRecord { mapping.trigger = try ControlTrigger.parse(v) }
            if args.has("actions") { mapping.actions = try actions(args.raw["actions"]) }
            if let v = args.optionalFlag("enabled") { mapping.enabled = v }
            state.session.showSetup.control.mappings[index] = mapping
            return ["ok": true]
        },
        CommandDefinition("delete_control_mapping", "Delete a mapping.", [CommandField("mapping_id", "string", "Mapping.")], result: PresentationCommands.ack, draftEdit: true) { state, args in
            state.session.showSetup.control.mappings.remove(at: try state.session.showSetup.control.mappings.index(of: args.string("mapping_id"), "Mapping"))
            return ["ok": true]
        },
        CommandDefinition("set_lightkey", "Set where Lightkey listens for lighting cues sent by send_lightkey_cue. Lightkey takes OSC on UDP port 21600 on this Mac by default.",
                          [CommandField("host", "string", "Address of the Mac running Lightkey.", required: false), CommandField("port", "integer", "Its OSC port.", required: false, min: 1, max: 65535)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            if let v = args.optionalString("host") { state.session.showSetup.control.lightkeyHost = v }
            if let v = args.optionalNumber("port") { state.session.showSetup.control.lightkeyPort = Int(v) }
            return ["ok": true]
        },
        CommandDefinition("get_propresenter_link", "Read the settings for following ProPresenter's live slide and reaching its network API.", [],
                          result: CommandField.structure([CommandField("link", "object", "ProPresenter link.")]), readOnly: true) { state, _ in
            ["link": state.session.showSetup.proPresenter.record]
        },
        CommandDefinition("set_propresenter_link", "Set ProPresenter's address and port (Network in its settings), and whether Screens follows its live slide on chosen displays, such as a stream or stage output beside ProPresenter. It only reads from ProPresenter.",
                          [CommandField("follow_enabled", "boolean", "Show the slide ProPresenter has live.", required: false),
                           CommandField("host", "string", "Address of the computer running ProPresenter.", required: false),
                           CommandField("port", "integer", "ProPresenter's network port.", required: false, min: 1, max: 65535),
                           CommandField("output_ids", "array", "Displays that show ProPresenter's slide. Empty uses the displays following the service.", required: false, items: ["type": "string"]),
                           CommandField("show_unmatched_text", "boolean", "Show ProPresenter's slide text when the song is not in this library.", required: false)],
                          result: CommandField.structure([CommandField("link", "object", "ProPresenter link.")]), draftEdit: true) { state, args in
            var link = state.session.showSetup.proPresenter
            if let v = args.optionalFlag("follow_enabled") { link.followEnabled = v }
            if let v = args.optionalString("host") { link.host = v.trimmingCharacters(in: .whitespaces) }
            if let v = args.optionalNumber("port") { link.port = Int(v) }
            if let v = args.strings("output_ids") { for id in v { _ = try state.session.outputIndex(id) }; link.outputIDs = v }
            if let v = args.optionalFlag("show_unmatched_text") { link.showUnmatchedText = v }
            state.session.showSetup.proPresenter = link
            return ["link": link.record]
        }
    ]
}
