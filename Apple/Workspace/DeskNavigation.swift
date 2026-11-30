import SwiftUI

enum DeskDestination: String, CaseIterable {
    case run, edit, bible, transitions, connections, broadcast, displays, looks, themes, lyrics, assistant, appearance
}

enum OperatorClock {
    static func text(at date: Date) -> String {
        date.formatted(date: .omitted, time: .standard)
    }
}

@MainActor
final class DeskNavigation: ObservableObject {
    static let shared = DeskNavigation()
    @Published private(set) var destination = DeskDestination.run
    @Published private(set) var lookOutputID: String?
    let displayThemeChooser = DisplayThemeChooserState()
    @Published private(set) var expandedLookThemeOutputs = Set<String>()
    @Published private(set) var mediaOpen = false
    @Published private(set) var audioPickerOpen = false
    @Published private(set) var liveDraft: LiveComposerDraft?
    var composer: LiveChannel? { liveDraft?.channel }
    @Published private(set) var form: DeskSheet?
    @Published private(set) var serviceOnly = false
    @Published private(set) var page = DeskPage.slides
    @Published private(set) var library = false
    @Published private(set) var serviceForm: ServiceDeskForm?
    @Published private(set) var libraryScope = "services"
    @Published private(set) var libraryQuery = ""

    func open(_ destination: DeskDestination, lookOutputID: String? = nil) {
        TransitionWorkspace.shared.close()
        displayThemeChooser.dismiss()
        form = nil
        OperatorFormDrafts.shared.cancel(.workspace)
        liveDraft = nil
        audioPickerOpen = false
        serviceOnly = false
        page = .slides
        self.lookOutputID = lookOutputID
        self.destination = destination
    }

    func register(in store: StudioStore) {
        registerLiveDraft(in: store)
        OperatorFormDrafts.shared.register(in: store)
        OperatorRemoval.shared.register(in: store)
        ServiceBrowserState.shared.register(in: store)
        displayThemeChooser.register(in: store, navigation: self)
        let places = DeskDestination.allCases.map(\.rawValue)
        let fields = [
            CommandField("view", "string", "Operator workspace.", choices: places),
            CommandField("look_output_id", "string", "In the Looks workspace, show settings for this output only. Omit to show all displays.", required: false)
        ]
        let channelNames = LiveChannel.allCases.map(\.rawValue)
        let panels = DeskPage.allCases.map(\.rawValue)
        let scopes = ["services", "presentations"]
        let tabs = ["service", "library"]
        let viewState = CommandField.structure(fields + [
            CommandField("clock", "string", "Operator clock in the device's local time and preferred format, including seconds."),
            CommandField("theme_chooser_output_id", "string", "Display currently browsing theme previews.", required: false),
            CommandField("expanded_look_theme_outputs", "array", "Displays with the Themes by content section expanded in Looks.", items: ["type": "string"]),
            CommandField("panel", "string", "Page on compact devices.", choices: panels),
            CommandField("service_sidebar_visible", "boolean", "Whether a medium-width window shows the service sidebar."),
            CommandField("sidebar_tab", "string", "Service sidebar tab.", choices: tabs),
            CommandField("library_scope", "string", "Library search scope.", choices: scopes),
            CommandField("library_query", "string", "Library search text."),
            CommandField("sidebar_form", "string", "Current service sidebar form.", required: false),
            CommandField("media_open", "boolean", "The operator has opened the media browser."),
            CommandField("channel", "string", "Live channel being prepared.", required: false, choices: channelNames),
            CommandField("form", "string", "Active editing form.", required: false)
        ])
        let state = { [self, weak store] () -> JSONRecord in
            let outputs = Set(store?.outputs.map(\.id) ?? [])
            var result: JSONRecord = ["view": destination.rawValue, "media_open": mediaOpen, "clock": OperatorClock.text(at: .now),
                                      "expanded_look_theme_outputs": expandedLookThemeOutputs.intersection(outputs).sorted(),
                                      "panel": page.rawValue, "service_sidebar_visible": serviceOnly,
                                      "sidebar_tab": library ? "library" : "service",
                                      "library_scope": libraryScope, "library_query": libraryQuery]
            if let serviceForm { result["sidebar_form"] = serviceForm.id }
            if let lookOutputID, outputs.contains(lookOutputID) { result["look_output_id"] = lookOutputID }
            if let id = displayThemeChooser.selection?.outputID, outputs.contains(id) { result["theme_chooser_output_id"] = id }
            if let composer { result["channel"] = composer.rawValue }
            if let form { result["form"] = form.id }
            return result
        }
        store.registerNativeTool(name: "get_workspace_view", description: "Read the operator's current workspace, local clock and media browser state.",
                                 inputs: CommandField.structure([]), outputSchema: viewState, readOnly: true) { _ in state() }
        store.registerNativeTool(name: "set_look_theme_overrides_expanded", description: "Expand or collapse a display's Themes by content section in the Looks workspace.",
                                 inputs: CommandField.structure([PresentationCommands.outputID, CommandField("expanded", "boolean", "Show the theme choices for individual content types.")]),
                                 outputSchema: viewState) { [self, weak store] args in
            guard let id = args["output_id"] as? String, store?.outputs.contains(where: { $0.id == id }) == true else {
                throw StudioError("Choose a configured display.")
            }
            if args["expanded"] as? Bool == true { expandedLookThemeOutputs.insert(id) }
            else { expandedLookThemeOutputs.remove(id) }
            return state()
        }
        store.registerNativeTool(name: "open_workspace_view", description: "Open an operator workspace without changing audience playback. The Themes workspace starts at the gallery overview. Use open_theme_gallery to browse a gallery.",
                                 inputs: CommandField.structure(fields), outputSchema: viewState) { [self, weak store] args in
            guard let name = args["view"] as? String, let view = DeskDestination(rawValue: name) else { throw StudioError("Choose a workspace.") }
            let output = args["look_output_id"] as? String
            if let output {
                guard view == .looks, store?.outputs.contains(where: { $0.id == output }) == true else {
                    throw StudioError("Choose the Looks workspace and an existing display.")
                }
            }
            if view == .themes {
                try store?.perform("open_theme_gallery")
            }
            open(view, lookOutputID: output)
            return state()
        }
        store.registerNativeTool(name: "set_workspace_panel", description: "Choose the phone page or the service/display sidebar in a medium-width window. Wide windows show all three panels together.",
                                 inputs: CommandField.structure([CommandField("panel", "string", "Workspace panel.", choices: panels)]), outputSchema: viewState) { [self] args in
            guard let panel = DeskPage(rawValue: args["panel"] as? String ?? "") else { throw StudioError("Choose a panel.") }
            page = panel
            serviceOnly = panel == .service
            return state()
        }
        store.registerNativeTool(name: "set_service_sidebar", description: "Open the service order or library and optionally set its search and scope.",
                                 inputs: CommandField.structure([CommandField("tab", "string", "Sidebar tab.", choices: tabs),
                                                                 CommandField("scope", "string", "Browse services or presentation items.", required: false, choices: scopes),
                                                                 CommandField("query", "string", "Search the library; use an empty string to clear.", required: false)]),
                                 outputSchema: viewState) { [self] args in
            library = args["tab"] as? String == "library"
            serviceForm = nil
            OperatorFormDrafts.shared.cancel(.sidebar)
            if let scope = args["scope"] as? String { libraryScope = scope }
            if let query = args["query"] as? String { libraryQuery = query }
            page = .service
            serviceOnly = true
            return state()
        }
        store.registerNativeTool(name: "open_service_form", description: "Open a service sidebar form. Choose the Service tab with set_service_sidebar to dismiss it.",
                                 inputs: CommandField.structure([CommandField("form", "string", "Service sidebar form.", choices: ["new_service", "service_details", "new_item", "item_details"]),
                                                                 CommandField("item_id", "string", "Service item for item_details.", required: false)]),
                                 outputSchema: viewState) { [self, weak store] args in
            guard let store else { throw StudioError("Open the operator workspace.") }
            let choice: ServiceDeskForm
            switch args["form"] as? String {
            case "new_service": choice = .newService
            case "service_details": choice = .serviceDetails
            case "new_item": choice = .newItem
            case "item_details":
                guard let item = store.service.items.first(where: { $0.id == args["item_id"] as? String }) else { throw StudioError("Choose an existing service item.") }
                choice = .itemDetails(item)
            default: throw StudioError("Choose a service form.")
            }
            library = false
            page = .service
            serviceOnly = true
            OperatorFormDrafts.shared.open(choice, store: store)
            serviceForm = choice
            return state()
        }
        store.registerNativeTool(name: "open_workspace_form", description: "Open a form in the center of the workspace. Use open_workspace_view to leave it.",
                                 inputs: CommandField.structure([CommandField("form", "string", "Form to open.", choices: ["add_item", "edit_item", "rename_service", "new_service", "add_output", "rename_output", "save_look_preset", "rename_look_preset"]),
                                                                 CommandField("item_id", "string", "Item to edit.", required: false),
                                                                 CommandField("output_id", "string", "Display to rename.", required: false),
                                                                 CommandField("preset_id", "string", "Saved Look to rename.", required: false)]),
                                 outputSchema: viewState) { [self, weak store] args in
            guard let store else { throw StudioError("Open the operator workspace.") }
            let choice: DeskSheet
            switch args["form"] as? String {
            case "add_item": choice = .addItem
            case "rename_service": choice = .renameService
            case "new_service": choice = .newService
            case "add_output": choice = .addOutput
            case "save_look_preset": choice = .saveLook
            case "rename_look_preset":
                guard let look = store.lookPresets.first(where: { $0.id == args["preset_id"] as? String }) else { throw StudioError("Choose a saved Look.") }
                choice = .renameLook(look)
            case "edit_item":
                guard let item = store.service.items.first(where: { $0.id == args["item_id"] as? String }) else { throw StudioError("Choose an existing service item.") }
                choice = .editItem(item)
            case "rename_output":
                guard let output = store.outputs.first(where: { $0.id == args["output_id"] as? String }) else { throw StudioError("Choose an existing display.") }
                choice = .renameOutput(output)
            default: throw StudioError("Choose a workspace form.")
            }
            OperatorFormDrafts.shared.open(choice, store: store)
            form = choice
            liveDraft = nil
            page = .slides
            return state()
        }
        store.registerNativeTool(name: "show_media_browser", description: "Show or hide the media browser next to the operator's slides.",
                                 inputs: CommandField.structure([CommandField("visible", "boolean", "Open the media browser.")]), outputSchema: viewState) { [self] args in
            mediaOpen = args["visible"] as? Bool == true
            page = .slides
            if mediaOpen { open(destination == .edit ? .edit : .run) }
            return state()
        }
        store.registerNativeTool(name: "open_live_controls", description: "Prepare content for a display. The operator can review it before sending.",
                                 inputs: CommandField.structure([
                                    CommandField("channel", "string", "Live channel to prepare.", choices: channelNames),
                                    CommandField("output_id", "string", "Target display. Defaults to the selected display.", required: false)
                                 ]), outputSchema: viewState) { [self, weak store] args in
            guard let name = args["channel"] as? String, let channel = LiveChannel(rawValue: name) else { throw StudioError("Choose a live channel.") }
            guard let store else { throw StudioError("Open Screens to choose a display.") }
            if let id = args["output_id"] as? String {
                try store.perform("select_output", ["output_id": id])
            }
            open(.run)
            liveDraft = LiveComposerDraft(channel: channel, store: store)
            return state()
        }
    }
    private func registerLiveDraft(in store: StudioStore) {
        let fields = [
            CommandField("text", "string", "Audience message, stage direction, or overlay text.", required: false),
            CommandField("slide_id", "string", "Slide or announcement cue ID. Empty clears the choice.", required: false),
            CommandField("show_all_slides", "boolean", "In Announcements, choose from all service slides instead of just marked slides.", required: false),
            CommandField("media_id", "string", "Media asset ID or bundled theme:<name>. Empty clears the choice.", required: false),
            CommandField("image_id", "string", "Image overlay asset ID. Empty uses corner text.", required: false),
            CommandField("audio_id", "string", "Clip ID from list_audio_clips. Empty clears the choice.", required: false),
            CommandField("volume", "number", "Audio volume from 0 to 1.", required: false, min: 0, max: 1)
        ]
        let result = CommandField.structure(fields + [
            CommandField("channel", "string", "The open live composer.", choices: LiveChannel.allCases.map(\.rawValue)),
            CommandField("audio_picker_open", "boolean", "Whether the system audio file chooser is presented."),
            CommandField("ready", "boolean", "The draft is ready to send."),
            CommandField("available_slide_ids", "array", "Slides available in this composer in service order.", required: false, items: ["type": "string"]),
            CommandField("output_id", "string", "Display targeted by Send.", required: false)
        ])
        func snapshot(_ draft: LiveComposerDraft, store: StudioStore) -> JSONRecord {
            var result: JSONRecord = ["channel": draft.channel.rawValue, "audio_picker_open": audioPickerOpen, "ready": draft.sendAction(in: store) != nil]
            if let id = store.selectedOutput?.id { result["output_id"] = id }
            switch draft.channel {
            case .message, .stage: result["text"] = draft.text
            case .overlay: result["text"] = draft.text; result["image_id"] = draft.photoID
            case .slide, .announcement:
                result["slide_id"] = draft.slideID
                result["available_slide_ids"] = draft.presentations(in: store.service).flatMap { $0.slides.map(\.id) }
                if draft.channel == .announcement { result["show_all_slides"] = draft.showAllSlides }
            case .media: result["media_id"] = draft.mediaID
            case .audio: result["audio_id"] = draft.audioID; result["volume"] = draft.volume
            }
            return result
        }
        store.registerNativeTool(name: "set_live_audio_picker", description: "Open or dismiss the native audio file chooser for the live Audio composer. To import a known file directly, use import_audio_clip.",
                                 inputs: CommandField.structure([CommandField("open", "boolean", "Open the chooser.")]), outputSchema: result) { [self, weak store] args in
            guard let store, let liveDraft, liveDraft.channel == .audio else { throw StudioError("Open the Audio composer first.") }
            audioPickerOpen = args["open"] as? Bool == true
            return snapshot(liveDraft, store: store)
        }
        store.registerNativeTool(name: "get_live_draft", description: "Read the unsent content the operator is preparing after open_live_controls.",
                                 inputs: CommandField.structure([]), outputSchema: result, readOnly: true) { [self, weak store] _ in
            guard let store, let liveDraft else { throw StudioError("Open a channel with open_live_controls first.") }
            return snapshot(liveDraft, store: store)
        }
        store.registerNativeTool(name: "set_live_draft", description: "Edit the visible live composer without sending its content. Set only fields used by its channel.",
                                 inputs: CommandField.structure(fields), outputSchema: result) { [self, weak store] args in
            guard let store, var draft = liveDraft else { throw StudioError("Open a channel with open_live_controls first.") }
            try draft.update(args, store: store)
            liveDraft = draft
            return snapshot(draft, store: store)
        }
        store.registerNativeTool(name: "send_live_draft", description: "Send the prepared composer content to the currently selected display, as pressing Send would.",
                                 inputs: CommandField.structure([CommandField("output_id", "string", "Optional expected display ID. If the operator changed displays, Send fails without changing either output.", required: false)]),
                                 outputSchema: PresentationCommands.ack) { [self, weak store] args in
            guard let store, let action = liveDraft?.sendAction(in: store) else { throw StudioError("Prepare content for the selected display first.") }
            if let expected = args["output_id"] as? String, expected != store.selectedOutput?.id { throw StudioError("The selected display changed. Review the live draft before sending.") }
            try store.perform(action.name, action.args)
            return ["ok": true]
        }
        store.registerNativeTool(name: "send_live_draft_to_service", description: "Send the prepared content to all displays following the service, using their individual Looks.",
                                 inputs: CommandField.structure([]), outputSchema: PresentationCommands.ack) { [weak store, self] _ in
            guard let store, let action = liveDraft?.sendAction(in: store) else { throw StudioError("Prepare content first.") }
            var fields = action.args
            fields.removeValue(forKey: "output_id")
            let command: String
            switch action.name {
            case "show_media": command = "play_service_media"
            case "show_output_text": command = "show_service_text"
            case "show_output_overlay_image": command = "show_service_overlay_image"
            case "show_output_slide_channel": command = "show_service_slide_channel"
            case "play_output_audio": command = "play_service_audio"
            default: throw StudioError("This content needs a single display.")
            }
            try store.perform(command, fields)
            return ["ok": true]
        }
    }

}

private struct DeskCloseKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
extension EnvironmentValues {
    var deskClose: (() -> Void)? {
        get { self[DeskCloseKey.self] }
        set { self[DeskCloseKey.self] = newValue }
    }
}

/// The title row shared by every workspace that opens in the center of the window.
struct DeskHeading<Accessory: View>: View {
    let title: String
    let symbol: String
    var detail: String? = nil
    let done: () -> Void
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 12) {
            DeskSymbolTile(symbol: symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Desk.font(size: 20, weight: .semibold)).tracking(-0.3).lineLimit(1)
                if let detail { Text(detail).font(Desk.font(size: 12)).foregroundStyle(Desk.secondary).lineLimit(2) }
            }
            Spacer(minLength: 8)
            accessory()
            Button("Done", action: done).buttonStyle(DeskControl(floating: true))
        }.padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 12)
    }
}

extension DeskHeading where Accessory == EmptyView {
    init(title: String, symbol: String, detail: String? = nil, done: @escaping () -> Void) {
        self.init(title: title, symbol: symbol, detail: detail, done: done) { EmptyView() }
    }
}

/// A centered, scrolling column for a workspace's settings.
struct DeskPageColumn<Content: View>: View {
    var maxWidth: CGFloat = 720
    var spacing: CGFloat = 18
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing, content: content)
                .frame(maxWidth: maxWidth, alignment: .leading)
                .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
        }
    }
}

/// A titled group inside a workspace page.
struct DeskSection<Content: View, Trailing: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Desk.font(size: 13, weight: .semibold))
                    if let detail { Text(detail).font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary) }
                }
                Spacer(minLength: 8)
                trailing()
            }
            content()
        }
    }
}

extension DeskSection where Trailing == EmptyView {
    init(title: String, detail: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, detail: detail, trailing: { EmptyView() }, content: content)
    }
}
