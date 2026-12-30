import Foundation

/// One step of a macro, a slide action, a timer cue or a control mapping: any Screens command with its inputs,
/// or a wait. Because every operator action is a command, a macro can do anything the app can do.
struct ShowAction: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var command: String
    var arguments: [String: JSONValue] = [:]
    /// The operator's own words for the step, shown instead of the generated description.
    var note: String?

    static let wait = "wait"

    var record: JSONRecord {
        var result: JSONRecord = ["id": id, "command": command, "arguments": arguments.mapValues(\.raw)]
        result["note"] = note
        result["description"] = ActionCatalog.describe(self)
        return result
    }

    var argumentRecord: JSONRecord { arguments.mapValues(\.raw) }
    var waitSeconds: Double? {
        guard command == Self.wait, case .number(let seconds)? = arguments["seconds"] else { return nil }
        return seconds
    }

    static let schema = CommandField.structure([
        CommandField("id", "string", "Step ID. Omit for a new step.", required: false),
        CommandField("command", "string", "Any command name from the tool list, or wait to pause. list_action_types lists the common ones with their inputs."),
        CommandField("arguments", "object", "The command's inputs. For wait: {\"seconds\": 2}.", required: false),
        CommandField("note", "string", "Optional words shown for the step instead of its generated description.", required: false),
        CommandField("description", "string", "Read only: what the step does, in words. Ignored when supplied.", required: false)
    ])

    static func parse(_ record: JSONRecord) throws -> ShowAction {
        let command = (record["command"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        var action = ShowAction(id: record["id"] as? String ?? UUID().uuidString, command: command,
                                arguments: (record["arguments"] as? JSONRecord ?? [:]).mapValues(JSONValue.init))
        if let note = record["note"] as? String, !note.trimmingCharacters(in: .whitespaces).isEmpty { action.note = note }
        try action.validate()
        return action
    }

    func validate() throws {
        guard !command.isEmpty, command.count <= 80 else { throw StudioError("Each step needs a command.") }
        if command == Self.wait {
            guard let seconds = waitSeconds, (0...3600).contains(seconds) else { throw StudioError("A wait needs seconds from 0 to 3600.") }
        }
        guard !ActionCatalog.forbidden.contains(command) else { throw StudioError("\(command) cannot be used as a step.") }
    }
}

/// A button that runs several steps in order. A macro marked as a moment of the service (Worship, Sermon)
/// stays lit in Show mode until another moment runs.
struct ShowMacro: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var color = "#0A84FF"
    var symbol: String?
    var actions: [ShowAction] = []
    var isMoment = false
    /// The number key, 1 to 9, that runs it in Show mode.
    var key: Int?

    func validate() throws {
        try StudioValidation.name(name, "Macro name")
        guard color.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil else { throw StudioError("Use a six-digit hex color for the macro.") }
        if let key { guard (1...9).contains(key) else { throw StudioError("A macro key must be 1 to 9.") } }
        guard actions.count <= 100 else { throw StudioError("A macro can have up to 100 steps.") }
        try actions.forEach { try $0.validate() }
    }

    var record: JSONRecord {
        var result: JSONRecord = ["id": id, "name": name, "color": color, "is_moment": isMoment, "actions": actions.map(\.record)]
        result["symbol"] = symbol
        result["key"] = key
        return result
    }
}

/// The common steps, with words for the step editor and the run sheet. Any other command can still be a step.
enum ActionCatalog {
    struct Entry {
        let command: String
        let title: String
        let symbol: String
        let category: String
        /// The input whose value names the step, such as the timer or Look it acts on.
        let subject: String?
    }

    /// Commands that would start a loop or need a person, so they cannot be steps.
    static let forbidden: Set<String> = ["run_commands", "revert_change"]

    /// What Add action offers. Director's steps work without being offered while it isn't on screen.
    static var offered: [Entry] { entries.filter { DirectorSetup.isOnScreen || !["set_director", "hold_director"].contains($0.command) } }

    static let entries: [Entry] = [
        Entry(command: "step_service_playback", title: "Next or previous slide", symbol: "forward.end", category: "Slides", subject: "action"),
        Entry(command: "take_service_slide", title: "Go to a slide", symbol: "rectangle.on.rectangle", category: "Slides", subject: "slide_id"),
        Entry(command: "go_to_section", title: "Go to a song section", symbol: "music.note.list", category: "Slides", subject: "section"),
        Entry(command: "play_timeline", title: "Play a timeline", symbol: "play.rectangle", category: "Slides", subject: "item_id"),
        Entry(command: "stop_timeline", title: "Stop the timeline", symbol: "stop.circle", category: "Slides", subject: nil),
        Entry(command: "rewind_timeline", title: "Timeline to the beginning", symbol: "backward.end", category: "Slides", subject: "item_id"),
        Entry(command: "set_timecode_settings", title: "Listen for timecode", symbol: "clock.arrow.2.circlepath", category: "Slides", subject: "enabled"),
        Entry(command: "clear_output", title: "Clear a display", symbol: "xmark.rectangle", category: "Layers", subject: "output_id"),
        Entry(command: "clear_output_channel", title: "Clear one layer", symbol: "square.slash", category: "Layers", subject: "channel"),
        Entry(command: "clear_service_layers", title: "Clear layers on every following display", symbol: "square.stack.3d.down.forward", category: "Layers", subject: "channels"),
        Entry(command: "clear_to_logo", title: "Clear to logo", symbol: "seal", category: "Layers", subject: nil),
        Entry(command: "apply_look_preset", title: "Change Look", symbol: "rectangle.3.group", category: "Looks", subject: "preset_id"),
        Entry(command: "set_audience_screens", title: "Audience screens on or off", symbol: "person.2", category: "Looks", subject: "on"),
        Entry(command: "set_output_stage_layout", title: "Change stage layout", symbol: "person.wave.2", category: "Stage", subject: "layout_id"),
        Entry(command: "show_stage_message", title: "Stage message", symbol: "text.bubble", category: "Stage", subject: "text"),
        Entry(command: "start_timer", title: "Start timer", symbol: "play.circle", category: "Timers", subject: "timer_id"),
        Entry(command: "stop_timer", title: "Stop timer", symbol: "pause.circle", category: "Timers", subject: "timer_id"),
        Entry(command: "reset_timer", title: "Reset timer", symbol: "arrow.counterclockwise.circle", category: "Timers", subject: "timer_id"),
        Entry(command: "run_macro", title: "Run another macro", symbol: "bolt", category: "Macros", subject: "macro_id"),
        Entry(command: "show_message", title: "Show message", symbol: "text.bubble", category: "Messages", subject: "message_id"),
        Entry(command: "hide_message", title: "Hide message", symbol: "text.bubble.fill", category: "Messages", subject: nil),
        Entry(command: "show_overlay", title: "Show overlay", symbol: "square.2.layers.3d", category: "Overlays", subject: "overlay_id"),
        Entry(command: "hide_overlay", title: "Hide overlay", symbol: "square.2.layers.3d.bottom.filled", category: "Overlays", subject: "overlay_id"),
        Entry(command: "toggle_overlay", title: "Toggle overlay", symbol: "square.2.layers.3d.top.filled", category: "Overlays", subject: "overlay_id"),
        Entry(command: "play_service_media", title: "Play media", symbol: "photo", category: "Media", subject: "media_id"),
        Entry(command: "show_video_input", title: "Show video input", symbol: "video", category: "Video", subject: "video_input_id"),
        Entry(command: "play_music_playlist", title: "Play music", symbol: "music.note", category: "Audio", subject: "playlist_id"),
        Entry(command: "fade_out_music", title: "Fade out music", symbol: "speaker.wave.1", category: "Audio", subject: nil),
        Entry(command: "next_music_track", title: "Next music track", symbol: "forward", category: "Audio", subject: nil),
        Entry(command: "update_audio_input", title: "Audio input mode", symbol: "slider.vertical.3", category: "Audio", subject: "audio_input_id"),
        Entry(command: "set_show_mode", title: "Show mode on or off", symbol: "lock.display", category: "Operator", subject: "active"),
        Entry(command: "set_director", title: "Director on or off", symbol: "waveform.and.mic", category: "Operator", subject: "enabled"),
        Entry(command: "hold_director", title: "Hold Director", symbol: "pause.circle", category: "Operator", subject: "on"),
        Entry(command: "find_scripture", title: "Find Scripture", symbol: "text.magnifyingglass", category: "Operator", subject: "action"),
        Entry(command: "send_midi", title: "Send MIDI", symbol: "pianokeys", category: "Other equipment", subject: "kind"),
        Entry(command: "send_osc", title: "Send OSC", symbol: "antenna.radiowaves.left.and.right", category: "Other equipment", subject: "address"),
        Entry(command: "send_lightkey_cue", title: "Lightkey cue", symbol: "lightbulb", category: "Other equipment", subject: "cue"),
        Entry(command: "send_http", title: "Web request", symbol: "network", category: "Other equipment", subject: "url"),
        Entry(command: "send_tcp", title: "Send TCP text", symbol: "cable.connector", category: "Other equipment", subject: "text"),
        Entry(command: "send_udp", title: "Send UDP text", symbol: "cable.connector.horizontal", category: "Other equipment", subject: "text"),
        Entry(command: "send_rosstalk", title: "Send RossTalk", symbol: "slider.horizontal.below.rectangle", category: "Other equipment", subject: "command"),
        Entry(command: ShowAction.wait, title: "Wait", symbol: "hourglass", category: "Timing", subject: "seconds")
    ]

    static let byCommand = Dictionary(entries.map { ($0.command, $0) }, uniquingKeysWith: { first, _ in first })

    static func symbol(_ action: ShowAction) -> String { byCommand[action.command]?.symbol ?? "terminal" }
    static func category(_ action: ShowAction) -> String { byCommand[action.command]?.category ?? "Command" }

    /// A short sentence for a step, so a macro reads like a run sheet: "Start timer: Walk in".
    @MainActor static func sentence(_ action: ShowAction, setup: ShowSetup? = nil, store: StudioStore? = nil) -> String {
        if let note = action.note { return note }
        if let seconds = action.waitSeconds { return "Wait " + (seconds == 1 ? "1 second" : seconds.formatted() + " seconds") }
        let entry = byCommand[action.command]
        let title = entry?.title ?? action.command.replacingOccurrences(of: "_", with: " ").capitalized
        guard let key = entry?.subject, let value = action.arguments[key] else { return title }
        let setup = setup ?? store?.showSetup ?? ScreensSessionAccess.store?.showSetup
        let session = store?.session ?? ScreensSessionAccess.store?.session
        let words: String
        switch (key, value) {
        case ("timer_id", .string(let id)): words = setup?.timers.first { $0.id == id }?.name ?? id
        case ("macro_id", .string(let id)): words = setup?.macros.first { $0.id == id }?.name ?? id
        case ("message_id", .string(let id)): words = setup?.messages.first { $0.id == id }?.name ?? id
        case ("overlay_id", .string(let id)): words = setup?.overlays.first { $0.id == id }?.name ?? id
        case ("playlist_id", .string(let id)): words = setup?.musicPlaylists.first { $0.id == id }?.name ?? id
        case ("video_input_id", .string(let id)): words = setup?.inputs.videoInputs.first { $0.id == id }?.name ?? id
        case ("audio_input_id", .string(let id)):
            let name = setup?.inputs.audioInputs.first { $0.id == id }?.name ?? id
            if case .string(let mode)? = action.arguments["mode"], let chosen = AudioInput.Mode(rawValue: mode) { words = name + " " + chosen.title } else { words = name }
        case ("preset_id", .string(let id)): words = session?.savedLooks?.first { $0.id == id }?.name ?? id
        case ("output_id", .string(let id)): words = session?.outputs.first { $0.id == id }?.name ?? id
        case ("slide_id", .string(let id)):
            let slide = session?.service.items.flatMap(\.slides).first { $0.id == id }
            words = slide?.label ?? id
        case ("item_id", .string(let id)): words = session?.service.items.first { $0.id == id }?.title ?? id
        case ("layout_id", .string(let id)): words = session?.availablePresentationThemes.first { $0.id == id }?.name ?? (id.isEmpty ? "none" : id)
        case ("action", .string(let step)): words = step.replacingOccurrences(of: "_", with: " ")
        case (_, .string(let text)): words = text
        case (_, .number(let number)): words = number.formatted()
        case (_, .bool(let flag)): words = flag ? "on" : "off"
        case (_, .array(let list)): words = list.compactMap { if case .string(let s) = $0 { s } else { nil } }.joined(separator: ", ")
        default: return title
        }
        return title + ": " + words
    }

    /// In the cloud, where a workspace is set up while no computer is on, some steps can be added that only run on a
    /// computer, so it doesn't say which are available.
    @MainActor static func register(in store: StudioStore, onComputer: Bool = true) {
        store.registerNativeTool(name: "list_action_types", description: "List the common steps a macro, slide action, timer cue or control mapping can run, with each command's inputs. Any other command can also be a step.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("types", "array", "Step types by category.", items: ["type": "object"])]),
                                 readOnly: true) { [weak store] _ in
            let tools = Dictionary((store?.tools ?? []).compactMap { tool in (tool["name"] as? String).map { ($0, tool) } }, uniquingKeysWith: { a, _ in a })
            return ["types": ActionCatalog.entries.map { entry in
                var record: JSONRecord = ["command": entry.command, "title": entry.title, "category": entry.category, "symbol": entry.symbol]
                if entry.command == ShowAction.wait {
                    record["inputs"] = CommandField.structure([CommandField("seconds", "number", "Seconds to pause.", min: 0, max: 3600)])
                } else {
                    record["inputs"] = tools[entry.command]?["inputSchema"]
                    if onComputer { record["available"] = tools[entry.command] != nil }
                }
                return record
            }]
        }
    }

    nonisolated static func describe(_ action: ShowAction) -> String {
        if let note = action.note { return note }
        if let seconds = action.waitSeconds { return "Wait \(seconds.formatted()) s" }
        return byCommand[action.command]?.title ?? action.command.replacingOccurrences(of: "_", with: " ")
    }
}

/// Lets code that is not a view reach the operator's store without passing it through every call.
@MainActor
enum ScreensSessionAccess {
    static weak var store: StudioStore?
}

extension StudioSession {
    func macroIndex(_ id: String) throws -> Int { try showSetup.macros.index(of: id, "Macro") }
}

extension ShowCommands {
    static let macroID = CommandField("macro_id", "string", "Macro ID from list_macros.")
    static let macroSchema = CommandField.structure([
        CommandField("id", "string", "Macro ID."), CommandField("name", "string", "Button name."),
        CommandField("color", "string", "Button color."), CommandField("symbol", "string", "SF Symbol on the button.", required: false),
        CommandField("is_moment", "boolean", "A moment of the service that stays lit in Show mode until another moment runs."),
        CommandField("key", "integer", "Number key that runs it in Show mode.", required: false),
        CommandField("actions", "array", "Steps in order.", items: ShowAction.schema)
    ])
    static let macroFields: [CommandField] = [
        CommandField("name", "string", "Button name.", required: false),
        CommandField("color", "string", "Six-digit button color, such as #0A84FF.", required: false),
        CommandField("symbol", "string", "SF Symbol name for the button. An empty string removes it.", required: false),
        CommandField("is_moment", "boolean", "Mark it as a moment of the service (Worship, Sermon), lit in Show mode until another moment runs.", required: false),
        CommandField("key", "integer", "Number key 1 to 9 that runs it in Show mode. 0 removes the key.", required: false, min: 0, max: 9),
        CommandField("actions", "array", "Every step, in order. Replaces the current steps.", required: false, items: ShowAction.schema)
    ]

    static func applyMacro(_ args: CommandValues, to macro: inout ShowMacro) throws {
        if let name = args.optionalString("name") { macro.name = name.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let color = args.optionalString("color") { macro.color = color.uppercased() }
        if let symbol = args.optionalString("symbol") { macro.symbol = symbol.isEmpty ? nil : symbol }
        if let moment = args.optionalFlag("is_moment") { macro.isMoment = moment }
        if let key = args.optionalNumber("key") { macro.key = key == 0 ? nil : Int(key) }
        if args.has("actions") { macro.actions = try actions(args.raw["actions"]) }
    }

    static let macroCommands: [CommandDefinition] = [
        CommandDefinition("list_macros", "List every macro with its steps in words, and the macro groups.", [],
                          result: CommandField.structure([
                            CommandField("macros", "array", "Macros.", items: macroSchema),
                            CommandField("groups", "array", "Named groups of macros.", items: ShowGroup.schema),
                            CommandField("moment_macro_id", "string", "The moment of the service running now.", required: false)
                          ]), readOnly: true) { state, _ in
            var result: JSONRecord = ["macros": state.session.showSetup.macros.map(\.record), "groups": state.session.showSetup.macroGroups.map(\.record)]
            result["moment_macro_id"] = state.session.live.momentMacroID
            return result
        },
        CommandDefinition("create_macro", "Create a macro: one button that runs several steps in order. Any command can be a step, and wait pauses between steps.",
                          [CommandField("name", "string", "Button name.")] + macroFields.dropFirst(),
                          result: CommandField.structure([macroID]), draftEdit: true) { state, args in
            var macro = ShowMacro(name: args.string("name"))
            try applyMacro(args, to: &macro)
            state.session.showSetup.macros.append(macro)
            return ["macro_id": macro.id]
        },
        CommandDefinition("update_macro", "Change a macro's name, color, symbol, key, moment setting or steps.",
                          [macroID] + macroFields, result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.macroIndex(args.string("macro_id"))
            try applyMacro(args, to: &state.session.showSetup.macros[index])
            return ["ok": true]
        },
        CommandDefinition("delete_macro", "Delete a macro and take it out of its groups.", [macroID],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.macroIndex(args.string("macro_id"))
            let id = state.session.showSetup.macros.remove(at: index).id
            for group in state.session.showSetup.macroGroups.indices { state.session.showSetup.macroGroups[group].itemIDs.removeAll { $0 == id } }
            return ["ok": true]
        },
        CommandDefinition("move_macro", "Move a macro to a new place in the list.", [macroID, CommandField("index", "integer", "New zero-based position.", min: 0)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.macroIndex(args.string("macro_id"))
            let macro = state.session.showSetup.macros.remove(at: index)
            state.session.showSetup.macros.insert(macro, at: min(args.integer("index", default: 0), state.session.showSetup.macros.count))
            return ["ok": true]
        },
        CommandDefinition("duplicate_macro", "Copy a macro with all its steps.", [macroID],
                          result: CommandField.structure([macroID]), draftEdit: true) { state, args in
            let index = try state.session.macroIndex(args.string("macro_id"))
            var copy = state.session.showSetup.macros[index]
            copy.id = UUID().uuidString
            copy.name += " copy"
            copy.key = nil
            copy.actions = copy.actions.map { var step = $0; step.id = UUID().uuidString; return step }
            state.session.showSetup.macros.insert(copy, at: index + 1)
            return ["macro_id": copy.id]
        },
        CommandDefinition("set_macro_groups", "Replace the named groups of macros. A macro can be in several groups.",
                          [CommandField("groups", "array", "Every group, in order.", items: ShowGroup.schema)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let groups = try groups(args.raw["groups"], "macro")
            let ids = Set(state.session.showSetup.macros.map(\.id))
            state.session.showSetup.macroGroups = groups.map { var group = $0; group.itemIDs = group.itemIDs.filter(ids.contains); return group }
            return ["ok": true]
        },
        CommandDefinition("set_slide_actions", "Set the steps a slide runs each time it goes live, such as changing the Look, starting a timer or sending a lighting cue.",
                          [PresentationCommands.slideID, CommandField("actions", "array", "Every step, in order. An empty list removes them.", items: ShowAction.schema)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let location = try state.session.slideLocation(args.string("slide_id"))
            let steps = try actions(args.raw["actions"])
            state.session.service.items[location.item].slides[location.slide].actions = steps.isEmpty ? nil : steps
            return ["ok": true]
        },
        CommandDefinition("get_slide_actions", "Read the steps a slide runs when it goes live, in words.", [PresentationCommands.slideID],
                          result: CommandField.structure([CommandField("actions", "array", "Steps in order.", items: ShowAction.schema)]), readOnly: true) { state, args in
            let location = try state.session.slideLocation(args.string("slide_id"))
            return ["actions": (state.session.service.items[location.item].slides[location.slide].actions ?? []).map(\.record)]
        }
    ]
}
