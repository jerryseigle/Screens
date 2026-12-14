import SwiftUI

enum DeskDestination: String, CaseIterable {
    case run, edit, bible, transitions, connections, broadcast, displays, looks, themes, lyrics, assistant, appearance
    /// Show mode, the controls for MIDI and the network, Sync, the library, and a song's tools.
    case show, control, band, library, song
}

enum OperatorClock {
    static func text(at date: Date) -> String {
        date.formatted(date: .omitted, time: .standard)
    }
}

enum WorkspaceLayout: String, CaseIterable {
    case compact, medium, wide

    init(size: CGSize) {
        if size.height <= 440 || size.width < 640 { self = .compact }
        else if size.width < 970 { self = .medium }
        else { self = .wide }
    }
}

private struct WorkspaceLayoutKey: EnvironmentKey { static let defaultValue = WorkspaceLayout.wide }
extension EnvironmentValues {
    var deskLayout: WorkspaceLayout {
        get { self[WorkspaceLayoutKey.self] }
        set { self[WorkspaceLayoutKey.self] = newValue }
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
    /// Whether the operator closed the service sidebar of a wide window, with View › Hide Sidebar or by
    /// dragging it shut. Remembered between launches.
    @Published private(set) var sidebarHidden = ScreensPreferences.current.bool(forKey: "studio.workspace.sidebar_hidden")
    @Published private(set) var page = DeskPage.slides
    @Published private(set) var library = false
    @Published private(set) var serviceForm: ServiceDeskForm?
    @Published private(set) var libraryScope = "services"
    @Published private(set) var libraryQuery = ""
    /// The Themes pop-up beside Run, Edit, Bible and Media.
    @Published private(set) var themeBrowserOpen = false
    @Published private(set) var themeBrowserGalleryID: String?
    @Published private(set) var themeBrowserScope = ThemeApplyScope.slide
    @Published private var lastAppliedTheme: (name: String, slideID: String?, itemID: String?)?
    /// Whether the Display panel stays beside the slide editor and theme editor. Hidden by default, like
    /// ProPresenter's editor, so the canvas has the room. The live strip still shows what each display is showing.
    @Published private(set) var editorDisplaysVisible = ScreensPreferences.current.bool(forKey: "studio.workspace.editor_displays_visible")

    /// While the operator edits slides or themes, the editor bar takes the live strip's place.
    var showsEditorBar: Bool {
        [.edit, .themes].contains(destination) && form == nil && composer == nil
    }

    func showsTopBar(in layout: WorkspaceLayout) -> Bool { layout != .compact || page == .slides }

    /// The Display panel steps aside while the operator edits slides or themes.
    var hidesDisplaysForEditing: Bool {
        !editorDisplaysVisible && [.edit, .themes].contains(destination) && form == nil && composer == nil
    }

    func showsService(in layout: WorkspaceLayout) -> Bool {
        switch layout {
        case .wide: !sidebarHidden && (destination != .themes || form != nil)
        case .medium: serviceOnly
        case .compact: page == .service
        }
    }

    func showsDisplays(in layout: WorkspaceLayout) -> Bool {
        switch layout {
        case .wide: !hidesDisplaysForEditing && destination != .show
        case .medium: !serviceOnly && !hidesDisplaysForEditing && destination != .show
        case .compact: page == .displays
        }
    }

    /// Whether View › Show Sidebar and View › Hide Sidebar treat the service sidebar as open. A medium-width window
    /// shows it in place of the Display panel; a wide window keeps it open unless the operator closes it.
    func serviceSidebarOpen(in layout: WorkspaceLayout?) -> Bool {
        layout == .medium ? serviceOnly : !sidebarHidden
    }

    private func setSidebarHidden(_ hidden: Bool) {
        guard sidebarHidden != hidden else { return }
        sidebarHidden = hidden
        ScreensPreferences.current.set(hidden, forKey: "studio.workspace.sidebar_hidden")
    }

    var showsMediaInCenter: Bool {
        mediaOpen && [.run, .edit].contains(destination) && form == nil && composer == nil
    }

    func themeBrowserTarget(_ scope: ThemeApplyScope, in store: StudioStore) -> (fields: JSONRecord, name: String)? {
        switch scope {
        case .slide: store.selectedSlide.map { (["slide_id": $0.id], $0.label) }
        case .presentation: store.selectedItem.flatMap { $0.slides.isEmpty ? nil : (["item_id": $0.id], $0.title) }
        }
    }

    func themeBrowserNotice(in store: StudioStore) -> String? {
        guard let applied = lastAppliedTheme, applied.slideID == store.selectedSlide?.id,
              applied.itemID == store.selectedItem?.id else { return nil }
        return "Applied " + applied.name
    }

    func themeBrowserStatus(in store: StudioStore) -> String {
        themeBrowserNotice(in: store) ?? themeBrowserTarget(themeBrowserScope, in: store)?.name
            ?? (themeBrowserScope == .slide ? "Select a slide first" : "Select a presentation first")
    }

    func open(_ destination: DeskDestination, lookOutputID: String? = nil) {
        TransitionWorkspace.shared.close()
        displayThemeChooser.dismiss()
        form = nil
        OperatorFormDrafts.shared.cancel(.workspace)
        liveDraft = nil
        audioPickerOpen = false
        themeBrowserOpen = false
        lastAppliedTheme = nil
        serviceOnly = false
        page = .slides
        self.lookOutputID = lookOutputID
        self.destination = destination
    }

    func register(in store: StudioStore, currentLayout: @escaping @MainActor () -> WorkspaceLayout? = { OperatorInterface.activeLayout }) {
        registerLiveDraft(in: store)
        OperatorFormDrafts.shared.register(in: store)
        OperatorRemoval.shared.register(in: store)
        ServiceBrowserState.shared.register(in: store)
        displayThemeChooser.register(in: store, navigation: self)
        let places = DeskDestination.allCases.map(\.rawValue)
        let fields = [
            CommandField("view", "string", "Operator workspace. band opens the Sync page (slides that keep in step with the music).", choices: places),
            CommandField("look_output_id", "string", "In the Looks workspace, show settings for this output only. Omit to show all displays.", required: false)
        ]
        let channelNames = LiveChannel.allCases.map(\.rawValue)
        let panels = DeskPage.allCases.map(\.rawValue)
        let scopes = ["services", "presentations"]
        let tabs = ["service", "library"]
        let themeScopes = ThemeApplyScope.allCases.map(\.rawValue)
        let viewState = CommandField.structure(fields + [
            CommandField("clock", "string", "Operator clock in the device's local time and preferred format, including seconds."),
            CommandField("theme_chooser_output_id", "string", "Display currently browsing theme previews.", required: false),
            CommandField("expanded_look_theme_outputs", "array", "Displays with the Themes by content section expanded in Looks.", items: ["type": "string"]),
            CommandField("panel", "string", "Page on compact devices.", choices: panels),
            CommandField("layout", "string", "Layout currently displayed by the operator window. Omitted before the workspace appears.", required: false, choices: WorkspaceLayout.allCases.map(\.rawValue)),
            CommandField("visible_panels", "array", "Panels actually visible at the current window size: service, slides (center workspace), displays and media. Omitted before the workspace appears.", required: false, items: ["type": "string", "enum": panels + ["media"]]),
            CommandField("service_sidebar_visible", "boolean", "Whether the service sidebar is open. A wide window keeps it open unless the operator closes it with View › Hide Sidebar or show_service_sidebar; a medium-width window shows it in place of the Display panel."),
            CommandField("service_sidebar_width", "number", "Width of the open service sidebar in points, in a wide Mac window. Dragging its edge or set_service_sidebar_width changes it. Omitted when no sidebar is showing.", required: false),
            CommandField("sidebar_tab", "string", "Service sidebar tab.", choices: tabs),
            CommandField("library_scope", "string", "Library search scope.", choices: scopes),
            CommandField("library_query", "string", "Library search text."),
            CommandField("sidebar_form", "string", "Current service sidebar form.", required: false),
            CommandField("media_open", "boolean", "The operator has opened the media browser."),
            CommandField("theme_browser_open", "boolean", "The Themes pop-up is showing."),
            CommandField("theme_browser_gallery_id", "string", "Gallery whose layouts the Themes pop-up shows. Omitted while it lists the galleries.", required: false),
            CommandField("theme_browser_scope", "string", "What a layout chosen in the Themes pop-up formats: the selected slide or every slide of the selected presentation.", choices: themeScopes),
            CommandField("theme_browser_status", "string", "The text shown in the open Themes footer.", required: false),
            CommandField("theme_browser_target_id", "string", "The selected slide or presentation the open Themes browser will format, if available.", required: false),
            CommandField("channel", "string", "Live channel being prepared.", required: false, choices: channelNames),
            CommandField("form", "string", "Active editing form.", required: false),
            CommandField("top_bar", "string", "The bar under the toolbar: live shows the display, its layers and Clear All (on Mac these sit in the toolbar itself, so the live bar is empty); editor shows the slide or theme editor's tools with a live pill and Clear All for the selected display.", choices: ["live", "editor"]),
            CommandField("top_bar_visible", "boolean", "Whether the operator can see this bar on the current page. Omitted before a window appears.", required: false),
            CommandField("editor_display_panel_visible", "boolean", "Whether the Display panel is visible while editing. On compact devices this reflects the current page; on larger windows it reports the saved editor preference. Check visible_panels for the current window.")
        ])
        let state = { [self, weak store] () -> JSONRecord in
            let outputs = Set(store?.ownOutputs.map(\.id) ?? [])
            var result: JSONRecord = ["view": destination.rawValue, "media_open": mediaOpen, "clock": OperatorClock.text(at: .now),
                                      "expanded_look_theme_outputs": expandedLookThemeOutputs.intersection(outputs).sorted(),
                                      "panel": page.rawValue, "service_sidebar_visible": serviceSidebarOpen(in: currentLayout()),
                                      "sidebar_tab": library ? "library" : "service",
                                      "library_scope": libraryScope, "library_query": libraryQuery]
            result["editor_display_panel_visible"] = currentLayout() == .compact ? page == .displays : editorDisplaysVisible
            result["top_bar"] = showsEditorBar ? "editor" : "live"
            #if os(macOS)
            if let width = ServiceSidebarWidth.current() { result["service_sidebar_width"] = width }
            #endif
            result["theme_browser_open"] = themeBrowserOpen
            result["theme_browser_scope"] = themeBrowserScope.rawValue
            if themeBrowserOpen, let store {
                result["theme_browser_status"] = themeBrowserStatus(in: store)
                let target = themeBrowserTarget(themeBrowserScope, in: store)
                result["theme_browser_target_id"] = target?.fields[themeBrowserScope == .slide ? "slide_id" : "item_id"]
            }
            if let layout = currentLayout() {
                result["top_bar_visible"] = showsTopBar(in: layout)
                var visible: [String] = []
                if showsService(in: layout) { visible.append("service") }
                if layout != .compact || page == .slides {
                    visible.append("slides")
                    if showsMediaInCenter { visible.append("media") }
                }
                if showsDisplays(in: layout) { visible.append("displays") }
                result["layout"] = layout.rawValue
                result["visible_panels"] = visible
            }
            if let id = themeBrowserGalleryID, store?.presentationThemeGalleries.contains(where: { $0.id == id }) == true {
                result["theme_browser_gallery_id"] = id
            }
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
            guard let id = args["output_id"] as? String, store?.ownOutputs.contains(where: { $0.id == id }) == true else {
                throw StudioError("Choose a configured display.")
            }
            if args["expanded"] as? Bool == true { expandedLookThemeOutputs.insert(id) }
            else { expandedLookThemeOutputs.remove(id) }
            return state()
        }
        store.registerNativeTool(name: "show_theme_browser", description: "Show or hide the Themes pop-up beside Run, Edit, Bible and Media. It lists the galleries, then the layouts of the one chosen. Use apply_theme_browser_layout to format the selected slide or presentation as clicking a layout does.",
                                 inputs: CommandField.structure([
                                    CommandField("visible", "boolean", "Show the pop-up."),
                                    CommandField("gallery_id", "string", "Gallery whose layouts to show, from list_theme_galleries. An empty string returns to the list of galleries. Omit to stay on the current page.", required: false),
                                    CommandField("scope", "string", "What a chosen layout formats.", required: false, choices: themeScopes)
                                 ]), outputSchema: viewState) { [self, weak store] args in
            if let id = args["gallery_id"] as? String {
                guard id.isEmpty || store?.presentationThemeGalleries.contains(where: { $0.id == id }) == true else {
                    throw StudioError("Choose a gallery from the theme library.")
                }
                if themeBrowserGalleryID != (id.isEmpty ? nil : id) { lastAppliedTheme = nil }
                themeBrowserGalleryID = id.isEmpty ? nil : id
            }
            if let name = args["scope"] as? String {
                guard let scope = ThemeApplyScope(rawValue: name) else { throw StudioError("Choose the slide or the presentation.") }
                if themeBrowserScope != scope { lastAppliedTheme = nil }
                themeBrowserScope = scope
            }
            themeBrowserOpen = args["visible"] as? Bool == true
            if !themeBrowserOpen { lastAppliedTheme = nil }
            return state()
        }
        store.registerNativeTool(name: "apply_theme_browser_layout", description: "Apply a layout from the open Themes pop-up to its current target and update the visible confirmation. An explicit scope works like the tile’s Apply to This Slide or Apply to All Slides action.",
                                 inputs: CommandField.structure([
                                     CommandField("theme_id", "string", "Layout ID from list_presentation_themes."),
                                     CommandField("scope", "string", "Override the current browser scope for this action only.", required: false, choices: themeScopes)
                                 ]), outputSchema: viewState) { [self, weak store] args in
            guard themeBrowserOpen, let store else { throw StudioError("Open the Themes pop-up first.") }
            guard let id = args["theme_id"] as? String, let theme = store.presentationThemes.first(where: { $0.id == id }) else {
                throw StudioError("Choose an available theme layout.")
            }
            let scope = (args["scope"] as? String).flatMap(ThemeApplyScope.init(rawValue:)) ?? themeBrowserScope
            guard let target = themeBrowserTarget(scope, in: store) else { throw StudioError("Select a slide or presentation with slides first.") }
            var fields = target.fields
            fields["theme_id"] = id
            try store.perform("apply_presentation_theme", fields)
            lastAppliedTheme = (theme.name, store.selectedSlide?.id, store.selectedItem?.id)
            return state()
        }
        store.registerNativeTool(name: "open_workspace_view", description: "Open an operator workspace without changing audience playback. On Mac, the setup views (displays, appearance, control, band, library, connections, assistant) open their page in the Settings window. The themes view is the theme editor, which shows one gallery at a time. Choose it with open_theme_gallery and a layout with select_presentation_theme.",
                                 inputs: CommandField.structure(fields), outputSchema: viewState) { [self, weak store] args in
            guard let name = args["view"] as? String, let view = DeskDestination(rawValue: name) else { throw StudioError("Choose a workspace.") }
            if let store { try ShowWorkspace.shared.check(view, store: store) }
            let output = args["look_output_id"] as? String
            if let output {
                guard view == .looks, store?.ownOutputs.contains(where: { $0.id == output }) == true else {
                    throw StudioError("Choose the Looks workspace and an existing display.")
                }
            }
            if view == .themes, let store, store.selectedThemeGalleryID != store.editedThemeGalleryID {
                try store.perform("open_theme_gallery")
            }
            // Themes opens slide themes; stage layouts open with open_stage_designer.
            if view == .themes, let store, store.editedThemeGalleryID == ShowGalleries.stage.id, let first = store.presentationThemeGalleries.first {
                try store.perform("open_theme_gallery", ["gallery_id": first.id])
            }
            #if os(macOS)
            // Setup moved into the Settings window, so these open its page there.
            if let page = SettingsPage.page(for: view) {
                try store?.perform("open_settings", ["page": page.rawValue])
                return state()
            }
            #endif
            open(view, lookOutputID: output)
            return state()
        }
        store.registerNativeTool(name: "set_editor_display_panel", description: "Show or hide the Display panel while editing slides or themes. On a phone-sized window this switches between the editor and the Display page. Wider windows remember whether to keep the panel beside the editor.",
                                 inputs: CommandField.structure([CommandField("visible", "boolean", "Keep the Display panel beside the editors.")]),
                                 outputSchema: viewState) { [self] args in
            guard let visible = args["visible"] as? Bool else { throw StudioError("Choose whether the Display panel shows while editing.") }
            if currentLayout() == .compact {
                if showsEditorBar { page = visible ? .displays : .slides }
            } else {
                editorDisplaysVisible = visible
                ScreensPreferences.current.set(visible, forKey: "studio.workspace.editor_displays_visible")
                if currentLayout() == .medium && showsEditorBar && visible { serviceOnly = false }
            }
            return state()
        }
        store.registerNativeTool(name: "set_workspace_panel", description: "Choose the phone page or the service/display sidebar in a medium-width window. Wide windows show all three panels together.",
                                 inputs: CommandField.structure([CommandField("panel", "string", "Workspace panel.", choices: panels)]), outputSchema: viewState) { [self] args in
            guard let panel = DeskPage(rawValue: args["panel"] as? String ?? "") else { throw StudioError("Choose a panel.") }
            page = panel
            serviceOnly = panel == .service
            return state()
        }
        store.registerNativeTool(name: "show_service_sidebar", description: "Open or close the service sidebar, as View › Show Sidebar and View › Hide Sidebar do. A wide window remembers the choice; a medium-width window shows the sidebar in place of the Display panel.",
                                 inputs: CommandField.structure([CommandField("visible", "boolean", "Open the service sidebar.")]), outputSchema: viewState) { [self] args in
            guard let visible = args["visible"] as? Bool else { throw StudioError("Choose whether the service sidebar shows.") }
            if currentLayout() == .medium {
                page = visible ? .service : .displays
                serviceOnly = visible
            } else {
                setSidebarHidden(!visible)
            }
            return state()
        }
        #if os(macOS)
        store.registerNativeTool(name: "set_service_sidebar_width", description: "Resize the open service sidebar of a wide Mac window, as dragging its edge does. Its starting width follows the service width appearance setting.",
                                 inputs: CommandField.structure([CommandField("width", "number", "Width in points.", min: ServiceSidebarWidth.range.lowerBound, max: ServiceSidebarWidth.range.upperBound)]),
                                 outputSchema: viewState) { args in
            guard let width = (args["width"] as? NSNumber)?.doubleValue else { throw StudioError("Choose the sidebar's width in points.") }
            try ServiceSidebarWidth.set(width)
            return state()
        }
        #endif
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
            // Opening a tab or a form shows it, so a closed sidebar opens again.
            setSidebarHidden(false)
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
            setSidebarHidden(false)
            OperatorFormDrafts.shared.open(choice, store: store)
            serviceForm = choice
            return state()
        }
        store.registerNativeTool(name: "open_workspace_form", description: "Open a form in the center of the workspace. Use open_workspace_view to leave it. add_output and rename_output instead add a display, or open its name for typing, in Settings › Displays.",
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
            case "add_output":
                // A display is added and set up in Settings › Displays.
                try store.perform("new_display")
                return state()
            case "save_look_preset": choice = .saveLook
            case "rename_look_preset":
                guard let look = store.lookPresets.first(where: { $0.id == args["preset_id"] as? String }) else { throw StudioError("Choose a saved Look.") }
                choice = .renameLook(look)
            case "edit_item":
                guard let item = store.service.items.first(where: { $0.id == args["item_id"] as? String }) else { throw StudioError("Choose an existing service item.") }
                choice = .editItem(item)
            case "rename_output":
                guard let output = store.ownOutputs.first(where: { $0.id == args["output_id"] as? String }) else { throw StudioError("Choose an existing display.") }
                // A display is renamed in its row in Settings › Displays, so that opens with the name ready to type.
                try store.perform("open_workspace_view", ["view": DeskDestination.displays.rawValue])
                try store.perform("set_displays_page", ["renaming_output_id": output.id])
                return state()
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
    func setAudioImportIssue(_ issue: String?, for id: UUID) {
        guard liveDraft?.id == id, composer == .audio else { return }
        liveDraft?.audioImportIssue = issue
    }

    private func registerLiveDraft(in store: StudioStore) {
        let fields = [
            CommandField("text", "string", "Audience message, stage direction, or overlay text.", required: false),
            CommandField("slide_id", "string", "Slide or announcement cue ID. Empty clears the choice.", required: false),
            CommandField("show_all_slides", "boolean", "In Announcements, choose from all service slides instead of just marked slides.", required: false),
            CommandField("media_id", "string", "Media asset ID or bundled theme:<name>. Empty clears the choice.", required: false),
            CommandField("image_id", "string", "Image overlay asset ID. Empty uses corner text.", required: false),
            CommandField("audio_id", "string", "Clip ID from list_audio_clips. Empty clears the choice.", required: false),
            CommandField("video_input_id", "string", "Video input from get_inputs. Empty clears the choice.", required: false),
            CommandField("volume", "number", "Audio volume from 0 to 1.", required: false, min: 0, max: 1)
        ]
        let result = CommandField.structure(fields + [
            CommandField("channel", "string", "The open live composer.", choices: LiveChannel.allCases.map(\.rawValue)),
            CommandField("audio_picker_open", "boolean", "Whether the system audio file chooser is presented."),
            CommandField("ready", "boolean", "The draft is ready to send."),
            CommandField("following_output_ids", "array", "Displays targeted by Send to following displays.", items: ["type": "string"]),
            CommandField("can_send_to_following", "boolean", "Whether the operator can send this draft to the following displays."),
            CommandField("available_slide_ids", "array", "Slides available in this composer in service order.", required: false, items: ["type": "string"]),
            CommandField("available_items", "array", "Choices in the open media, image overlay or audio picker.", required: false, items: CommandField.structure([
                CommandField("id", "string", "Item ID accepted by this composer."), CommandField("name", "string", "Item name shown to the operator.")
            ])),
            CommandField("audio_import_issue", "string", "Most recent import error in this audio composer, or empty.", required: false),
            CommandField("output_id", "string", "Display targeted by Send.", required: false)
        ])
        func snapshot(_ draft: LiveComposerDraft, store: StudioStore) -> JSONRecord {
            let following = store.serviceFollowerIDs
            let ready = draft.sendAction(in: store) != nil
            var result: JSONRecord = ["channel": draft.channel.rawValue, "audio_picker_open": audioPickerOpen, "ready": ready,
                                      "following_output_ids": following, "can_send_to_following": ready && !following.isEmpty]
            if let id = store.selectedOutput?.id { result["output_id"] = id }
            switch draft.channel {
            case .message: result["text"] = draft.text
            case .overlay:
                result["text"] = draft.text
                result["image_id"] = draft.photoID
                result["available_items"] = store.service.media.filter { $0.mimeType.hasPrefix("image/") }.map { ["id": $0.id, "name": $0.name] }
            case .slide, .announcement:
                result["slide_id"] = draft.slideID
                result["available_slide_ids"] = draft.presentations(in: store.service).flatMap { $0.slides.map(\.id) }
                if draft.channel == .announcement { result["show_all_slides"] = draft.showAllSlides }
            case .media:
                result["media_id"] = draft.mediaID
                result["available_items"] = MediaLibraryItem.items(in: store.service).map { ["id": $0.id, "name": $0.name] }
            case .video:
                result["video_input_id"] = draft.videoInputID
                result["available_items"] = store.showSetup.inputs.videoInputs.map { ["id": $0.id, "name": $0.name] }
            case .audio:
                result["audio_id"] = draft.audioID
                result["volume"] = draft.volume
                result["audio_import_issue"] = draft.audioImportIssue ?? ""
                result["available_items"] = OutputAudio.shared.clips.map { ["id": $0.id, "name": $0.name] }
            }
            return result
        }
        store.registerNativeAsyncTool(name: "import_live_audio_clip", description: "Import an audio file and select it in the open Audio composer, as choosing or dropping a file there does. It is ready to send separately.",
                                      inputs: CommandField.structure(OutputAudio.importFields), outputSchema: result) { [self, weak store] args in
            guard let store, let id = liveDraft?.id, composer == .audio else { throw StudioError("Open the Audio composer first.") }
            do {
                let clip = try await store.performAsync("import_audio_clip", args)
                guard var draft = liveDraft, draft.id == id else { throw StudioError("The clip was imported, but the Audio composer changed before it could be selected.") }
                try draft.update(["audio_id": clip["audio_id"] as? String ?? ""], store: store)
                draft.audioImportIssue = nil
                liveDraft = draft
                return snapshot(draft, store: store)
            } catch {
                setAudioImportIssue(error.localizedDescription, for: id)
                throw error
            }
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
            case "show_video_input": command = "show_video_input"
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
    /// In the Settings window the window's own title names the page, so the heading steps aside.
    @Environment(\.inSettingsWindow) private var inSettings

    var body: some View {
        if !inSettings { heading }
    }

    private var heading: some View {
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
