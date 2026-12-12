import SwiftUI

/// The open workspace's name and sync status at the top of the Service panel, with a menu to switch workspaces.
/// Shown once this computer is in a cloud setup that has storage.
struct WorkspaceSwitcher: View {
    let run: DeskRun
    @ObservedObject private var cloud = ScreensCloud.shared
    @ObservedObject private var sync = WorkspaceSync.shared

    var body: some View {
        if cloud.isJoined, cloud.settings.needsStorage != true {
            HStack(spacing: 6) {
                Menu {
                    Toggle("This Mac only", isOn: Binding(get: { cloud.settings.workspaceID == nil }, set: { if $0 { run("open_workspace", ["workspace_id": "this_mac"]) } }))
                    if !cloud.workspaces.isEmpty { Divider() }
                    ForEach(cloud.workspaces) { workspace in
                        Toggle(workspace.name, isOn: Binding(get: { cloud.settings.workspaceID == workspace.id },
                                                              set: { if $0 { run("open_workspace", ["workspace_id": workspace.id]) } }))
                    }
                    Divider()
                    Button("Manage Workspaces…") { run("open_settings", ["page": "cloud"]) }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.stack").font(Desk.font(size: 11))
                        Text(cloud.openWorkspace?.name ?? "This Mac only").font(Desk.font(size: 12, weight: .semibold)).lineLimit(1)
                        Image(systemName: "chevron.down").font(Desk.font(size: 8, weight: .bold)).foregroundStyle(Desk.quiet)
                    }
                    .foregroundStyle(Desk.primary)
                }
                .menuStyle(.button).buttonStyle(.plain).fixedSize()
                .accessibilityLabel("Workspace: \(cloud.openWorkspace?.name ?? "This Mac only")")
                Spacer(minLength: 0)
                if cloud.settings.workspaceID != nil {
                    Button { run("sync_now", [:]) } label: { Image(systemName: statusSymbol).foregroundStyle(statusColor) }
                        .buttonStyle(DeskIconButton()).deskIcon(statusText)
                }
            }
            .padding(.horizontal, 12).padding(.top, 10)
        }
    }

    private var statusSymbol: String {
        switch sync.state {
        case .upToDate: sync.pendingCount > 0 ? "arrow.triangle.2.circlepath" : "checkmark.icloud"
        case .syncing, .connecting: "arrow.triangle.2.circlepath"
        case .offline, .problem: "exclamationmark.icloud"
        case .paused, .off: "pause.circle"
        }
    }

    private var statusColor: Color {
        switch sync.state {
        case .upToDate: sync.pendingCount > 0 ? Desk.secondary : Desk.next
        case .offline, .problem: Desk.secondary
        default: Desk.quiet
        }
    }

    private var statusText: String {
        switch sync.state {
        case .upToDate: sync.pendingCount > 0 ? "\(sync.pendingCount) changes waiting to sync. Sync now." : "Up to date. Sync now."
        case .syncing, .connecting: "Syncing…"
        case .offline: "Offline. Edits are kept here and sync when the connection returns."
        case .problem: sync.message ?? "Sync needs attention."
        case .paused: "Syncing is paused in Settings › Cloud."
        case .off: "Not syncing."
        }
    }
}

/// Chooses which screen an output goes to, in Settings › Displays. The list comes from every computer in the
/// cloud setup, so any computer's screens can be chosen from anywhere.
struct ScreenPicker: View {
    let output: StudioOutput
    let run: DeskRun
    @ObservedObject private var cloud = ScreensCloud.shared
    @ObservedObject private var displays = KnownScreens.shared

    var body: some View {
        if cloud.isJoined, cloud.settings.needsStorage != true {
            HStack(spacing: 8) {
                Text("Screen").font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary)
                Menu {
                    Toggle("Not assigned", isOn: Binding(get: { output.assignedScreen == nil }, set: { if $0 { run("set_output_screen", ["output_id": output.id]) } }))
                    ForEach(displays.computers) { computer in
                        Section(computer.name) {
                            ForEach(computer.displays) { display in
                                Toggle(display.name + (display.connected ? "" : " (not connected)"), isOn: Binding(
                                    get: { output.assignedScreen == display.id },
                                    set: { if $0 { run("set_output_screen", ["output_id": output.id, "screen_id": display.id]) } }))
                            }
                        }
                    }
                } label: {
                    Text(displays.display(output.assignedScreen).map { "\($0.name) · \(displays.computer(for: $0.id)?.name ?? "")" } ?? "Not assigned")
                        .font(Desk.font(size: 11.5, weight: .medium))
                }
                .fixedSize()
                Spacer(minLength: 0)
            }
            .task { try? await displays.refresh() }
        }
    }
}

/// File › Open Workspace, listing the workspaces once this computer is in a cloud setup that has storage.
struct OpenWorkspaceMenu: View {
    let execute: (String, JSONRecord) -> Void
    @ObservedObject private var cloud = ScreensCloud.shared

    var body: some View {
        if cloud.isJoined, cloud.settings.needsStorage != true {
            Menu("Open Workspace") {
                Toggle("This Mac Only", isOn: Binding(get: { cloud.settings.workspaceID == nil }, set: { if $0 { execute("open_workspace", ["workspace_id": "this_mac"]) } }))
                Divider()
                ForEach(cloud.workspaces) { workspace in
                    Toggle(workspace.name, isOn: Binding(get: { cloud.settings.workspaceID == workspace.id },
                                                          set: { if $0 { execute("open_workspace", ["workspace_id": workspace.id]) } }))
                }
            }
        }
    }
}
