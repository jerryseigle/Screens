import SwiftUI

/// Choices the operator makes on the show pages that are not saved with the church's setup: the slide the song
/// tools are showing, the Nashville preview, a step being built, the selected message, words typed into a page
/// before pressing its button, and the last result each page reported. Every one has a command, so a chatbot
/// sees and changes the same screen the operator does.
@MainActor
final class ScreenChoices: ObservableObject {
    static let shared = ScreenChoices()

    struct SongTools: Equatable {
        var slideID: String?
        var nashville = false
        var findWords = ""
        var arrangementName = "Sunday"
    }

    /// The New playlist form in the Music tab: a name and the playing options, chosen before the playlist exists.
    struct NewPlaylist: Equatable {
        var open = false
        var name = ""
        var shuffle = false
        var loop = true
        var crossfade = 4.0

        var record: JSONRecord { ["open": open, "name": name, "shuffle": shuffle, "loop": loop, "crossfade": crossfade] }
    }

    /// A step being built for a macro, a slide's actions, a timer cue or a control mapping.
    struct StepDraft: Equatable {
        var list: String
        var command: String
        var values: [String: JSONValue]
        var customText = "{}"

        var record: JSONRecord { ["list": list, "command": command, "values": values.mapValues(\.raw), "custom_text": customText] }
    }

    @Published private(set) var songTools = SongTools()
    @Published private(set) var composer: StepDraft?
    @Published private(set) var selectedMessageID: String?
    @Published private(set) var selectedPlaylistID: String?
    @Published private(set) var newPlaylist = NewPlaylist()
    @Published private(set) var serviceTimesOpen = false
    @Published private(set) var canvasDisplayIDs: [String] = []
    @Published private(set) var exitPromptOpen = false
    @Published private(set) var learningMapping: String?
    @Published private(set) var fields: [String: [String: String]] = ["library": ["palette": "midnight"], "control": ["test_command": "next"], "messages": ["quick_position": "bottom"]]
    /// Lists a page shows after a button, such as PraiseCharts results or media problems.
    @Published private(set) var lists: [String: [JSONRecord]] = [:]
    /// The last result each page reported under its heading.
    @Published private(set) var notices: [String: String] = [:]

    /// Words a page holds until its button uses them.
    static let pageFields: [String: [String: String]] = [
        "library": ["graphic_prompt": "Describe a picture to make, used by Make picture (generate_image).",
                    "praise_query": "PraiseCharts search words (search_praisecharts).",
                    "design_title": "Words for a title card (design_graphic).",
                    "palette": "Colors for title cards and moving backgrounds: " + GraphicDesign.Palette.allCases.map(\.rawValue).joined(separator: ", ") + "."],
        "control": ["test_command": "A text command to try, such as next or macro Worship (run_text_command)."],
        "messages": ["quick_text": "Words typed into the Quick message box (show_quick_message shows them).",
                     "quick_position": "Where the quick message will sit: bottom, top, center or banner."],
        "broadcast": ["destination_name": "Name for a new extra stream destination.", "destination_server": "Its RTMP or RTMPS server address."]
    ]

    func field(_ page: String, _ name: String) -> String { fields[page]?[name] ?? "" }
    func notice(_ page: String) -> String { notices[page] ?? "" }
    func list(_ key: String) -> [JSONRecord] { lists[key] ?? [] }

    /// Pages report a result under their heading, such as how many songs were imported.
    func report(_ page: String, _ text: String) { notices[page] = text }
    func show(_ key: String, _ items: [JSONRecord]) { lists[key] = items }

    // MARK: Step lists

    /// The steps behind a list key: macro:ID, slide:ID, timer_cue:TIMER/CUE or mapping:ID.
    static func steps(_ list: String, in store: StudioStore) -> [ShowAction]? {
        let parts = list.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let id = parts[1]
        switch parts[0] {
        case "macro": return store.showSetup.macros.first { $0.id == id }?.actions
        case "slide": return store.service.items.lazy.flatMap(\.slides).first { $0.id == id }.map { $0.actions ?? [] }
        case "mapping": return store.showSetup.control.mappings.first { $0.id == id }?.actions
        case "timer_cue":
            let ids = id.split(separator: "/").map(String.init)
            guard ids.count == 2 else { return nil }
            return store.showSetup.timers.first { $0.id == ids[0] }?.cues.first { $0.id == ids[1] }?.actions
        default: return nil
        }
    }

    /// Saves a list's steps with the command that owns it.
    static func save(_ steps: [ShowAction], to list: String, in store: StudioStore) throws {
        let parts = list.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw StudioError("Name a step list such as macro:ID.") }
        let id = parts[1]
        switch parts[0] {
        case "macro": try store.perform("update_macro", ["macro_id": id, "actions": stepRecords(steps)])
        case "slide": try store.perform("set_slide_actions", ["slide_id": id, "actions": stepRecords(steps)])
        case "mapping": try store.perform("update_control_mapping", ["mapping_id": id, "actions": stepRecords(steps)])
        case "timer_cue":
            let ids = id.split(separator: "/").map(String.init)
            guard ids.count == 2, let timer = store.showSetup.timers.first(where: { $0.id == ids[0] }) else { throw StudioError("Choose a timer cue.") }
            let cues = timer.cues.map { cue -> JSONRecord in
                ["id": cue.id, "at": cue.at, "actions": stepRecords(cue.id == ids[1] ? steps : cue.actions)]
            }
            try store.perform("update_timer", ["timer_id": timer.id, "cues": cues])
        default: throw StudioError("Name a step list such as macro:ID.")
        }
    }

    static func defaults(for command: String) -> [String: JSONValue] {
        switch command {
        case "step_service_playback": ["action": .string("next_slide")]
        case ShowAction.wait: ["seconds": .number(2)]
        case "clear_service_layers": ["channels": .array([.string("slide")])]
        case "send_midi": ["kind": .string("note_on"), "channel": .number(1), "number": .number(60), "value": .number(127)]
        case "send_osc", "send_tcp", "send_udp": ["host": .string("127.0.0.1"), "port": .number(8000)]
        case "set_show_mode": ["active": .bool(true)]
        default: [:]
        }
    }

    /// The step the composer would add.
    static func step(from draft: StepDraft) throws -> ShowAction {
        guard draft.command.isEmpty else { return ShowAction(command: draft.command, arguments: draft.values) }
        let parts = draft.customText.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1).map(String.init)
        guard let name = parts.first, !name.isEmpty, name != "{}" else { throw StudioError("Type a command name, then its inputs as JSON.") }
        var arguments: JSONRecord = [:]
        if parts.count > 1 {
            guard let parsed = (try? JSONSerialization.jsonObject(with: Data(parts[1].utf8))) as? JSONRecord else { throw StudioError("Write the inputs as a JSON object, such as {\"macro_id\": \"…\"}.") }
            arguments = parsed
        }
        return ShowAction(command: name, arguments: arguments.mapValues(JSONValue.init))
    }

    // MARK: Commands

    func register(in store: StudioStore) {
        let composerFields = CommandField.structure([
            CommandField("list", "string", "The step list: macro:ID, slide:ID, timer_cue:TIMER_ID/CUE_ID or mapping:ID."),
            CommandField("command", "string", "What the step does, from list_action_catalog. Empty means any command typed in custom_text."),
            CommandField("values", "object", "The step's inputs."),
            CommandField("custom_text", "string", "For any command: its name, a space, then its inputs as JSON.")
        ])
        let state = CommandField.structure([
            CommandField("song_tools", "object", "Song and slide tools: slide_id, nashville, find_words and arrangement_name."),
            CommandField("step_composer", "object", "The step being built, if the composer is open.", required: false),
            CommandField("selected_message_id", "string", "The message chosen in the Messages tab.", required: false),
            CommandField("selected_playlist_id", "string", "The playlist whose tracks the Music tab shows.", required: false),
            CommandField("new_playlist", "object", "The New playlist form in the Music tab: open, name, shuffle, loop and crossfade."),
            CommandField("service_times_open", "boolean", "The service times editor is open in the Timers tab."),
            CommandField("canvas_display_ids", "array", "Displays chosen, left to right, for a new canvas.", items: ["type": "string"]),
            CommandField("exit_code_prompt_open", "boolean", "Show mode is asking for its exit code."),
            CommandField("learning_mapping", "string", "The mapping waiting for a controller button: a mapping ID, or new.", required: false),
            CommandField("fields", "object", "Words typed into each page before pressing its button, by page."),
            CommandField("lists", "object", "Results a page is showing, such as library.praisecharts and library.media_problems."),
            CommandField("notices", "object", "The last result each page reported, by page.")
        ])
        func snapshot() -> JSONRecord {
            var result: JSONRecord = [
                "song_tools": songRecord(store),
                "service_times_open": serviceTimesOpen, "canvas_display_ids": canvasDisplayIDs, "exit_code_prompt_open": exitPromptOpen,
                "fields": fields, "lists": lists, "notices": notices
            ]
            result["step_composer"] = composer?.record
            result["selected_message_id"] = selectedMessageID ?? store.showSetup.messages.first?.id
            result["selected_playlist_id"] = shownPlaylistID(in: store)
            result["new_playlist"] = newPlaylist.record
            result["learning_mapping"] = learningMapping
            return result
        }
        store.registerNativeTool(name: "get_screen_choices", description: "Read the choices on the show pages that are not saved: the song tools' slide and Nashville preview, a step being built, the selected message, the service times editor, the displays chosen for a canvas, words typed into pages before their buttons, and each page's last result.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { _ in snapshot() }

        store.registerNativeTool(name: "set_song_tools", description: "Change the song and slide tools page: which slide its Slide section shows, whether the chord preview uses Nashville numbers, the words Format words looks for, and the name for a new arrangement.",
                                 inputs: CommandField.structure([CommandField("slide_id", "string", "Slide of the selected presentation. Empty follows the selected slide.", required: false),
                                                                 CommandField("nashville", "boolean", "Show the chord preview as Nashville numbers.", required: false),
                                                                 CommandField("find_words", "string", "Words for the format buttons to find.", required: false),
                                                                 CommandField("arrangement_name", "string", "Name for New arrangement.", required: false)]),
                                 outputSchema: state) { [self, weak store] args in
            guard let store else { return [:] }
            if let id = args["slide_id"] as? String {
                guard id.isEmpty || store.selectedItem?.slides.contains(where: { $0.id == id }) == true else { throw StudioError("Choose a slide of the selected presentation.") }
                songTools.slideID = id.isEmpty ? nil : id
            }
            if let on = args["nashville"] as? Bool { songTools.nashville = on }
            if let words = args["find_words"] as? String { songTools.findWords = words }
            if let name = args["arrangement_name"] as? String { songTools.arrangementName = name }
            return snapshot()
        }

        store.registerNativeTool(name: "open_step_composer", description: "Start building a new step for a macro, a slide's actions, a timer cue or a control mapping, as Add step does. Only one composer is open at a time.",
                                 inputs: CommandField.structure([CommandField("list", "string", "macro:ID, slide:ID, timer_cue:TIMER_ID/CUE_ID or mapping:ID."),
                                                                 CommandField("command", "string", "What the step does. Defaults to moving to the next slide.", required: false),
                                                                 CommandField("values", "object", "Its inputs.", required: false)]),
                                 outputSchema: state) { [self, weak store] args in
            guard let store else { return [:] }
            let list = args["list"] as? String ?? ""
            guard Self.steps(list, in: store) != nil else { throw StudioError("Name a step list that exists, such as macro:ID or slide:ID.") }
            // Show the list's editor first, so the operator sees the step being built.
            let parts = list.split(separator: ":", maxSplits: 1).map(String.init)
            switch parts[0] {
            case "macro": try store.perform("open_show_editor", ["kind": "macro", "id": parts[1]])
            case "timer_cue": try store.perform("open_show_editor", ["kind": "timer", "id": String(parts[1].split(separator: "/")[0])])
            case "mapping": try store.perform("open_show_editor", ["kind": "mapping", "id": parts[1]])
            default: try store.perform("open_show_editor", ["kind": "slide_actions", "id": parts[1]])
            }
            let command = args["command"] as? String ?? "step_service_playback"
            var values = Self.defaults(for: command)
            for (key, value) in args["values"] as? JSONRecord ?? [:] { values[key] = JSONValue(value) }
            composer = StepDraft(list: list, command: command, values: values)
            notices["steps"] = nil
            return snapshot()
        }
        store.registerNativeTool(name: "set_step_composer", description: "Change the step being built: what it does, its inputs (merged with those already chosen), or the text for any command.",
                                 inputs: CommandField.structure([CommandField("command", "string", "What the step does. Choosing a new one resets its inputs. Empty means any command.", required: false),
                                                                 CommandField("values", "object", "Inputs to set. null removes one.", required: false),
                                                                 CommandField("custom_text", "string", "For any command: its name, a space, then its inputs as JSON.", required: false)]),
                                 outputSchema: state) { [self] args in
            guard var draft = composer else { throw StudioError("Open the step composer first with open_step_composer.") }
            if let command = args["command"] as? String, command != draft.command {
                draft.command = command
                draft.values = Self.defaults(for: command)
            }
            for (key, value) in args["values"] as? JSONRecord ?? [:] {
                if value is NSNull { draft.values.removeValue(forKey: key) } else { draft.values[key] = JSONValue(value) }
            }
            if let text = args["custom_text"] as? String { draft.customText = text }
            composer = draft
            return snapshot()
        }
        store.registerNativeTool(name: "finish_step_composer", description: "Add the step being built to the end of its list, as the composer's Add button does, or cancel it.",
                                 inputs: CommandField.structure([CommandField("add", "boolean", "Add the step. false cancels.")]),
                                 outputSchema: state) { [self, weak store] args in
            guard let store, let draft = composer else { throw StudioError("No step is being built.") }
            if args["add"] as? Bool ?? true {
                let step = try Self.step(from: draft)
                guard let steps = Self.steps(draft.list, in: store) else { throw StudioError("That step list no longer exists.") }
                try Self.save(steps + [step], to: draft.list, in: store)
            }
            composer = nil
            notices["steps"] = nil
            return snapshot()
        }

        store.registerNativeTool(name: "select_message", description: "Choose a message in the Messages tab, so its blanks show for filling in.",
                                 inputs: CommandField.structure([ShowCommands.messageID]), outputSchema: state) { [self, weak store] args in
            let id = args["message_id"] as? String ?? ""
            guard store?.showSetup.messages.contains(where: { $0.id == id }) == true else { throw StudioError("Choose a message from list_messages.") }
            selectedMessageID = id
            return snapshot()
        }
        store.registerNativeTool(name: "select_music_playlist", description: "Choose the playlist whose tracks the Music tab shows, without playing it.",
                                 inputs: CommandField.structure([CommandField("playlist_id", "string", "Playlist from list_music.")]), outputSchema: state) { [self, weak store] args in
            let id = args["playlist_id"] as? String ?? ""
            guard store?.showSetup.musicPlaylists.contains(where: { $0.id == id }) == true else { throw StudioError("Choose a playlist from list_music.") }
            selectedPlaylistID = id
            return snapshot()
        }
        store.registerNativeTool(name: "set_new_playlist_form", description: "Open, close or fill in the New playlist form in the Music tab: the name and whether it shuffles, loops and crossfades. finish_new_playlist_form makes the playlist.",
                                 inputs: CommandField.structure([CommandField("open", "boolean", "Show the form. Opening it starts empty.", required: false),
                                                                 CommandField("name", "string", "Playlist name, such as Walk-in or Offering.", required: false),
                                                                 CommandField("shuffle", "boolean", "Play in a random order.", required: false),
                                                                 CommandField("loop", "boolean", "Start over after the last track.", required: false),
                                                                 CommandField("crossfade", "number", "Seconds each track fades into the next. 0 is off.", required: false, min: 0, max: 20)]),
                                 outputSchema: state) { [self] args in
            if let open = args["open"] as? Bool { newPlaylist = open ? NewPlaylist(open: true) : NewPlaylist() }
            if let name = args["name"] as? String { newPlaylist.name = name }
            if let shuffle = args["shuffle"] as? Bool { newPlaylist.shuffle = shuffle }
            if let loop = args["loop"] as? Bool { newPlaylist.loop = loop }
            if let seconds = (args["crossfade"] as? NSNumber)?.doubleValue {
                guard (0...20).contains(seconds) else { throw StudioError("Choose a crossfade from 0 to 20 seconds.") }
                newPlaylist.crossfade = seconds
            }
            return snapshot()
        }
        store.registerNativeTool(name: "finish_new_playlist_form", description: "Make the playlist the New playlist form describes and show it in the Music tab, as the form's Create button does, or cancel the form.",
                                 inputs: CommandField.structure([CommandField("create", "boolean", "Make the playlist. false cancels.")]), outputSchema: state) { [self, weak store] args in
            guard let store else { return [:] }
            if args["create"] as? Bool ?? true {
                let name = newPlaylist.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { throw StudioError("Name the playlist first.") }
                let made = try store.perform("create_music_playlist", ["name": name, "shuffle": newPlaylist.shuffle, "loop": newPlaylist.loop, "crossfade": newPlaylist.crossfade])
                selectedPlaylistID = made["playlist_id"] as? String
            }
            newPlaylist = NewPlaylist()
            return snapshot()
        }
        store.registerNativeTool(name: "show_service_times", description: "Open or close the service times editor in the Timers tab. set_service_times changes the times.",
                                 inputs: CommandField.structure([CommandField("visible", "boolean", "Open the editor.")]), outputSchema: state) { [self] args in
            serviceTimesOpen = args["visible"] as? Bool ?? true
            return snapshot()
        }
        store.registerNativeTool(name: "set_canvas_displays", description: "Choose the displays, left to right, for a new canvas in Display setup, as the display menu beside Make canvas does. create_canvas makes it.",
                                 inputs: CommandField.structure([CommandField("output_ids", "array", "Displays in order, left to right.", items: ["type": "string"])]), outputSchema: state) { [self, weak store] args in
            let ids = args["output_ids"] as? [String] ?? []
            guard let store, ids.allSatisfy({ id in store.outputs.contains { $0.id == id } }) else { throw StudioError("Choose displays from list_outputs.") }
            canvasDisplayIDs = ids
            return snapshot()
        }
        store.registerNativeTool(name: "show_exit_code_prompt", description: "Show or hide the exit code box Show mode asks for before leaving. set_show_mode with the code leaves.",
                                 inputs: CommandField.structure([CommandField("visible", "boolean", "Show the box.")]), outputSchema: state) { [self] args in
            exitPromptOpen = args["visible"] as? Bool ?? true
            return snapshot()
        }
        store.registerNativeTool(name: "set_page_fields", description: "Type words into a show page before pressing its button, such as the picture to make on the Library page or the command to try on the Control page. get_screen_choices lists the fields.",
                                 inputs: CommandField.structure([CommandField("page", "string", "Page.", choices: Self.pageFields.keys.sorted()),
                                                                 CommandField("values", "object", "Words for each field, by name: " + Self.pageFields.sorted { $0.key < $1.key }.map { page in page.key + " has " + page.value.keys.sorted().joined(separator: ", ") }.joined(separator: "; ") + ".")]),
                                 outputSchema: state) { [self] args in
            let page = args["page"] as? String ?? ""
            guard let known = Self.pageFields[page] else { throw StudioError("Choose a page: " + Self.pageFields.keys.sorted().joined(separator: ", ") + ".") }
            for (name, value) in args["values"] as? JSONRecord ?? [:] {
                guard known[name] != nil else { throw StudioError("\(page) has no field called \(name). It has " + known.keys.sorted().joined(separator: ", ") + ".") }
                guard let text = value as? String else { throw StudioError("Give \(name) as words.") }
                if page == "messages", name == "quick_position", MessageTemplate.Position(rawValue: text) == nil { throw StudioError("Choose a position: bottom, top, center or banner.") }
                if page == "library", name == "palette", GraphicDesign.Palette(rawValue: text) == nil { throw StudioError("Choose a palette: " + GraphicDesign.Palette.allCases.map(\.rawValue).joined(separator: ", ") + ".") }
                fields[page, default: [:]][name] = text
            }
            return snapshot()
        }
        store.registerNativeAsyncTool(name: "learn_control_mapping", description: "Wait for the next button pressed on a MIDI controller, Stream Deck or other equipment, then make a new mapping for it, or point an existing mapping at it, as the Learn buttons do.",
                                      inputs: CommandField.structure([CommandField("mapping_id", "string", "Mapping to change. Leave out to make a new one.", required: false),
                                                                      CommandField("seconds", "number", "How long to wait.", required: false, min: 1, max: 60)]),
                                      outputSchema: CommandField.structure([CommandField("mapping_id", "string", "The mapping."), CommandField("trigger", "object", "What was heard.")])) { [self, weak store] args in
            guard let store else { throw StudioError("Open Screens first.") }
            let mappingID = args["mapping_id"] as? String
            if let mappingID, !store.showSetup.control.mappings.contains(where: { $0.id == mappingID }) { throw StudioError("Choose a mapping from list_control_mappings.") }
            guard learningMapping == nil else { throw StudioError("Screens is already waiting for a button.") }
            learningMapping = mappingID ?? "new"
            defer { learningMapping = nil }
            let heard = try await store.performAsync("learn_control_trigger", ["seconds": (args["seconds"] as? NSNumber)?.doubleValue ?? 15])
            guard var trigger = heard["trigger"] as? JSONRecord else { throw StudioError("Nothing was pressed in time.") }
            let title = trigger.removeValue(forKey: "title") as? String
            if let mappingID {
                try store.perform("update_control_mapping", ["mapping_id": mappingID, "trigger": trigger])
                return ["mapping_id": mappingID, "trigger": trigger]
            }
            let made = try store.perform("create_control_mapping", ["name": title ?? "Mapping", "trigger": trigger, "actions": []])
            return ["mapping_id": made["mapping_id"] ?? "", "trigger": trigger]
        }
    }

    /// The playlist the Music tab shows: the one chosen, else the one playing, else the first.
    func shownPlaylistID(in store: StudioStore) -> String? {
        let playlists = store.showSetup.musicPlaylists
        if let id = selectedPlaylistID, playlists.contains(where: { $0.id == id }) { return id }
        if let id = MusicPlayer.shared.playlistID, playlists.contains(where: { $0.id == id }) { return id }
        return playlists.first?.id
    }

    private func songRecord(_ store: StudioStore) -> JSONRecord {
        var record: JSONRecord = ["nashville": songTools.nashville, "find_words": songTools.findWords, "arrangement_name": songTools.arrangementName]
        record["slide_id"] = songTools.slideID ?? store.selectedSlide?.id ?? store.selectedItem?.slides.first?.id
        return record
    }
}
