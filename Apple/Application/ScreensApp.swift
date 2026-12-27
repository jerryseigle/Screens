import SwiftUI

#if os(macOS)
import AppKit
#endif

@main
struct ScreensApp: App {
    /// First, because the properties below read preferences as they are made.
    private let prepared: Void = {
        #if os(macOS)
        // The crash guardian is the same program started with --output-guardian; it never shows the app.
        OutputGuardian.runIfRequested()
        #endif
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
        operatorWindow
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About \(AboutScreens.name)") { execute("show_about_window", ["visible": true]) }
                #if os(macOS)
                Button("Check for Updates…") { execute("check_for_updates", [:]) }
                #endif
            }
            // View holds where the operator works, as the toolbar's modes do, then the window's panels.
            CommandGroup(before: .sidebar) { ViewMenuTopItems(store: store) }
            CommandGroup(after: .sidebar) { ViewMenuBottomItems(store: store) }
            #if os(macOS)
            CommandGroup(replacing: .appTermination) {
                // macOS keeps Command-Q for quitting, so it isn't in Key Mappings.
                Button("Quit ChurchPolished Screens") { execute("quit_screens", [:]) }.keyboardShortcut("q")
            }
            #endif
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { execute("open_settings", [:]) }.mappedShortcut("screens.settings")
            }
            EditorSlideCommands(store: store)
            CommandGroup(after: .newItem) { FileMenuItems(store: store) }
            // The Presentation menu is where an operator finds the keyboard shortcuts used during a service, then
            // the tools that act on the presentation itself.
            CommandMenu("Presentation") { PresentationMenuItems(store: store) }
            CommandMenu("Displays") { DisplaysMenuItems(store: store) }
            CommandGroup(after: .windowArrangement) { WindowMenuItems(store: store) }
            CommandGroup(before: .help) { HelpMenuItems(store: store) }
            CommandGroup(replacing: .undoRedo) { UndoRedoMenuItems(store: store) }
        }

        #if os(macOS)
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
        #else
        // iPadOS opens each of these as a window of its own, as the Mac does.
        WindowGroup("Settings", id: "settings") {
            SettingsWindowView(store: store)
                .statusBarHidden()
                .background { WindowAnchor { AppCommands.hosts["settings"] = $0; AppWindows.remember("settings", $0) } }
        }
        .defaultSize(width: 940, height: 680)

        WindowGroup("Stream Chat", id: "stream-chat") {
            StreamChatWindow(store: store)
                .statusBarHidden()
                .background { WindowAnchor { AppCommands.hosts["stream_chat"] = $0; AppWindows.remember("stream-chat", $0) } }
        }
        .defaultSize(width: 380, height: 620)

        WindowGroup("About \(AboutScreens.name)", id: AboutWindow.windowID) {
            AboutWindowScene().statusBarHidden()
        }
        .defaultSize(width: AboutWindow.width, height: 640)

        // The Display panel, detached from the operator's window.
        WindowGroup("Display", id: DisplayPanelWindow.windowID) {
            DisplayPanelWindowView(store: store)
        }
        .defaultSize(width: 300, height: 720)

        // Ask AI, detached from the operator's window.
        WindowGroup("Ask AI", id: AskAIPlace.windowID) {
            AskAIWindowView(store: store)
        }
        .defaultSize(width: 340, height: 720)

        // A display's Preview window, as the Mac's Preview window.
        WindowGroup("Preview", id: AudienceScreens.previewWindowID, for: String.self) { $outputID in
            AudiencePreviewWindow(store: store, outputID: outputID)
        }
        .defaultSize(width: 864, height: 486)
        #endif
    }

    /// The operator's window: one on Mac, and on iPad the app's window, which iPadOS may open more than once.
    private var operatorWindow: some Scene {
        #if os(macOS)
        Window("SCREENS", id: "operator") {
            OperatorRoot(store: store)
                .frame(minWidth: 760, minHeight: 500)
                .onOpenURL { if !CloudAccount.shared.finishSignIn($0) { ServiceFiles.shared.prepare($0) } }
        }
        .defaultSize(width: 1400, height: 880)
        #else
        WindowGroup("SCREENS", id: "operator") {
            OperatorRoot(store: store)
                .onOpenURL { if !CloudAccount.shared.finishSignIn($0) { ServiceFiles.shared.prepare($0) } }
        }
        .defaultSize(width: 1400, height: 880)
        #endif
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
struct SongToolMenuToggles: View {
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

struct SidebarMenuButton: View {
    let execute: (String, JSONRecord) -> Void
    @ObservedObject private var navigation = DeskNavigation.shared
    @ObservedObject private var keys = KeyMappings.shared

    var body: some View {
        let open = !navigation.sidebarHidden
        Button(open ? "Hide Sidebar" : "Show Sidebar") { execute("show_service_sidebar", ["visible": !open]) }
            .mappedShortcut("view.sidebar")
    }
}
