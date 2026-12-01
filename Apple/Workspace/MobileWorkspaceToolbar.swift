#if os(iOS)
import SwiftUI

struct MobileWorkspaceToolbar: ViewModifier {
    @ObservedObject var store: StudioStore
    @ObservedObject private var navigation = DeskNavigation.shared
    @ObservedObject private var broadcast = BroadcastCoordinator.shared
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        NavigationStack {
            GeometryReader { window in
                let scale = OperatorAppearance.shared.number(.interfaceScale)
                let width = window.size.width / scale
                let height = window.size.height / scale
                let layout = WorkspaceLayout(size: CGSize(width: width, height: height))
                let wide = layout == .wide
                let medium = layout == .medium
                let chatFits = window.size.width >= 400
                let showsLabels = window.size.width >= 740 && !typeSize.isAccessibilitySize

                content
                    .navigationTitle(wide ? "Screens" : "")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItemGroup(placement: .topBarLeading) {
                            if medium {
                                Button {
                                    perform("set_workspace_panel", ["panel": navigation.serviceOnly ? "displays" : "service"])
                                } label: {
                                    Label("Service sidebar", systemImage: "sidebar.left")
                                }
                                .accessibilityValue(navigation.serviceOnly ? "Shown" : "Hidden")
                                .accessibilityIdentifier("workspace-service-sidebar")
                            }
                            workspaceButton("Run", icon: "play.fill", showsLabel: showsLabels, selected: navigation.destination == .run && navigation.form == nil && navigation.composer == nil) {
                                open(.run)
                            }
                            workspaceButton("Edit", icon: "pencil", showsLabel: showsLabels, selected: navigation.destination == .edit && navigation.form == nil) {
                                open(.edit)
                            }
                            workspaceButton("Bible", icon: "book", showsLabel: showsLabels, selected: navigation.destination == .bible) {
                                open(.bible)
                            }
                            workspaceButton("Media", icon: "photo.on.rectangle", showsLabel: showsLabels, selected: navigation.mediaOpen) {
                                perform("show_media_browser", ["visible": !navigation.mediaOpen])
                            }
                            workspaceButton("Themes", icon: "swatchpalette", showsLabel: showsLabels,
                                            selected: navigation.themeBrowserOpen || navigation.destination == .themes) {
                                perform("show_theme_browser", ["visible": !navigation.themeBrowserOpen])
                            }
                            .popover(isPresented: Binding(get: { navigation.themeBrowserOpen }, set: { showing in
                                if !showing && navigation.themeBrowserOpen { perform("show_theme_browser", ["visible": false]) }
                            })) {
                                ThemeBrowser(store: store)
                                    .frame(minWidth: 320, idealWidth: ThemeBrowser.size.width, minHeight: 360, idealHeight: ThemeBrowser.size.height)
                                    .preferredColorScheme(.dark)
                            }
                        }
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            broadcastButton(showsLabel: showsLabels)
                            if chatFits {
                                AssistantLaunchButton(store: store, showsTitleInToolbar: showsLabels)
                            }
                            WorkspaceOptionsMenu(store: store, includesChat: !chatFits, showsTitle: showsLabels)
                            if wide && window.size.width >= 970 {
                                toolbarClock
                            }
                        }
                    }
            }
        }
    }

    private var toolbarClock: some View {
        HStack(spacing: 10) {
            Divider().frame(height: 20).accessibilityHidden(true)
            TimelineView(.periodic(from: .now, by: 1)) { clock in
                let time = OperatorClock.text(at: clock.date)
                Text(time)
                    .font(.system(size: OperatorAppearance.shared.number(.toolbarClockSize), weight: .semibold))
                    .monospacedDigit()
                    .accessibilityLabel("Local time")
                    .accessibilityValue(time)
                    .accessibilityIdentifier("workspace-clock")
            }
        }
        .fixedSize()
    }

    private func workspaceButton(_ title: String, icon: String, showsLabel: Bool, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            MobileToolbarLabel(title, icon: icon, showsTitle: showsLabel)
        }
        .tint(selected ? Desk.accent : .primary)
        .accessibilityLabel(title)
        .accessibilityIdentifier("workspace-" + title.lowercased())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func broadcastButton(showsLabel: Bool) -> some View {
        let state = broadcast.state
        let recording = broadcast.recording
        let title = state == .offline ? "Broadcast" : state.rawValue
        return Button { open(.broadcast) } label: {
            MobileToolbarLabel(recording ? title + " · REC" : title,
                               icon: recording ? "record.circle.fill" : "antenna.radiowaves.left.and.right",
                               showsTitle: showsLabel)
        }
        .tint(state == .offline ? (recording ? Desk.live : .primary) : state.tint)
        .accessibilityLabel("Broadcast studio")
        .accessibilityValue(state.rawValue + (recording ? ", recording" : ""))
        .accessibilityIdentifier("workspace-broadcast")
    }

    private func open(_ destination: DeskDestination) {
        perform("open_workspace_view", ["view": destination.rawValue])
    }

    private func perform(_ command: String, _ arguments: [String: Any]) {
        do { try store.perform(command, arguments) }
        catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}

struct MobileToolbarLabel: View {
    let title: String
    let icon: String
    let showsTitle: Bool

    init(_ title: String, icon: String, showsTitle: Bool) {
        self.title = title
        self.icon = icon
        self.showsTitle = showsTitle
    }

    var body: some View {
        if showsTitle {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(title)
            }
        } else {
            Label(title, systemImage: icon).labelStyle(.iconOnly)
        }
    }
}
#endif
