import SwiftUI

@MainActor
enum ScreensSession {
    static let store: StudioStore = {
        let testing = ProcessInfo.processInfo.arguments.contains("--screens-ui-test")
        let store = configured(testing ? StudioStore(storageURL: nil) : StudioStore())
        if !testing {
            AssistantBridge.shared.start(store: store)
            ShowServices.start(store)
            CloudAccount.shared.start(store: store)
            CloudAssistants.shared.start(store: store)
            Permissions.shared.start(store)
            WelcomeTour.shared.start(store)
            AppUpdates.shared.start(store)
        }
        return store
    }()

    static func configured(_ store: StudioStore) -> StudioStore {
        OutputRouter.shared.registerCommands(in: store)
        ServiceFiles.shared.registerCommands(in: store)
        ScriptureLibrary.registerCommands(in: store)
        ScriptureBrowser.shared.register(in: store)
        BibleLibrary.shared.register(in: store)
        LyricImportDraft.shared.register(in: store)
        PlanningCenterConnection.shared.registerCommands(in: store)
        ChatAppSettings.shared.register(in: store)
        AskAI.shared.register(in: store)
        CloudAssistants.shared.register(in: store)
        OperatorAppearance.shared.register(in: store)
        OperatorInterface.register(in: store)
        OperatorWindowCommands.register(in: store)
        AboutWindow.shared.register(in: store)
        WelcomeTour.shared.register(in: store)
        AppUpdates.shared.register(in: store)
        Permissions.shared.register(in: store)
        FileChooser.shared.register(in: store)
        AppCommands.register(in: store)
        ToolbarLayout.register(in: store)
        WorkspacePreferences.register(in: store)
        EditorClipboard.register(in: store)
        EditorWorkspaceState.shared.register(in: store)
        EditorCanvasOptions.shared.register(in: store)
        MediaBrowserState.shared.register(in: store)
        DeskNavigation.shared.register(in: store)
        DisplayPanelWindow.shared.register(in: store)
        AskAIPlace.shared.register(in: store)
        PhoneLayout.shared.register(in: store)
        SlideViewSettings.shared.register(in: store)
        FlowEditorState.shared.register(in: store)
        TimelineBarState.shared.register(in: store)
        SlideHotKeys.shared.register(in: store)
        KeyMappings.shared.register(in: store)
        PlaybackButtonSettings.shared.register(in: store)
        TransitionSettings.shared.register(in: store)
        TransitionWorkspace.shared.register(in: store)
        BroadcastCoordinator.shared.register(in: store)
        VideoInputs.shared.register(in: store)
        WebPages.shared.register(in: store)
        LiveInformation.register(in: store)
        PenTool.shared.register(in: store)
        CanvasTyping.shared.register(in: store)
        EditorKeys.shared.register(in: store)
        CanvasMediaDrop.shared.register(in: store)
        ThemeSelection.shared.register(in: store)
        StageDesigner.register(in: store)
        ShowServices.register(in: store)
        CloudCommands.register(in: store)
        return store
    }
}

struct OperatorRoot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var store: StudioStore
    @ObservedObject private var files = ServiceFiles.shared
    @ObservedObject private var router = OutputRouter.shared
    @ObservedObject private var phone = PhoneLayout.shared

    var body: some View {
        WorkspaceView(store: store)
            .environment(\.operatorMotionEnabled, OperatorAppearance.shared.motionEnabled && !reduceMotion)
            .modifier(WorkspaceFileDialogs(store: store))
            .background(SettingsWindowBridge())
            #if os(iOS)
            .modifier(AudienceWindowOpener())
            .overlay { OperatorScreenOverlays(store: store) }
            .modifier(WelcomeSheet())
            .modifier(WhatsNewSheet())
            // The time, date and battery stay off while Screens fills an iPad's screen; iPadOS shows them in a window.
            // An iPhone keeps them, since the top corners hold nothing else.
            .statusBarHidden(!PhoneLayout.isPhone)
            #endif
            .environment(\.accessibilityEnabled, true)
            .onAppear {
                if let recovery = store.recoveryMessage { files.issue = recovery }
                #if os(macOS)
                if !ProcessInfo.processInfo.arguments.contains("--screens-ui-test") { DisplayPanelWindow.shared.restore() }
                #endif
            }
            .alert("Open service?", isPresented: Binding(get: { files.pending != nil }, set: { _ in }), presenting: files.pending) { service in
                Button("Cancel", role: .cancel) { files.finishReview(accept: false, store: store) }
                Button(store.scheduledServices.contains(where: { $0.id == service.id }) ? "Replace saved copy" : "Open service") {
                    files.finishReview(accept: true, store: store)
                }
            } message: { service in
                if store.scheduledServices.contains(where: { $0.id == service.id }) {
                    Text("Replace the saved copy of “\(service.title)” with the service in this file?")
                } else {
                    Text("Open “\(service.title)” in your service library?")
                }
            }
            .alert("Screens", isPresented: Binding(get: { files.issue != nil && !files.issueInSettings && phone.sheet == nil }, set: { _ in })) {
                Button("OK") { _ = try? store.perform("dismiss_workspace_alert") }
            } message: { Text(files.issue ?? "") }
    }
}

#if os(iOS)
/// What lies over the operator's window on iPad: a display filling this screen (Fill this screen), and the Identify
/// Displays card for this screen. On Mac both are windows of their own above the operator's.
private struct OperatorScreenOverlays: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var screens = AudienceScreens.shared

    var body: some View {
        ZStack {
            ShowKeyShortcuts(store: store)
            SlideHotKeyShortcuts(store: store)
            EditorKeyShortcuts(store: store)
            if let id = screens.cover { OperatorScreenCover(store: store, outputID: id) }
            if let card = screens.identifyCard {
                IdentifyCardView(card: card, scale: 0.8).allowsHitTesting(false).transition(.opacity)
            }
        }
    }
}
#endif
