import SwiftUI

/// What the operator sees of the show controls: the controls drawer under the slides, the editor open in it,
/// Show mode, and the Coming up list. Every piece has a command, so a chatbot sees and changes the same state.
@MainActor
final class ShowWorkspace: ObservableObject {
    static let shared = ShowWorkspace()

    enum Tab: String, CaseIterable, Identifiable {
        case macros, timers, messages, stage, overlays, music, video
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var symbol: String {
            switch self {
            case .macros: "bolt.fill"
            case .timers: "timer"
            case .messages: "text.bubble"
            case .stage: "person.wave.2"
            case .overlays: "square.2.layers.3d"
            case .music: "music.note"
            case .video: "video"
            }
        }
    }

    enum Editor: Equatable {
        case macro(String), timer(String), message(String), overlay(String), musicPlaylist(String), slideActions(String), mapping(String)
        /// The Stage tab's quick phrases for the stage message.
        case stagePhrases
        var kind: String {
            switch self {
            case .macro: "macro"
            case .timer: "timer"
            case .message: "message"
            case .overlay: "overlay"
            case .musicPlaylist: "music_playlist"
            case .slideActions: "slide_actions"
            case .mapping: "mapping"
            case .stagePhrases: "stage_phrases"
            }
        }
        var id: String {
            switch self {
            case .macro(let id), .timer(let id), .message(let id), .overlay(let id), .musicPlaylist(let id), .slideActions(let id), .mapping(let id): id
            case .stagePhrases: ""
            }
        }
    }

    @Published private(set) var drawerOpen = ScreensPreferences.current.bool(forKey: "studio.show.drawer_open")
    @Published private(set) var tab = Tab(rawValue: ScreensPreferences.current.string(forKey: "studio.show.drawer_tab") ?? "") ?? .macros
    @Published private(set) var editor: Editor?
    /// The Video tab shows each camera's moving picture instead of its name. Off by default, so the drawer never opens
    /// a camera by itself and stays light on older Macs.
    /// The video input shown large at the top of the Video tab.
    @Published private(set) var enlargedVideoInput: String?
    @Published private(set) var videoLivePreview = ScreensPreferences.current.bool(forKey: "studio.show.video_live_preview")
    @Published private(set) var showModeActive = false
    @Published private(set) var comingUpOpen = false
    /// A click on Coming up pins its list open, so it stays when the pointer leaves. Closing the list unpins it.
    @Published private(set) var comingUpPinned = false
    /// New overlay is showing its starting designs.
    @Published private(set) var overlayStartsOpen = false
    @Published var messageValues: [String: [String: String]] = [:]
    /// Displays whose More display settings are open in Display setup.
    @Published private(set) var expandedDisplaySettings = Set<String>()
    @Published private(set) var issue: String?

    /// Parts of the window a destination belongs to, for Show mode's locks.
    static func part(for destination: DeskDestination) -> ShowModeProfile.Part? {
        switch destination {
        case .edit, .song: .editing
        case .looks: .looks
        case .displays: .displays
        case .themes: .themes
        case .bible: .bible
        case .transitions: .transitions
        case .broadcast: .broadcast
        case .assistant: .assistant
        case .connections, .appearance, .control, .band, .library, .lyrics: .settings
        case .run, .show: nil
        }
    }

    /// Whether Show mode lets the operator reach a part of the window.
    func allows(_ part: ShowModeProfile.Part, in store: StudioStore) -> Bool {
        !showModeActive || store.showSetup.showMode.state(part) == .open
    }

    func check(_ destination: DeskDestination, store: StudioStore) throws {
        guard showModeActive else { return }
        // Going back to Run leaves Show mode, so the two never disagree: with the exit code when one is set.
        if destination == .run {
            guard store.showSetup.showMode.exitCode.isEmpty else {
                _ = try? store.perform("show_exit_code_prompt", ["visible": true])
                throw StudioError("Enter the exit code to leave Show mode.")
            }
            showModeActive = false
            return
        }
        guard let part = Self.part(for: destination), store.showSetup.showMode.state(part) != .open else { return }
        throw StudioError("Show mode keeps \(part.title.lowercased()) closed during the service. Leave Show mode to use it.")
    }

    /// The drawer shows under the slides in Run and in Show mode; opening it elsewhere goes back to Run so the
    /// operator sees what opened.
    private func revealDrawer() {
        let navigation = DeskNavigation.shared
        if ![.run, .show].contains(navigation.destination) { navigation.open(.run) }
    }

    func register(in store: StudioStore) {
        let state = CommandField.structure([
            CommandField("drawer_open", "boolean", "The controls drawer is open under the slides."),
            CommandField("tab", "string", "Drawer tab.", choices: Tab.allCases.map(\.rawValue)),
            CommandField("editor_kind", "string", "The editor open in the drawer.", required: false),
            CommandField("editor_id", "string", "What it edits.", required: false),
            CommandField("show_mode", "boolean", "Show mode is on."),
            CommandField("coming_up_open", "boolean", "The Coming up list is open."),
            CommandField("coming_up_pinned", "boolean", "The open Coming up list stays open when the pointer leaves it, as after clicking Coming up."),
            CommandField("message_values", "object", "Words typed into each message's blanks, by message ID."),
            CommandField("expanded_display_settings", "array", "Displays whose More display settings are open in Display setup.", items: ["type": "string"]),
            CommandField("video_live_preview", "boolean", "The Video tab shows each camera's moving picture instead of its name."),
            CommandField("overlay_starts_open", "boolean", "New overlay is showing its starting designs."),
            CommandField("enlarged_video_input_id", "string", "The video input shown large at the top of the Video tab.", required: false)
        ])
        func snapshot() -> JSONRecord {
            var result: JSONRecord = ["drawer_open": drawerOpen, "tab": tab.rawValue, "show_mode": showModeActive, "overlay_starts_open": overlayStartsOpen, "video_live_preview": videoLivePreview, "coming_up_open": comingUpOpen, "coming_up_pinned": comingUpPinned, "message_values": messageValues,
                                      "expanded_display_settings": expandedDisplaySettings.sorted()]
            result["editor_kind"] = editor?.kind
            result["editor_id"] = editor?.id
            result["enlarged_video_input_id"] = enlargedVideoInput
            return result
        }
        store.registerNativeTool(name: "get_show_controls", description: "Read the show controls the operator sees: whether the controls drawer is open and on which tab, the editor open in it, Show mode, the Coming up list, the words typed into message blanks and whether the Video tab shows live pictures.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { _ in snapshot() }
        store.registerNativeTool(name: "show_controls_drawer", description: "Open or close the controls drawer under the slides, and choose its tab: macros, timers, messages, stage (the stage message and each stage screen's layout), overlays, music or video (the cameras and audio inputs set up in Settings › Inputs).",
                                 inputs: CommandField.structure([CommandField("visible", "boolean", "Open the drawer."),
                                                                 CommandField("tab", "string", "Tab to show.", required: false, choices: Tab.allCases.map(\.rawValue))]),
                                 outputSchema: state) { [self] args in
            drawerOpen = args["visible"] as? Bool ?? true
            ScreensPreferences.current.set(drawerOpen, forKey: "studio.show.drawer_open")
            if drawerOpen { revealDrawer() }
            if let name = args["tab"] as? String, let choice = Tab(rawValue: name) {
                tab = choice
                ScreensPreferences.current.set(choice.rawValue, forKey: "studio.show.drawer_tab")
                editor = nil
            }
            return snapshot()
        }
        store.registerNativeTool(name: "set_video_live_preview", description: "Turn Live Preview on or off in the Controls drawer's Video tab. On, each camera tile shows its moving picture; off, the default, each tile shows the input's name and no camera is opened for the drawer.",
                                 inputs: CommandField.structure([CommandField("enabled", "boolean", "Show live pictures.")]), outputSchema: state) { [self] args in
            videoLivePreview = args["enabled"] as? Bool ?? !videoLivePreview
            ScreensPreferences.current.set(videoLivePreview, forKey: "studio.show.video_live_preview")
            return snapshot()
        }
        store.registerNativeTool(name: "enlarge_video_input", description: "Show one video input large at the top of the Controls drawer's Video tab, as the button on its tile does, without putting it on any display. It shows a moving picture while Live Preview is on. Omit the input to make it small again.",
                                 inputs: CommandField.structure([CommandField("video_input_id", "string", "A video input from get_inputs, or from get_running_mac while running another Mac.", required: false)]), outputSchema: state) { [self, weak store] args in
            let id = (args["video_input_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let inputs = OtherMac.shared.report?.videoInputs ?? store?.showSetup.inputs.videoInputs ?? []
            if let id, !inputs.contains(where: { $0.id == id }) { throw StudioError("Choose a video input from the Video tab.") }
            enlargedVideoInput = id
            return snapshot()
        }
        store.registerNativeTool(name: "open_show_editor", description: "Open the editor for a macro, timer, message, overlay, music playlist, a slide's actions, a control mapping or the Stage tab's quick phrases, as clicking its edit button does. Changes are made with the matching update command (set_stage_message_phrases for the phrases).",
                                 inputs: CommandField.structure([CommandField("kind", "string", "What to edit.", choices: ["macro", "timer", "message", "overlay", "music_playlist", "slide_actions", "mapping", "stage_phrases"]),
                                                                 CommandField("id", "string", "Its ID. Not needed for stage_phrases.", required: false)]),
                                 outputSchema: state) { [self, weak store] args in
            guard let store else { return snapshot() }
            guard allows(.macros, in: store) || args["kind"] as? String == "message" else { throw StudioError("Show mode keeps editing closed. Leave Show mode to edit.") }
            let id = args["id"] as? String ?? ""
            switch args["kind"] as? String {
            case "macro": editor = .macro(id); tab = .macros
            case "timer": editor = .timer(id); tab = .timers
            case "message": editor = .message(id); tab = .messages
            case "overlay": editor = .overlay(id); tab = .overlays
            case "music_playlist": editor = .musicPlaylist(id); tab = .music
            case "stage_phrases": editor = .stagePhrases; tab = .stage
            case "slide_actions": editor = .slideActions(id)
            default: editor = .mapping(id)
            }
            // Open the editor where it lives: a slide's actions on the song and slide tools page, a mapping on the
            // Control page, everything else in the drawer under the slides.
            switch editor {
            case .slideActions(let slideID)?:
                try store.perform("select_slide", ["slide_id": slideID])
                try store.perform("set_song_tools", ["slide_id": slideID])
                DeskNavigation.shared.open(.song)
            case .mapping?:
                #if os(macOS)
                try store.perform("open_settings", ["page": SettingsPage.devices.rawValue])
                #else
                DeskNavigation.shared.open(.control)
                #endif
            default:
                drawerOpen = true
                revealDrawer()
            }
            return snapshot()
        }
        store.registerNativeTool(name: "show_overlay_starts", description: "Open or close the starting designs New overlay offers in the Overlays tab: blank, banner, corner card and title card. create_overlay with one of those styles, then open_overlay_design, does what choosing one does.",
                                 inputs: CommandField.structure([CommandField("visible", "boolean", "Show the designs.")]), outputSchema: state) { [self, weak store] args in
            let visible = args["visible"] as? Bool ?? true
            if visible { try store?.perform("show_controls_drawer", ["visible": true, "tab": "overlays"]) }
            overlayStartsOpen = visible
            return snapshot()
        }
        store.registerNativeTool(name: "open_overlay_design", description: "Open an overlay's design in the theme editor, where every object type is available, as Edit design and making a new overlay do.",
                                 inputs: CommandField.structure([ShowCommands.overlayID]), outputSchema: state) { [self, weak store] args in
            guard let store else { return snapshot() }
            guard allows(.macros, in: store), !showModeActive else { throw StudioError("Show mode keeps editing closed. Leave Show mode to edit.") }
            let id = args["overlay_id"] as? String ?? ""
            guard let overlay = store.showSetup.overlays.first(where: { $0.id == id }) else { throw StudioError("Choose an overlay from list_overlays.") }
            if let gallery = store.presentationThemes.first(where: { $0.id == overlay.layoutID })?.galleryID {
                try store.perform("open_theme_gallery", ["gallery_id": gallery])
            }
            try store.perform("select_presentation_theme", ["theme_id": overlay.layoutID])
            try store.perform("open_workspace_view", ["view": "themes"])
            return snapshot()
        }
        store.registerNativeTool(name: "close_show_editor", description: "Close the editor open in the controls drawer.", inputs: CommandField.structure([]), outputSchema: state) { [self] _ in
            editor = nil
            return snapshot()
        }
        store.registerNativeTool(name: "set_message_blanks", description: "Type words into a message's blanks in the Messages tab without showing it yet, as the operator does before pressing Show.",
                                 inputs: CommandField.structure([ShowCommands.messageID, CommandField("values", "object", "Words for each blank, by name.")]),
                                 outputSchema: state) { [self] args in
            let id = args["message_id"] as? String ?? ""
            messageValues[id] = (args["values"] as? JSONRecord ?? [:]).compactMapValues { $0 as? String }
            return snapshot()
        }
        store.registerNativeTool(name: "set_show_mode", description: "Turn Show mode on or off. Show mode is the simple, locked view for volunteers during a service: the service, the slides, every display and the macro buttons, with setup closed as the Show mode profile says. Leaving needs the exit code when one is set.",
                                 inputs: CommandField.structure([CommandField("active", "boolean", "Show mode on."),
                                                                 CommandField("code", "string", "The exit code, when leaving and one is set.", required: false)]),
                                 outputSchema: state) { [self, weak store] args in
            let active = args["active"] as? Bool ?? true
            if !active, showModeActive, let code = store?.showSetup.showMode.exitCode, !code.isEmpty, (args["code"] as? String) != code {
                throw StudioError("Enter the exit code to leave Show mode.")
            }
            showModeActive = active
            DeskNavigation.shared.open(active ? .show : .run)
            return snapshot()
        }
        store.registerNativeTool(name: "toggle_controls_drawer", description: "Open the controls drawer if it is closed, or close it if it is open, as the Controls button does.",
                                 inputs: CommandField.structure([]), outputSchema: state) { [self] _ in
            drawerOpen.toggle()
            ScreensPreferences.current.set(drawerOpen, forKey: "studio.show.drawer_open")
            if drawerOpen { revealDrawer() }
            return snapshot()
        }
        store.registerNativeTool(name: "enter_show_mode", description: "Turn Show mode on, as the Show mode menu item does.", inputs: CommandField.structure([]), outputSchema: state) { [self] _ in
            showModeActive = true
            DeskNavigation.shared.open(.show)
            return snapshot()
        }
        store.registerNativeTool(name: "set_display_settings_expanded", description: "Open or close a display's More display settings in Display setup.",
                                 inputs: CommandField.structure([PresentationCommands.outputID, CommandField("expanded", "boolean", "Show the settings.")]), outputSchema: state) { [self] args in
            let id = args["output_id"] as? String ?? ""
            if args["expanded"] as? Bool == true { expandedDisplaySettings.insert(id) } else { expandedDisplaySettings.remove(id) }
            return snapshot()
        }
        store.registerNativeTool(name: "show_coming_up", description: "Open or close the Coming up list, which shows what will happen with nobody pressing a button. Resting the pointer on Coming up opens it for as long as the pointer stays; clicking it opens and pins it. get_coming_up reads its contents.",
                                 inputs: CommandField.structure([
                                    CommandField("visible", "boolean", "Open the list."),
                                    CommandField("pinned", "boolean", "Keep the open list showing when the pointer leaves it, as clicking Coming up does. Leave it out to keep the current choice. Closing the list unpins it.", required: false)
                                 ]), outputSchema: state) { [self] args in
            comingUpOpen = args["visible"] as? Bool ?? true
            if !comingUpOpen { comingUpPinned = false }
            else if let pinned = args["pinned"] as? Bool { comingUpPinned = pinned }
            return snapshot()
        }
    }
}

/// Commands that open the new workspaces, registered with the rest of the show services.
@MainActor
enum ShowWorkspaceCommands {
    static func register(in store: StudioStore) {
        ShowWorkspace.shared.register(in: store)
        ScreenChoices.shared.register(in: store)
        WorkspacePrompt.shared.register(in: store)
        #if os(macOS)
        SettingsWindowState.shared.register(in: store)
        #endif
    }
}
