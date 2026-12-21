import SwiftUI

#if os(macOS)
import AppKit

@main
struct ScreensApp: App {
    /// First, because the properties below read preferences as they are made.
    private let prepared: Void = {
        // The crash guardian is the same program started with --output-guardian; it never shows the app.
        OutputGuardian.runIfRequested()
        BundleMigration.run()
    }()
    @StateObject private var store = ScreensSession.store
    @ObservedObject private var router = OutputRouter.shared
    /// The menus' keys follow Settings › Key Mappings.
    @ObservedObject private var keys = KeyMappings.shared

    init() {
        if CommandLine.arguments.contains("--list-commands") {
            do {
                let tools = ScreensSession.configured(StudioStore(storageURL: nil)).tools
                var json = try JSONSerialization.data(withJSONObject: tools, options: [.prettyPrinted, .sortedKeys])
                json.append(0x0A)
                try FileHandle.standardOutput.write(contentsOf: json)
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(EXIT_FAILURE)
            }
        }
    }

    var body: some Scene {
        Window("SCREENS", id: "operator") {
            OperatorRoot(store: store)
                .frame(minWidth: 760, minHeight: 500)
                .onOpenURL { if !CloudAccount.shared.finishSignIn($0) { ServiceFiles.shared.prepare($0) } }
        }
        .defaultSize(width: 1400, height: 880)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About \(AboutScreens.name)") { execute("show_about_window", ["visible": true]) }
            }
            // View holds where the operator works, as the toolbar's modes do, then the window's panels.
            CommandGroup(before: .sidebar) {
                Button("Run") { openView("run") }.mappedShortcut("view.run")
                Button("Edit") { openView("edit") }.mappedShortcut("view.edit")
                Button("Bible") { openView("bible") }.mappedShortcut("view.bible")
                Button("Media Browser") { execute("show_media_browser", ["visible": !DeskNavigation.shared.mediaOpen]) }.mappedShortcut("view.media_browser")
                Button("Themes…") { execute("show_theme_browser", ["visible": true]) }.mappedShortcut("view.themes")
                Divider()
            }
            CommandGroup(after: .sidebar) {
                SidebarMenuButton(execute: execute)
                Divider()
                SongToolMenuToggles(execute: execute)
                Divider()
                Button("Show Mode") { execute("enter_show_mode", [:]) }.mappedShortcut("view.show_mode")
                Divider()
                Button("Customize Toolbar…") { execute("show_toolbar_customization", ["visible": true]) }.mappedShortcut("view.customize_toolbar")
            }
            CommandGroup(replacing: .appTermination) {
                // macOS keeps Command-Q for quitting, so it isn't in Key Mappings.
                Button("Quit ChurchPolished Screens") { execute("quit_screens", [:]) }.keyboardShortcut("q")
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { execute("open_settings", [:]) }.mappedShortcut("screens.settings")
            }
            EditorSlideCommands(store: store)
            CommandGroup(after: .newItem) {
                Button(WorkspaceMenuAction.openFile.title) { WorkspaceMenuAction.openFile.perform(in: store) }
                    .mappedShortcut("file.open_service")
                Button(WorkspaceMenuAction.exportFile.title) { WorkspaceMenuAction.exportFile.perform(in: store) }
                    .mappedShortcut("file.export_service")
                Divider()
                Button("Import Lyrics…") { openView("lyrics") }.mappedShortcut("file.import_lyrics")
                Divider()
                OpenWorkspaceMenu(execute: execute)
            }
            // The Presentation menu is where an operator finds the keyboard shortcuts used during a service, then
            // the tools that act on the presentation itself.
            CommandMenu("Presentation") {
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
                Button("Transitions…") { openView("transitions") }.mappedShortcut("presentation.transitions")
                Button("Song and Slide Tools…") { openView("song") }.mappedShortcut("presentation.song_tools")
            }
            CommandMenu("Displays") {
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
            CommandGroup(before: .help) {
                Button("Welcome to Screens") { execute("show_welcome", ["visible": true, "page": "welcome"]) }
                Divider()
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo edit") { run("undo") }.mappedShortcut("edit.undo").disabled(!store.canUndo)
                Button("Redo edit") { run("redo") }.mappedShortcut("edit.redo").disabled(!store.canRedo)
            }
        }

        // Everything set up once or rarely, in the style of System Settings.
        Window("Settings", id: "settings") {
            SettingsWindowView(store: store)
        }
        .defaultSize(width: 940, height: 680)
        .windowToolbarStyle(.unified)

        // The stream's chat beside the slides, opened from the Live page.
        Window("Stream Chat", id: "stream-chat") {
            StreamChatWindow(store: store)
        }
        .defaultSize(width: 380, height: 620)
    }

    private func openView(_ name: String) { execute("open_workspace_view", ["view":name]) }

    private func execute(_ name: String, _ args: JSONRecord) {
        do { try store.perform(name, args) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }

    private func run(_ command: String) {
        do { _ = try store.perform(command) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}

/// View › Show Sidebar or Hide Sidebar, with the standard Mac shortcut. The toolbar has no sidebar button, so this
/// is how the operator brings a closed sidebar back.
/// View › Arrangements, Timeline and Flow Editor: the same switches as the buttons in a presentation's heading.
private struct SongToolMenuToggles: View {
    let execute: (String, JSONRecord) -> Void
    @ObservedObject private var layout = SlideViewSettings.shared
    @ObservedObject private var keys = KeyMappings.shared

    var body: some View {
        Toggle("Arrangements", isOn: Binding(get: { layout.showsArrangements }, set: { execute("set_slide_view", ["arrangements": $0]) }))
            .mappedShortcut("view.arrangements")
        Toggle("Timeline", isOn: Binding(get: { layout.showsTimeline }, set: { execute("set_slide_view", ["timeline": $0]) }))
            .mappedShortcut("view.timeline")
        Toggle("Flow Editor", isOn: Binding(get: { layout.showsFlowEditor }, set: { execute("set_slide_view", ["flow_editor": $0]) }))
            .mappedShortcut("view.flow_editor")
    }
}

private struct SidebarMenuButton: View {
    let execute: (String, JSONRecord) -> Void
    @ObservedObject private var navigation = DeskNavigation.shared
    @ObservedObject private var keys = KeyMappings.shared

    var body: some View {
        let open = navigation.serviceSidebarOpen(in: OperatorInterface.activeLayout)
        Button(open ? "Hide Sidebar" : "Show Sidebar") { execute("show_service_sidebar", ["visible": !open]) }
            .mappedShortcut("view.sidebar")
    }
}
#else
import UIKit

@main
final class ScreensApp: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let external = session.role == .windowExternalDisplayNonInteractive
        let configuration = UISceneConfiguration(name: external ? "Audience" : "Operator", sessionRole: session.role)
        configuration.sceneClass = UIWindowScene.self
        configuration.delegateClass = external ? AudienceSceneDelegate.self : OperatorSceneDelegate.self
        return configuration
    }
}

final class OperatorSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = UIHostingController(rootView: OperatorRoot(store: ScreensSession.store))
        self.window = window
        window.makeKeyAndVisible()
        if let url = options.urlContexts.first?.url { ServiceFiles.shared.prepare(url) }
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        if let url = contexts.first?.url { ServiceFiles.shared.prepare(url) }
    }
}

final class AudienceSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        self.window = window
        OutputRouter.shared.attach(window, sessionID: session.persistentIdentifier, store: ScreensSession.store)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        OutputRouter.shared.detach(sessionID: scene.session.persistentIdentifier)
        window = nil
    }
}
#endif
