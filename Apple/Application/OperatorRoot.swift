import SwiftUI

@MainActor
enum ScreensSession {
    static let store: StudioStore = {
        let testing = ProcessInfo.processInfo.arguments.contains("--screens-ui-test")
        let store = configured(testing ? StudioStore(storageURL: nil) : StudioStore(), serveWebRemote: !testing)
        if !testing { AssistantBridge.shared.start(store: store) }
        return store
    }()

    static func configured(_ store: StudioStore, serveWebRemote: Bool = false) -> StudioStore {
        OutputRouter.shared.registerCommands(in: store)
        ServiceFiles.shared.registerCommands(in: store)
        ScriptureLibrary.registerCommands(in: store)
        ScriptureBrowser.shared.register(in: store)
        LyricImportDraft.shared.register(in: store)
        PlanningCenterConnection.shared.registerCommands(in: store)
        ChatAppSettings.shared.register(in: store)
        OperatorAppearance.shared.register(in: store)
        OperatorInterface.register(in: store)
        OperatorWindowCommands.register(in: store)
        WorkspacePreferences.register(in: store)
        EditorClipboard.register(in: store)
        EditorWorkspaceState.shared.register(in: store)
        MediaBrowserState.shared.register(in: store)
        DeskNavigation.shared.register(in: store)
        SlideViewSettings.shared.register(in: store)
        PlaybackButtonSettings.shared.register(in: store)
        TransitionSettings.shared.register(in: store)
        TransitionWorkspace.shared.register(in: store)
        BroadcastCoordinator.shared.register(in: store)
        #if os(macOS)
        WebRemoteHost.configure(store, serve: serveWebRemote)
        #endif
        return store
    }
}

struct OperatorRoot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var store: StudioStore
    @ObservedObject private var files = ServiceFiles.shared
    @ObservedObject private var router = OutputRouter.shared

    var body: some View {
        WorkspaceView(store: store)
            .environment(\.operatorMotionEnabled, OperatorAppearance.shared.motionEnabled && !reduceMotion)
            #if os(iOS)
            .modifier(MobileWorkspaceToolbar(store: store))
            #endif
            .modifier(WorkspaceFileDialogs(store: store))
            .background { OperatorWindowAnchor().accessibilityHidden(true) }
            .environment(\.accessibilityEnabled, true)
            .onAppear {
                if let recovery = store.recoveryMessage { files.issue = recovery }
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
            .alert("Screens", isPresented: Binding(get: { files.issue != nil }, set: { _ in })) {
                Button("OK") { _ = try? store.perform("dismiss_workspace_alert") }
            } message: { Text(files.issue ?? "") }
            #if os(iOS)
            .fullScreenCover(isPresented: Binding(
                get: { router.localPreview != nil },
                set: { if !$0, let id = router.localPreview { _ = try? store.perform("close_output", ["output_id": id]) } }
            )) {
                if let id = router.localPreview {
                    ZStack(alignment: .topTrailing) {
                        AudienceView(store: store, outputID: id)
                        Button { _ = try? store.perform("close_output", ["output_id": id]) } label: {
                            Image(systemName: "xmark.circle.fill").font(.title).foregroundStyle(.white, .black.opacity(0.6))
                        }
                        .padding().accessibilityLabel("Close preview")
                    }
                }
            }
            #endif
    }
}
