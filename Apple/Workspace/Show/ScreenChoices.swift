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

    /// Settings › Cloud: what is expanded, what is typed before Join, and which prompt is open. The API token field
    /// is left out on purpose: a secret typed on screen stays off the command layer, and set_cloudflare_api_token
    /// takes the token directly.
    struct CloudPage: Equatable {
        static let prompts = ["new_workspace", "rename_workspace", "delete_workspace", "remove_device", "leave",
                              "delete_cloud_media", "delete_unused_cloud_media", "delete_media_now", "switch_storage", "replace_google_account"]
        /// How long an invite can last.
        static let inviteLengths = ["15_minutes", "1_day", "7_days"]
        static let tabs = ["account", "workspaces"]
        /// The tab the page shows: account (Cloudflare, cloud services, media storage, this computer, devices) or
        /// workspaces (syncing, workspaces, screens on your computers, replaced changes).
        var tab = "account"
        var tokenOpen = false
        /// Files in the cloud is expanded under Media.
        var mediaFilesOpen = false
        /// Recently Deleted is expanded under Media.
        var deletedOpen = false
        /// How long the next invite lasts.
        var inviteLasts = "15_minutes"
        var joinAddress = ""
        var joinCode = ""
        var expandedComputerIDs: [String] = []
        /// The prompt open over the page, from `prompts`, and the workspace or device it is about.
        var prompt: String?
        var promptTarget: String?
        /// The name typed into the New workspace or Rename workspace prompt.
        var promptName = ""

        var record: JSONRecord {
            var record: JSONRecord = ["tab": tab, "token_open": tokenOpen, "media_files_open": mediaFilesOpen, "deleted_open": deletedOpen, "invite_lasts": inviteLasts, "join_address": joinAddress, "join_code": joinCode,
                                      "expanded_computer_ids": expandedComputerIDs, "prompt_name": promptName]
            record["prompt"] = prompt
            record["prompt_target"] = promptTarget
            return record
        }
    }

    /// Settings › Inputs: the tab shown, the input chosen in each tab's list, whether the chosen video input's picture
    /// shows, and the input whose Routing sheet is open.
    struct InputsPage: Equatable {
        static let tabs = ["video", "audio"]
        var tab = "video"
        var videoInputID: String?
        var audioInputID: String?
        var preview = true
        var routingInputID: String?
        var record: JSONRecord {
            var result: JSONRecord = ["tab": tab, "preview": preview]
            result["video_input_id"] = videoInputID
            result["audio_input_id"] = audioInputID
            result["routing_input_id"] = routingInputID
            return result
        }
    }

    /// Settings › Sections & Labels: the tab shown and the saved section and label chosen in each tab's list.
    struct SectionsLabelsPage: Equatable {
        static let tabs = ["sections", "labels"]
        var tab = "sections"
        var sectionID: String?
        var labelID: String?
        var record: JSONRecord {
            var result: JSONRecord = ["tab": tab]
            result["section_id"] = sectionID
            result["label_id"] = labelID
            return result
        }
    }

    /// The Edit… popover from a slide's Section or Label menu: the slide, which of the two it edits, and the name and
    /// color chosen so far, before Save.
    struct SectionLabelEditor: Equatable {
        static let kinds = ["section", "label"]
        var slideID: String
        var kind: String
        var name: String
        var color: String
        var record: JSONRecord { ["slide_id": slideID, "kind": kind, "name": name, "color": color] }
    }

    /// Settings › Key Mappings: the tab, search and switches that narrow the list, the mapping waiting for a key, a
    /// key that clashes waiting for Replace, whether Reset is being confirmed, and a problem with the key last typed.
    struct KeyMappingsPage: Equatable {
        static let filters = ["all", "menu", "show", "unused"]
        var filter = "all"
        var query = ""
        var customized = false
        var conflicts = false
        var recordingID: String?
        var pendingReplace: (id: String, key: String, usedBy: String)?
        var confirmingReset = false
        var issue: (id: String, text: String)?

        static func == (a: Self, b: Self) -> Bool {
            a.filter == b.filter && a.query == b.query && a.customized == b.customized && a.conflicts == b.conflicts
                && a.recordingID == b.recordingID && a.pendingReplace?.id == b.pendingReplace?.id && a.pendingReplace?.key == b.pendingReplace?.key
                && a.confirmingReset == b.confirmingReset && a.issue?.id == b.issue?.id && a.issue?.text == b.issue?.text
        }

        var record: JSONRecord {
            var result: JSONRecord = ["filter": filter, "query": query, "customized": customized, "conflicts": conflicts, "confirming_reset": confirmingReset]
            result["recording_id"] = recordingID
            result["pending_replace"] = pendingReplace.map { ["id": $0.id, "key": $0.key, "used_by": $0.usedBy] }
            result["issue"] = issue.map { ["id": $0.id, "text": $0.text] }
            return result
        }
    }

    /// The Hot key… popover from a slide's menu: the slide and the letter chosen so far, before Save.
    struct SlideHotKeyEditor: Equatable {
        var slideID: String
        var key: String
        var record: JSONRecord { ["slide_id": slideID, "key": key] }
    }

    /// Settings › Audio: which routing grids are expanded.
    struct AudioPage: Equatable {
        var mainRoutingOpen = false
        var broadcastRoutingOpen = false
        var record: JSONRecord { ["main_routing_open": mainRoutingOpen, "broadcast_routing_open": broadcastRoutingOpen] }
    }

    @Published private(set) var songTools = SongTools()
    @Published private(set) var cloudPage = CloudPage()
    @Published private(set) var inputsPage = InputsPage()
    @Published private(set) var audioPage = AudioPage()
    @Published private(set) var sectionsLabelsPage = SectionsLabelsPage()
    @Published private(set) var sectionLabelEditor: SectionLabelEditor?
    @Published private(set) var slideHotKeyEditor: SlideHotKeyEditor?
    @Published private(set) var keyMappingsPage = KeyMappingsPage()
    @Published private(set) var composer: StepDraft?
    @Published private(set) var selectedMessageID: String?
    @Published private(set) var selectedPlaylistID: String?
    @Published private(set) var newPlaylist = NewPlaylist()
    @Published private(set) var serviceTimesOpen = false
    @Published private(set) var canvasDisplayIDs: [String] = []
    @Published private(set) var exitPromptOpen = false
    @Published private(set) var learningMapping: String?
    @Published private(set) var fields: [String: [String: String]] = ["library": ["palette": "midnight"], "control": ["test_command": "next"], "messages": ["quick_position": "bottom"], "stage": ["flash": "off"]]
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
        "broadcast": ["destination_name": "Name for a new extra stream destination.", "destination_server": "Its RTMP or RTMPS server address."],
        "stage": ["message_text": "Words typed into the Stage tab's stage message box (show_stage_message shows them).",
                  "flash": "on or off: whether Show makes the stage message flash."]
    ]

    func field(_ page: String, _ name: String) -> String { fields[page]?[name] ?? "" }
    /// Empties the Join with a code fields once joining succeeds.
    /// Google signed in with a different account than the files are in, so the page asks before using it.
    func askToReplaceGoogleAccount() { cloudPage.prompt = "replace_google_account"; cloudPage.promptTarget = nil }
    func clearCloudJoin() { cloudPage.joinAddress = ""; cloudPage.joinCode = "" }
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
        case "set_timecode_settings": ["enabled": .bool(true)]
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
            CommandField("notices", "object", "The last result each page reported, by page."),
            CommandField("inputs_page", "object", "Settings › Inputs: tab (video or audio), the video_input_id and audio_input_id chosen in each tab's list, preview (the chosen video input's picture shows) and routing_input_id, the input whose Routing sheet is open."),
            CommandField("audio_page", "object", "Settings › Audio: main_routing_open and broadcast_routing_open, whether each routing grid is expanded."),
            CommandField("sections_labels_page", "object", "Settings › Sections & Labels: tab (sections or labels) and the section_id and label_id chosen in each tab's list."),
            CommandField("key_mappings_page", "object", "Settings › Key Mappings: filter (all, menu, show or unused), query, customized, conflicts, recording_id (the mapping waiting for a key), pending_replace (id, key and used_by, waiting for Replace), confirming_reset and issue (id and text of a key refused)."),
            CommandField("slide_hot_key_editor", "object", "The Hot key… popover open from a slide's menu: slide_id and the letter chosen before Save (empty for none).", required: false),
            CommandField("section_label_editor", "object", "The Edit… popover open from a slide's Section or Label menu: slide_id, kind (section or label), and the name and color chosen before Save.", required: false),
            CommandField("cloud_page", "object", "Settings › Cloud: tab (account or workspaces), token_open (Use an API token instead is expanded), media_files_open (Files in the cloud is expanded), deleted_open (Recently Deleted is expanded), invite_lasts (how long the next invite lasts), join_address (the invite link typed under Join with an invite) and join_code, expanded_computer_ids under Screens on your computers, and the open prompt with its prompt_target and prompt_name.")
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
            result["cloud_page"] = cloudPage.record
            result["inputs_page"] = inputsPage.record
            result["audio_page"] = audioPage.record
            result["sections_labels_page"] = sectionsLabelsPage.record
            result["section_label_editor"] = sectionLabelEditor?.record
            result["slide_hot_key_editor"] = slideHotKeyEditor?.record
            result["key_mappings_page"] = keyMappingsPage.record
            return result
        }
        store.registerNativeTool(name: "get_screen_choices", description: "Read the choices on the show pages and in Settings › Cloud, Inputs, Audio and Sections & Labels that are not saved: the tabs and expanded sections of those Settings pages, the Edit… popover of a slide's Section or Label menu, the Hot key… popover of a slide's menu, Settings › Key Mappings' tab, search and switches, the song tools' slide and Nashville preview, a step being built, the selected message, the service times editor, the displays chosen for a canvas, words typed into pages before their buttons, each page's last result, and what the Cloud page has expanded, typed and open.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { _ in snapshot() }

        store.registerNativeTool(name: "set_song_tools", description: "Change the song and slide tools page: which slide its Slide section shows, whether the chord preview uses Nashville numbers, the words Format words looks for, and the name typed for a new or renamed arrangement in the arrangement bar.",
                                 inputs: CommandField.structure([CommandField("slide_id", "string", "Slide of the selected presentation. Empty follows the selected slide.", required: false),
                                                                 CommandField("nashville", "boolean", "Show the chord preview as Nashville numbers.", required: false),
                                                                 CommandField("find_words", "string", "Words for the format buttons to find.", required: false),
                                                                 CommandField("arrangement_name", "string", "Name typed in the arrangement bar's New arrangement or Rename prompt.", required: false)]),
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
        store.registerNativeTool(name: "set_inputs_page", description: "Change Settings › Inputs without changing any input: switch between its Video Inputs and Audio Inputs tabs, choose the input shown under each tab's list, show or hide the chosen video input's picture (the eye under it), or open and close an input's Routing sheet. Only the inputs given change.",
                                 inputs: CommandField.structure([
                                    CommandField("tab", "string", "The tab to show.", required: false, choices: InputsPage.tabs),
                                    CommandField("video_input_id", "string", "The video input to show, from get_inputs.", required: false),
                                    CommandField("audio_input_id", "string", "The audio input to show, from get_inputs.", required: false),
                                    CommandField("preview", "boolean", "Show the chosen video input's picture.", required: false),
                                    CommandField("routing_input_id", "string", "The input whose Routing sheet to open, or empty to close it.", required: false)
                                 ]), outputSchema: state) { [self] args in
            var page = inputsPage
            if let tab = args["tab"] as? String {
                guard InputsPage.tabs.contains(tab) else { throw StudioError("Choose the video or audio tab.") }
                page.tab = tab
            }
            if let id = args["video_input_id"] as? String { page.videoInputID = id; page.tab = "video" }
            if let id = args["audio_input_id"] as? String { page.audioInputID = id; page.tab = "audio" }
            if let preview = args["preview"] as? Bool { page.preview = preview }
            if let id = args["routing_input_id"] as? String { page.routingInputID = id.isEmpty ? nil : id }
            inputsPage = page
            return snapshot()
        }
        store.registerNativeTool(name: "set_sections_labels_page", description: "Change Settings › Sections & Labels without changing any saved section or label: switch between its Sections and Labels tabs, or choose the saved section or label shown under each tab's list. Only the inputs given change.",
                                 inputs: CommandField.structure([
                                    CommandField("tab", "string", "The tab to show.", required: false, choices: SectionsLabelsPage.tabs),
                                    CommandField("section_id", "string", "The saved section to show, from get_sections_and_labels.", required: false),
                                    CommandField("label_id", "string", "The saved label to show, from get_sections_and_labels.", required: false)
                                 ]), outputSchema: state) { [self] args in
            var page = sectionsLabelsPage
            if let tab = args["tab"] as? String {
                guard SectionsLabelsPage.tabs.contains(tab) else { throw StudioError("Choose the sections or labels tab.") }
                page.tab = tab
            }
            if let id = args["section_id"] as? String { page.sectionID = id.isEmpty ? nil : id; page.tab = "sections" }
            if let id = args["label_id"] as? String { page.labelID = id.isEmpty ? nil : id; page.tab = "labels" }
            sectionsLabelsPage = page
            return snapshot()
        }
        store.registerNativeTool(name: "set_section_label_editor", description: "Open, change or close the Edit… popover of a slide's Section or Label menu, on the slide's tile. Opening it fills in the slide's section or label and its color; a name that matches a saved section or label takes the saved color unless a color is given. Save in the popover runs start_section or update_section for a section, and set_slide_label for a label. An empty slide_id closes it.",
                                 inputs: CommandField.structure([
                                    CommandField("slide_id", "string", "Slide of the selected presentation, or empty to close the popover."),
                                    CommandField("kind", "string", "Edit the slide's section or its label. Defaults to the one open, then section.", required: false, choices: SectionLabelEditor.kinds),
                                    CommandField("name", "string", "The name typed.", required: false),
                                    CommandField("color", "string", "The six-digit color chosen.", required: false)
                                 ]), outputSchema: state) { [self, weak store] args in
            guard let store else { return [:] }
            let id = args["slide_id"] as? String ?? ""
            guard !id.isEmpty else { sectionLabelEditor = nil; return snapshot() }
            guard let item = store.service.items.first(where: { $0.slides.contains { $0.id == id } }),
                  let slide = item.slides.first(where: { $0.id == id }) else { throw StudioError("Choose a slide from get_service.") }
            let kind = args["kind"] as? String ?? sectionLabelEditor?.kind ?? "section"
            guard SectionLabelEditor.kinds.contains(kind) else { throw StudioError("Edit the section or the label.") }
            let saved = store.showSetup.sectionsAndLabels
            var editor = sectionLabelEditor
            if editor?.slideID != id || editor?.kind != kind {
                editor = kind == "section"
                    ? SectionLabelEditor(slideID: id, kind: kind, name: item.section(of: slide)?.name ?? "", color: item.section(of: slide)?.color ?? "#22C55E")
                    : SectionLabelEditor(slideID: id, kind: kind, name: item.ownLabel(of: slide) ?? "",
                                         color: item.ownLabel(of: slide).flatMap { saved.label(named: $0)?.color } ?? "#64748B")
            }
            if let name = args["name"] as? String {
                editor?.name = name
                let match = kind == "section" ? saved.section(named: name)?.color : saved.label(named: name)?.color
                if args["color"] == nil, let match { editor?.color = match }
            }
            if let color = args["color"] as? String {
                guard color.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil else { throw StudioError("Use a six-digit color such as #3B82F6.") }
                editor?.color = color.uppercased()
            }
            sectionLabelEditor = editor
            return snapshot()
        }
        store.registerNativeTool(name: "set_key_mappings_page", description: "Change Settings › Key Mappings without changing any key: its All, Menu, Show and Unused tabs, the search, the Customized and Conflicts switches, which mapping waits for a key to be typed (recording_id, as clicking its key does; empty stops), the Replace question for a key another mapping uses (pending_replace; empty closes it; Replace runs set_key_mapping with replace true), the Reset Key Mappings… question (confirming_reset; Reset runs reset_key_mappings) and the problem shown beside a mapping (issue_id and issue_text; empty clears it). Only the inputs given change.",
                                 inputs: CommandField.structure([
                                    CommandField("filter", "string", "The tab to show.", required: false, choices: KeyMappingsPage.filters),
                                    CommandField("query", "string", "Words to search for in the commands and their keys.", required: false),
                                    CommandField("customized", "boolean", "Show only mappings changed or given a key.", required: false),
                                    CommandField("conflicts", "boolean", "Show only mappings that share a key.", required: false),
                                    CommandField("recording_id", "string", "The mapping waiting for a key, or empty.", required: false),
                                    CommandField("pending_replace_id", "string", "The mapping that would take the key, or empty to close the question.", required: false),
                                    CommandField("pending_replace_key", "string", "The key, such as Command-Shift-M.", required: false),
                                    CommandField("confirming_reset", "boolean", "Ask whether to reset every key.", required: false),
                                    CommandField("issue_id", "string", "The mapping a problem is shown beside, or empty to clear it.", required: false),
                                    CommandField("issue_text", "string", "The problem, in a sentence.", required: false)
                                 ]), outputSchema: state) { [self, weak store] args in
            guard let store else { return [:] }
            var page = keyMappingsPage
            if let filter = args["filter"] as? String {
                guard KeyMappingsPage.filters.contains(filter) else { throw StudioError("Choose all, menu, show or unused.") }
                page.filter = filter
            }
            if let query = args["query"] as? String { page.query = query }
            if let on = args["customized"] as? Bool { page.customized = on }
            if let on = args["conflicts"] as? Bool { page.conflicts = on }
            let entries = KeyMappings.shared.entries(in: store)
            if let id = args["recording_id"] as? String {
                guard id.isEmpty || entries.contains(where: { $0.id == id }) else { throw StudioError("Choose a mapping from get_key_mappings.") }
                page.recordingID = id.isEmpty ? nil : id
                if !id.isEmpty { page.issue = nil }
            }
            if let id = args["pending_replace_id"] as? String {
                if id.isEmpty {
                    page.pendingReplace = nil
                } else {
                    guard let combo = try KeyCombo.parse(args["pending_replace_key"] as? String ?? ""), entries.contains(where: { $0.id == id }) else {
                        throw StudioError("Give the mapping and the key it would take.")
                    }
                    let owners = entries.filter { $0.id != id && ($0.key == combo || ($0.kind == .section && $0.key?.key == combo.key && combo.control)) }
                    page.pendingReplace = (id, combo.name, owners.map(\.title).joined(separator: " and "))
                }
            }
            if let on = args["confirming_reset"] as? Bool { page.confirmingReset = on }
            if let id = args["issue_id"] as? String { page.issue = id.isEmpty ? nil : (id, args["issue_text"] as? String ?? "") }
            keyMappingsPage = page
            return snapshot()
        }
        store.registerNativeTool(name: "set_slide_hot_key_editor", description: "Open, change or close the Hot key… popover of a slide's menu, on the slide's tile: a keyboard of the letters A to Z showing the slide's letter and the letters other slides of the presentation use. Opening it fills in the slide's letter. Save in the popover runs edit_slide hot_key with replace true, so a letter another slide had moves to this one; Clear runs edit_slide hot_key with an empty letter. An empty slide_id closes it.",
                                 inputs: CommandField.structure([
                                    CommandField("slide_id", "string", "Slide of the service, or empty to close the popover."),
                                    CommandField("key", "string", "The letter chosen, A to Z, or empty for none.", required: false)
                                 ]), outputSchema: state) { [self, weak store] args in
            guard let store else { return [:] }
            let id = args["slide_id"] as? String ?? ""
            guard !id.isEmpty else { slideHotKeyEditor = nil; return snapshot() }
            guard let slide = store.service.items.lazy.flatMap(\.slides).first(where: { $0.id == id }) else { throw StudioError("Choose a slide from get_service.") }
            var editor = slideHotKeyEditor?.slideID == id ? slideHotKeyEditor! : SlideHotKeyEditor(slideID: id, key: slide.hotKey ?? "")
            if let key = args["key"] as? String { editor.key = try SlideHotKey.normalized(key) ?? "" }
            slideHotKeyEditor = editor
            return snapshot()
        }
        store.registerNativeTool(name: "set_audio_page", description: "Expand or collapse the routing grids in Settings › Audio: the main output's and the NDI and SDI sound's. Only the inputs given change.",
                                 inputs: CommandField.structure([
                                    CommandField("main_routing_open", "boolean", "Expand the main output's routing grid.", required: false),
                                    CommandField("broadcast_routing_open", "boolean", "Expand the NDI and SDI routing grid.", required: false)
                                 ]), outputSchema: state) { [self] args in
            if let open = args["main_routing_open"] as? Bool { audioPage.mainRoutingOpen = open }
            if let open = args["broadcast_routing_open"] as? Bool { audioPage.broadcastRoutingOpen = open }
            return snapshot()
        }
        store.registerNativeTool(name: "set_cloud_page", description: "Change Settings › Cloud without pressing its buttons: switch between its Account and Workspaces tabs, expand or collapse Use an API token instead, Files in the cloud or Recently Deleted, choose how long the next invite lasts, type the address and code for Join, expand or collapse a computer under Screens on your computers, or open or close a prompt (New Workspace…, Rename…, Delete…, Remove…, Leave…, Delete… and Delete Unused… for files in the cloud, Delete Now… in Recently Deleted, Switch to… for storage, or using a different Google account) and type the name it asks for. Only the inputs given change. finish_cloud_prompt answers the open prompt; join_cloud joins.",
                                 inputs: CommandField.structure([
                                    CommandField("tab", "string", "The tab to show: account or workspaces.", required: false, choices: CloudPage.tabs),
                                    CommandField("token_open", "boolean", "Expand Use an API token instead.", required: false),
                                    CommandField("media_files_open", "boolean", "Expand Files in the cloud under Media.", required: false),
                                    CommandField("deleted_open", "boolean", "Expand Recently Deleted under Media.", required: false),
                                    CommandField("invite_lasts", "string", "How long the next invite lasts. create_join_code makes it.", required: false, choices: CloudPage.inviteLengths),
                                    CommandField("join_address", "string", "The address or join link typed under Join with a code.", required: false),
                                    CommandField("join_code", "string", "A join code to use with Join when join_address is a bare address; the invite link already carries it.", required: false),
                                    CommandField("expanded_computer_ids", "array", "Computers expanded under Screens on your computers, from list_screens.", required: false, items: ["type": "string"]),
                                    CommandField("prompt", "string", "The prompt to open, or none to close it.", required: false, choices: CloudPage.prompts + ["none"]),
                                    CommandField("prompt_target", "string", "The workspace_id for rename_workspace and delete_workspace, the device_id for remove_device, workspace_id/media_id from list_cloud_media for delete_cloud_media or from list_deleted_media for delete_media_now, or google_drive or cloudflare for switch_storage.", required: false),
                                    CommandField("prompt_name", "string", "The name typed into the New workspace or Rename workspace prompt.", required: false)
                                 ]), outputSchema: state) { [self] args in
            var page = cloudPage
            if let tab = args["tab"] as? String { page.tab = tab }
            if let open = args["token_open"] as? Bool { page.tokenOpen = open }
            if let open = args["media_files_open"] as? Bool { page.mediaFilesOpen = open }
            if let open = args["deleted_open"] as? Bool { page.deletedOpen = open }
            if let lasts = args["invite_lasts"] as? String { page.inviteLasts = lasts }
            if let address = args["join_address"] as? String { page.joinAddress = address }
            if let code = args["join_code"] as? String { page.joinCode = code }
            if let ids = args["expanded_computer_ids"] as? [String] {
                let known = Set(KnownScreens.shared.computers.map(\.id))
                guard ids.allSatisfy(known.contains) else { throw StudioError("Choose computers from list_screens.") }
                page.expandedComputerIDs = ids
            }
            if let prompt = args["prompt"] as? String {
                if prompt == "none" {
                    page.prompt = nil
                    page.promptTarget = nil
                } else {
                    let target = args["prompt_target"] as? String
                    let cloud = ScreensCloud.shared
                    switch prompt {
                    case "rename_workspace", "delete_workspace":
                        guard let workspace = cloud.workspaces.first(where: { $0.id == target }) else { throw StudioError("Choose a workspace from list_workspaces.") }
                        if prompt == "rename_workspace" && args["prompt_name"] == nil { page.promptName = workspace.name }
                    case "remove_device":
                        guard cloud.devices.contains(where: { $0.id == target }) else { throw StudioError("Choose a device from list_cloud_devices.") }
                        guard target != cloud.settings.deviceID else { throw StudioError("This computer can't remove itself. Use Sign Out or Leave instead.") }
                    case "new_workspace":
                        if args["prompt_name"] == nil { page.promptName = "" }
                    case "delete_cloud_media":
                        let parts = (target ?? "").split(separator: "/").map(String.init)
                        guard parts.count == 2, CloudMedia.shared.files.contains(where: { $0.workspaceID == parts[0] && $0.mediaID == parts[1] }) else {
                            throw StudioError("Give prompt_target as workspace_id/media_id from list_cloud_media.")
                        }
                    case "delete_media_now":
                        guard CloudMedia.shared.recentlyDeleted.contains(where: { $0.id == target }) else {
                            throw StudioError("Give prompt_target as workspace_id/media_id from list_deleted_media.")
                        }
                    case "switch_storage":
                        guard let kind = CloudStorageKind(rawValue: target ?? ""), let now = CloudMedia.shared.place?.kind, kind != now else {
                            throw StudioError("Give prompt_target as the storage to switch to: google_drive or cloudflare.")
                        }
                    default: break
                    }
                    page.prompt = prompt
                    page.promptTarget = ["new_workspace", "leave", "delete_unused_cloud_media", "replace_google_account"].contains(prompt) ? nil : target
                }
            }
            if let name = args["prompt_name"] as? String { page.promptName = name }
            cloudPage = page
            return snapshot()
        }
        store.registerNativeAsyncTool(name: "finish_cloud_prompt", description: "Answer the prompt open in Settings › Cloud, as its buttons do: confirm or cancel. A New workspace prompt confirms with start_from this_library (Copy what's open now) or empty (Start empty); a Rename prompt uses the name typed with set_cloud_page. The prompt, its target and name can also be given here, as the page's own buttons do once the prompt has closed.",
                                      inputs: CommandField.structure([
                                        CommandField("answer", "string", "Confirm the prompt's action or cancel it.", choices: ["confirm", "cancel"]),
                                        CommandField("start_from", "string", "For New workspace: copy what's open now, or start empty.", required: false, choices: ["this_library", "empty"]),
                                        CommandField("prompt", "string", "The prompt being answered. Defaults to the open one.", required: false, choices: CloudPage.prompts),
                                        CommandField("prompt_target", "string", "Its workspace_id, device_id, workspace_id/media_id for delete_cloud_media and delete_media_now, or the storage for switch_storage. Defaults to the open prompt's.", required: false),
                                        CommandField("prompt_name", "string", "The name for New workspace or Rename. Defaults to the one typed.", required: false)
                                      ]), outputSchema: state) { [self, weak store] args in
            let page = cloudPage
            guard let store, let prompt = args["prompt"] as? String ?? page.prompt else { throw StudioError("No prompt is open in Settings › Cloud.") }
            let target = args["prompt_target"] as? String ?? page.promptTarget ?? ""
            let name = args["prompt_name"] as? String ?? page.promptName
            cloudPage.prompt = nil
            cloudPage.promptTarget = nil
            guard args["answer"] as? String == "confirm" else { return snapshot() }
            switch prompt {
            case "new_workspace":
                _ = try await store.performAsync("create_workspace", ["name": name, "start_from": args["start_from"] as? String ?? "this_library"])
            case "rename_workspace":
                _ = try await store.performAsync("rename_workspace", ["workspace_id": target, "name": name])
            case "delete_workspace":
                _ = try await store.performAsync("delete_workspace", ["workspace_id": target])
            case "remove_device":
                _ = try await store.performAsync("remove_cloud_device", ["device_id": target])
            case "delete_cloud_media":
                let parts = target.split(separator: "/").map(String.init)
                guard parts.count == 2 else { throw StudioError("Give prompt_target as workspace_id/media_id from list_cloud_media.") }
                _ = try await store.performAsync("delete_cloud_media", ["workspace_id": parts[0], "media_id": parts[1]])
            case "delete_unused_cloud_media":
                _ = try await store.performAsync("delete_unused_cloud_media", [:])
            case "delete_media_now":
                let parts = target.split(separator: "/").map(String.init)
                guard parts.count == 2 else { throw StudioError("Give prompt_target as workspace_id/media_id from list_deleted_media.") }
                _ = try await store.performAsync("delete_media_now", ["workspace_id": parts[0], "media_id": parts[1]])
            case "switch_storage":
                _ = try await store.performAsync("choose_cloud_storage", ["storage": target])
            case "replace_google_account":
                _ = try await store.performAsync("sign_in_to_google_drive", ["replace_account": true])
            default:
                _ = try await store.performAsync("leave_cloud", [:])
            }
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
                if page == "stage", name == "flash", !["on", "off"].contains(text) { throw StudioError("Give flash as on or off.") }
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
