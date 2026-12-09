import SwiftUI

#if os(macOS)
import AppKit

@main
struct ScreensApp: App {
    @StateObject private var store = ScreensSession.store
    @ObservedObject private var router = OutputRouter.shared

    init() {
        // The crash guardian is the same program started with --output-guardian; it never shows the app.
        OutputGuardian.runIfRequested()
        BundleMigration.run()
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
                .onOpenURL { ServiceFiles.shared.prepare($0) }
        }
        .defaultSize(width: 1400, height: 880)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About \(AboutScreens.name)") { execute("show_about_window", ["visible": true]) }
            }
            // View holds where the operator works, as the toolbar's modes do, then the window's panels.
            CommandGroup(before: .sidebar) {
                Button("Run") { openView("run") }.keyboardShortcut("1", modifiers: [.command])
                Button("Edit") { openView("edit") }.keyboardShortcut("2", modifiers: [.command])
                Button("Bible") { openView("bible") }.keyboardShortcut("b", modifiers: [.command,.shift])
                Button("Media Browser") { execute("show_media_browser", ["visible": !DeskNavigation.shared.mediaOpen]) }
                Button("Themes…") { execute("show_theme_browser", ["visible": true]) }
                Divider()
            }
            CommandGroup(after: .sidebar) {
                SidebarMenuButton(execute: execute)
                Divider()
                SongToolMenuToggles(execute: execute)
                Divider()
                Button("Show Mode") { execute("enter_show_mode", [:]) }.keyboardShortcut("m", modifiers: [.command, .shift])
                Divider()
                Button("Customize Toolbar…") { execute("show_toolbar_customization", ["visible": true]) }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { execute("open_settings", [:]) }.keyboardShortcut(",")
            }
            EditorSlideCommands(store: store)
            CommandGroup(after: .newItem) {
                Button(WorkspaceMenuAction.openFile.title) { WorkspaceMenuAction.openFile.perform(in: store) }
                    .keyboardShortcut("o")
                Button(WorkspaceMenuAction.exportFile.title) { WorkspaceMenuAction.exportFile.perform(in: store) }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Divider()
                Button("Import Lyrics…") { openView("lyrics") }
                Divider()
                OpenWorkspaceMenu(execute: execute)
            }
            // The Presentation menu is where an operator finds the keyboard shortcuts used during a service, then
            // the tools that act on the presentation itself.
            CommandMenu("Presentation") {
                Button("Next Slide") { execute("step_workspace_playback", ["action": "next_slide"]) }
                    .keyboardShortcut(.rightArrow, modifiers: .option)
                Button("Previous Slide") { execute("step_workspace_playback", ["action": "previous_slide"]) }
                    .keyboardShortcut(.leftArrow, modifiers: .option)
                Divider()
                Button("Next Item") { execute("step_workspace_playback", ["action": "next_item"]) }
                    .keyboardShortcut(.downArrow, modifiers: .command)
                Button("Previous Item") { execute("step_workspace_playback", ["action": "previous_item"]) }
                    .keyboardShortcut(.upArrow, modifiers: .command)
                Divider()
                // Saved sections with a shortcut, set in Settings › Sections & Labels, such as Control-C for Chorus.
                Menu("Go to Section") {
                    ForEach(store.showSetup.sectionsAndLabels.sections.filter { $0.hotKey?.count == 1 }) { section in
                        Button(section.name) { execute("go_to_section", ["section": section.name]) }
                            .keyboardShortcut(KeyEquivalent(section.hotKey?.first ?? " "), modifiers: .control)
                    }
                }
                Divider()
                Button("Clear All") { execute("clear_every_display", [:]) }.keyboardShortcut(Self.functionKey(1), modifiers: [])
                Button("Clear Slides") { execute("clear_every_display", ["channels": ["slide"]]) }.keyboardShortcut(Self.functionKey(2), modifiers: [])
                Button("Clear Media") { execute("clear_every_display", ["channels": ["media"]]) }.keyboardShortcut(Self.functionKey(3), modifiers: [])
                Button("Clear Overlays") { execute("clear_every_display", ["channels": ["overlay"]]) }.keyboardShortcut(Self.functionKey(4), modifiers: [])
                Button("Clear Messages") { execute("clear_every_display", ["channels": ["message"]]) }.keyboardShortcut(Self.functionKey(5), modifiers: [])
                Button("Clear to Logo") { execute("clear_to_logo", [:]) }.keyboardShortcut(Self.functionKey(6), modifiers: [])
                Divider()
                Button("Clear Selected Display") {
                    if let output = store.selectedOutput { execute("clear_output", ["output_id": output.id]) }
                }.disabled(store.selectedOutput?.hasContent != true)
                Divider()
                Button("Transitions…") { openView("transitions") }
                Button("Song and Slide Tools…") { openView("song") }.keyboardShortcut("t", modifiers: [.command, .shift])
            }
            CommandMenu("Displays") {
                Button("Edit Looks…") { openView("looks") }
                Button("Stage Layouts…") { execute("open_stage_designer", [:]) }
                    .keyboardShortcut("l", modifiers: [.command, .option])
                Button("Identify Displays") { execute("identify_displays", [:]) }
                    .keyboardShortcut("i", modifiers: [.command, .option])
                Divider()
                Menu("Target display") {
                    ForEach(store.outputs) { output in
                        Button(output.name) { execute("select_output", ["output_id":output.id]) }
                    }
                }
                Button("Preview selected display") {
                    if let id = store.selectedOutput?.id { execute("open_output", ["output_id":id, "destination_id":"preview"]) }
                }.disabled(store.selectedOutput == nil)
                Button("Close Physical Outputs") { execute("close_physical_outputs", [:]) }
                    .keyboardShortcut("d", modifiers: [.command, .control, .shift])
                    .disabled(!router.routes.values.contains(where: { $0 != "preview" }))
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo edit") { run("undo") }.keyboardShortcut("z").disabled(!store.canUndo)
                Button("Redo edit") { run("redo") }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!store.canRedo)
            }
        }

        // Everything set up once or rarely, in the style of System Settings.
        Window("Settings", id: "settings") {
            SettingsWindowView(store: store)
        }
        .defaultSize(width: 940, height: 680)
        .windowToolbarStyle(.unified)
    }

    private func openView(_ name: String) { execute("open_workspace_view", ["view":name]) }

    /// Song sections an operator calls from the keyboard: Control and the section's first letter.
    /// F1, F2 and so on, which an operator can press from anywhere.
    private static func functionKey(_ number: Int) -> KeyEquivalent {
        KeyEquivalent(Character(UnicodeScalar(0xF703 + number)!))
    }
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

    var body: some View {
        Toggle("Arrangements", isOn: Binding(get: { layout.showsArrangements }, set: { execute("set_slide_view", ["arrangements": $0]) }))
            .keyboardShortcut("a", modifiers: [.command, .shift])
        Toggle("Timeline", isOn: Binding(get: { layout.showsTimeline }, set: { execute("set_slide_view", ["timeline": $0]) }))
            .keyboardShortcut("t", modifiers: [.command, .option])
        Toggle("Flow Editor", isOn: Binding(get: { layout.showsFlowEditor }, set: { execute("set_slide_view", ["flow_editor": $0]) }))
            .keyboardShortcut("f", modifiers: [.command, .shift])
    }
}

private struct SidebarMenuButton: View {
    let execute: (String, JSONRecord) -> Void
    @ObservedObject private var navigation = DeskNavigation.shared

    var body: some View {
        let open = navigation.serviceSidebarOpen(in: OperatorInterface.activeLayout)
        Button(open ? "Hide Sidebar" : "Show Sidebar") { execute("show_service_sidebar", ["visible": !open]) }
            .keyboardShortcut("s", modifiers: [.command, .control])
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
