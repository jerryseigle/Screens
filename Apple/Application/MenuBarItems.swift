import SwiftUI

// The items of each menu in the Mac's menu bar. The Mac's menu bar (ScreensApp.commands) and the iPad's ••• menu
// both show these same views, so the two always list the same things.

/// The top of the View menu: where the operator works, as the toolbar's modes do.
struct ViewMenuTopItems: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var router = OutputRouter.shared
    @ObservedObject private var keys = KeyMappings.shared

    var body: some View {
        Group {
            Button("Run") { openView("run") }.mappedShortcut("view.run")
            Button("Edit") { openView("edit") }.mappedShortcut("view.edit")
            Button("Bible") { openView("bible") }.mappedShortcut("view.bible")
            Button("Media Browser") { execute("show_media_browser", ["visible": !DeskNavigation.shared.mediaOpen]) }.mappedShortcut("view.media_browser")
            Button("Themes…") { execute("show_theme_browser", ["visible": true]) }.mappedShortcut("view.themes")
            Divider()
        }
    }

    private func openView(_ name: String) { execute("open_workspace_view", ["view": name]) }
    private func execute(_ name: String, _ args: JSONRecord) {
        do { try store.perform(name, args) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
    private func run(_ command: String) {
        do { _ = try store.perform(command) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}

/// The rest of the View menu: the sidebar, the song tools, Show Mode and Customize Toolbar.
struct ViewMenuBottomItems: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var router = OutputRouter.shared
    @ObservedObject private var keys = KeyMappings.shared

    var body: some View {
        Group {
            SidebarMenuButton(execute: execute)
            Divider()
            SongToolMenuToggles(execute: execute)
            Divider()
            Button("Show Mode") { execute("enter_show_mode", [:]) }.mappedShortcut("view.show_mode")
            Divider()
            Button("Customize Toolbar…") { execute("show_toolbar_customization", ["visible": true]) }.mappedShortcut("view.customize_toolbar")
        }
    }

    private func openView(_ name: String) { execute("open_workspace_view", ["view": name]) }
    private func execute(_ name: String, _ args: JSONRecord) {
        do { try store.perform(name, args) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
    private func run(_ command: String) {
        do { _ = try store.perform(command) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}

/// Screens' items in the File menu.
struct FileMenuItems: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var router = OutputRouter.shared
    @ObservedObject private var keys = KeyMappings.shared

    var body: some View {
        Group {
            Button(WorkspaceMenuAction.openFile.title) { execute("choose_service_file", [:]) }
                .mappedShortcut("file.open_service")
            Button(WorkspaceMenuAction.exportFile.title) { execute("export_service_file", [:]) }
                .mappedShortcut("file.export_service")
            Divider()
            Button("Import Lyrics…") { openView("lyrics") }.mappedShortcut("file.import_lyrics")
            Divider()
            OpenWorkspaceMenu(execute: execute)
        }
    }

    private func openView(_ name: String) { execute("open_workspace_view", ["view": name]) }
    private func execute(_ name: String, _ args: JSONRecord) {
        do { try store.perform(name, args) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
    private func run(_ command: String) {
        do { _ = try store.perform(command) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}

/// The Presentation menu: the shortcuts used during a service, then the tools for the presentation.
struct PresentationMenuItems: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var router = OutputRouter.shared
    @ObservedObject private var keys = KeyMappings.shared

    var body: some View {
        Group {
            Button("Next Slide") { execute("step_workspace_playback", ["action": "next_slide"]) }
                .mappedShortcut("presentation.next_slide")
            Button("Previous Slide") { execute("step_workspace_playback", ["action": "previous_slide"]) }
                .mappedShortcut("presentation.previous_slide")
            Divider()
            Button("Next Item") { execute("step_workspace_playback", ["action": "next_item"]) }
                .mappedShortcut("presentation.next_item")
            Button("Previous Item") { execute("step_workspace_playback", ["action": "previous_item"]) }
                .mappedShortcut("presentation.previous_item")
            Divider()
            // Saved sections with a key, set in Settings › Sections & Labels, such as Control-C for Chorus. A
            // letter pressed alone answers only in Run (SlideHotKeys), so the menu names it rather than taking it.
            Menu("Go to Section") {
                ForEach(store.showSetup.sectionsAndLabels.sections.filter { $0.hotKey?.count == 1 }) { section in
                    Button(section.pressedAlone ? "\(section.name)  (\(section.keyName ?? "") in Run)" : section.name) {
                        execute("go_to_section", ["section": section.name])
                    }
                    .keyboardShortcut(section.pressedAlone ? nil : KeyboardShortcut(KeyEquivalent(section.hotKey?.first ?? " "), modifiers: .control))
                }
            }
            Divider()
            Button("Clear All") { execute("clear_every_display", [:]) }.mappedShortcut("presentation.clear_all")
            Button("Clear Slides") { execute("clear_every_display", ["channels": ["slide"]]) }.mappedShortcut("presentation.clear_slides")
            Button("Clear Media") { execute("clear_every_display", ["channels": ["media"]]) }.mappedShortcut("presentation.clear_media")
            Button("Clear Overlays") { execute("clear_every_display", ["channels": ["overlay"]]) }.mappedShortcut("presentation.clear_overlays")
            Button("Clear Messages") { execute("clear_every_display", ["channels": ["message"]]) }.mappedShortcut("presentation.clear_messages")
            Button("Clear to Logo") { execute("clear_to_logo", [:]) }.mappedShortcut("presentation.clear_to_logo")
            Divider()
            Button("Clear Selected Display") {
                if let output = store.selectedOutput { execute("clear_output", ["output_id": output.id]) }
            }.mappedShortcut("presentation.clear_selected_display").disabled(store.selectedOutput?.hasContent != true)
            Divider()
            if DirectorSetup.isOnScreen {
                Toggle("Director", isOn: Binding(get: { store.showSetup.director.enabled }, set: { execute("set_director", ["enabled": $0]) })).mappedShortcut("presentation.director")
                Toggle("Hold Director", isOn: Binding(get: { Director.shared.holding }, set: { execute("hold_director", ["on": $0]) })).mappedShortcut("presentation.hold_director")
                    .disabled(!store.showSetup.director.enabled)
            }
            Button("Find Scripture") { execute("find_scripture", [:]) }.mappedShortcut("presentation.find_scripture")
            Divider()
            Button("Transitions…") { openView("transitions") }.mappedShortcut("presentation.transitions")
            Button("Song and Slide Tools…") { openView("song") }.mappedShortcut("presentation.song_tools")
        }
    }

    private func openView(_ name: String) { execute("open_workspace_view", ["view": name]) }
    private func execute(_ name: String, _ args: JSONRecord) {
        do { try store.perform(name, args) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
    private func run(_ command: String) {
        do { _ = try store.perform(command) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}

/// The Displays menu.
struct DisplaysMenuItems: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var router = OutputRouter.shared
    @ObservedObject private var keys = KeyMappings.shared

    var body: some View {
        Group {
            Button("Edit Looks…") { openView("looks") }.mappedShortcut("displays.edit_looks")
            Button("Stage Layouts…") { execute("open_stage_designer", [:]) }
                .mappedShortcut("displays.stage_layouts")
            Toggle("Audience Screens", isOn: Binding(get: { !AudienceSwitch.shared.showing(store, router).isEmpty },
                                                    set: { execute("set_audience_screens", ["on": $0]) }))
                .mappedShortcut("displays.audience")
            Button("Identify Displays") { execute("identify_displays", [:]) }
                .mappedShortcut("displays.identify")
            Divider()
            Menu("Target display") {
                ForEach(store.outputs) { output in
                    Button(output.name) { execute("select_output", ["output_id":output.id]) }
                }
            }
            Button("Preview selected display") {
                if let id = store.selectedOutput?.id { execute("open_output", ["output_id":id, "destination_id":"preview"]) }
            }.mappedShortcut("displays.preview_selected").disabled(store.selectedOutput == nil)
            Button("Close Physical Outputs") { execute("close_physical_outputs", [:]) }
                .mappedShortcut("displays.close_outputs")
                .disabled(!router.routes.values.contains(where: { $0 != "preview" }))
        }
    }

    private func openView(_ name: String) { execute("open_workspace_view", ["view": name]) }
    private func execute(_ name: String, _ args: JSONRecord) {
        do { try store.perform(name, args) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
    private func run(_ command: String) {
        do { _ = try store.perform(command) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}

/// Screens' items in the Help menu.
struct HelpMenuItems: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var router = OutputRouter.shared
    @ObservedObject private var keys = KeyMappings.shared

    var body: some View {
        Group {
            Button("Welcome to Screens") { execute("show_welcome", ["visible": true, "page": "welcome"]) }
            Button("What's New in Screens") { execute("show_whats_new", ["visible": true]) }
            Divider()
        }
    }

    private func openView(_ name: String) { execute("open_workspace_view", ["view": name]) }
    private func execute(_ name: String, _ args: JSONRecord) {
        do { try store.perform(name, args) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
    private func run(_ command: String) {
        do { _ = try store.perform(command) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}

/// Undo and Redo at the top of the Edit menu.
struct UndoRedoMenuItems: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var router = OutputRouter.shared
    @ObservedObject private var keys = KeyMappings.shared

    var body: some View {
        Group {
            Button("Undo edit") { run("undo") }.mappedShortcut("edit.undo").disabled(!store.canUndo)
            Button("Redo edit") { run("redo") }.mappedShortcut("edit.redo").disabled(!store.canRedo)
        }
    }

    private func openView(_ name: String) { execute("open_workspace_view", ["view": name]) }
    private func execute(_ name: String, _ args: JSONRecord) {
        do { try store.perform(name, args) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
    private func run(_ command: String) {
        do { _ = try store.perform(command) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}
