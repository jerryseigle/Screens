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
            EditorSlideCommands(store: store)
            CommandGroup(after: .newItem) {
                Button(WorkspaceMenuAction.openFile.title) { WorkspaceMenuAction.openFile.perform(in: store) }
                    .keyboardShortcut("o")
                Button(WorkspaceMenuAction.exportFile.title) { WorkspaceMenuAction.exportFile.perform(in: store) }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
            }
            CommandMenu("Presentation") {
                Button("Run") { openView("run") }.keyboardShortcut("1", modifiers: [.command])
                Button("Edit") { openView("edit") }.keyboardShortcut("2", modifiers: [.command])
                Divider()
                Button("Bible") { openView("bible") }.keyboardShortcut("b", modifiers: [.command,.shift])
                Button("Media browser") { execute("show_media_browser", ["visible": !DeskNavigation.shared.mediaOpen]) }
                Button("Transitions…") { openView("transitions") }
                Button("Themes…") { execute("show_theme_browser", ["visible": true]) }
                Button("Connections…") { openView("connections") }
            }
            CommandMenu("Displays") {
                Button("Display setup…") { openView("displays") }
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
            CommandMenu("Live") {
                Button("Broadcast studio…") { openView("broadcast") }
                Divider()
                Button("Next slide") {
                    execute("step_workspace_playback", ["action": "next_slide"])
                }.keyboardShortcut(.rightArrow, modifiers: .option).disabled(store.selectedOutput == nil)
                Button("Clear selected display") {
                    if let output = store.selectedOutput { execute("clear_output",["output_id":output.id]) }
                }.disabled(store.selectedOutput?.hasContent != true)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo edit") { run("undo") }.keyboardShortcut("z").disabled(!store.canUndo)
                Button("Redo edit") { run("redo") }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!store.canRedo)
            }
        }
    }

    private func openView(_ name: String) { execute("open_workspace_view", ["view":name]) }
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
