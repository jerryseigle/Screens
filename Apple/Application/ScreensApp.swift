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
            CommandGroup(after: .sidebar) {
                Button("Show Mode") { execute("enter_show_mode", [:]) }.keyboardShortcut("m", modifiers: [.command, .shift])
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
            CommandMenu("Presentation") {
                Button("Run") { openView("run") }.keyboardShortcut("1", modifiers: [.command])
                Button("Edit") { openView("edit") }.keyboardShortcut("2", modifiers: [.command])
                Divider()
                Button("Bible") { openView("bible") }.keyboardShortcut("b", modifiers: [.command,.shift])
                Button("Media browser") { execute("show_media_browser", ["visible": !DeskNavigation.shared.mediaOpen]) }
                Button("Transitions…") { openView("transitions") }
                Button("Themes…") { execute("show_theme_browser", ["visible": true]) }
                Divider()
                Button("Song and Slide Tools…") { openView("song") }.keyboardShortcut("t", modifiers: [.command, .shift])
            }
            CommandMenu("Displays") {
                Button("Display looks…") { openView("looks") }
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
            // The Live menu is where an operator finds the keyboard shortcuts used during a service.
            CommandMenu("Live") {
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
                Menu("Go to Section") {
                    ForEach(Self.sectionKeys, id: \.name) { section in
                        Button(section.name) { execute("go_to_section", ["section": section.name]) }
                            .keyboardShortcut(section.key, modifiers: .control)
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
    private static let sectionKeys: [(name: String, key: KeyEquivalent)] = [
        ("Chorus", "c"), ("Verse", "v"), ("Bridge", "b"), ("Pre-Chorus", "p"), ("Tag", "t"), ("Ending", "e"), ("Intro", "i")
    ]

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
