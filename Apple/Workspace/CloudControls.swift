import SwiftUI

/// The open workspace's name and sync status at the top of the Service panel, with a menu to switch workspaces.
/// Shown once there is a workspace besides This Mac, or this computer is signed in to Screens Cloud.
struct WorkspaceSwitcher: View {
    let run: DeskRun
    @ObservedObject private var account = CloudAccount.shared
    @ObservedObject private var workspaces = Workspaces.shared
    @ObservedObject private var sync = WorkspaceSync.shared

    var body: some View {
        if account.isSignedIn || workspaces.all.count > 1 {
            HStack(spacing: 6) {
                Menu {
                    WorkspaceChoices { run($0, $1) }
                    Divider()
                    Button("Manage Workspaces…") {
                        run("set_cloud_page", ["tab": "workspaces"])
                        run("open_settings", ["page": "cloud"])
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.stack").font(Desk.font(size: 11))
                        Text(workspaces.open.name).font(Desk.font(size: 12, weight: .semibold)).lineLimit(1)
                        Image(systemName: "chevron.down").font(Desk.font(size: 8, weight: .bold)).foregroundStyle(Desk.quiet)
                    }
                    .foregroundStyle(Desk.primary)
                }
                .menuStyle(.button).buttonStyle(.plain).fixedSize()
                .accessibilityLabel("Workspace: \(workspaces.open.name)")
                Spacer(minLength: 0)
                if workspaces.opening != nil {
                    ProgressView().controlSize(.small)
                } else if workspaces.open.isCloud {
                    Button { run("sync_now", [:]) } label: { Image(systemName: sync.symbol).foregroundStyle(statusColor) }
                        .buttonStyle(DeskIconButton()).deskIcon(sync.message ?? sync.headline)
                }
            }
            .padding(.horizontal, 12).padding(.top, 10)
        }
    }

    private var statusColor: Color {
        switch sync.state {
        case .upToDate: sync.pendingCount > 0 ? Desk.secondary : Desk.next
        case .offline, .signedOut: Desk.secondary
        default: Desk.quiet
        }
    }
}

/// Chooses which screen an output goes to, in Settings › Displays. The list comes from every computer in the
/// account, so any computer's screens can be chosen from anywhere.
struct ScreenPicker: View {
    let output: StudioOutput
    let run: DeskRun
    @ObservedObject private var account = CloudAccount.shared
    @ObservedObject private var displays = KnownScreens.shared

    private func choice(_ isOn: Bool, _ args: JSONRecord) -> Binding<Bool> {
        Binding(get: { isOn }, set: { if $0 { run("set_output_screen", args.merging(["output_id": output.id]) { $1 }) } })
    }

    /// The screen and its Mac, or the Mac it belongs to before it has one.
    private var current: String {
        guard let owner = MacDisplays.shared.owner(of: output) else { return "Every Mac" }
        let mac = displays.computers.first { $0.id == owner }?.name ?? "This Mac"
        return (displays.display(output.assignedScreen)?.name ?? "No screen yet") + " · " + mac
    }

    var body: some View {
        if account.isSignedIn {
            HStack(spacing: 8) {
                Text("Screen").font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary)
                Menu {
                    let owner = MacDisplays.shared.owner(of: output)
                    Toggle("Every Mac", isOn: choice(owner == nil, ["computer_id": "every_mac"]))
                    ForEach(displays.computers) { computer in
                        Section(computer.name) {
                            Toggle("No screen yet", isOn: choice(owner == computer.id && output.assignedScreen == nil, ["computer_id": computer.id]))
                            ForEach(computer.displays) { display in
                                Toggle(display.name + (display.connected ? "" : " (not connected)"), isOn: choice(output.assignedScreen == display.id, ["screen_id": display.id]))
                            }
                        }
                    }
                } label: {
                    Text(current)
                        .font(Desk.font(size: 11.5, weight: .medium))
                }
                .fixedSize()
                Spacer(minLength: 0)
            }
            .task { try? await displays.refresh() }
        }
    }
}

/// File › Open Workspace, listing the workspaces once there is one besides This Mac.
struct OpenWorkspaceMenu: View {
    let execute: (String, JSONRecord) -> Void
    @ObservedObject private var workspaces = Workspaces.shared

    var body: some View {
        if workspaces.all.count > 1 {
            Menu("Open Workspace") { WorkspaceChoices(run: execute) }
        }
    }
}

/// The workspaces as menu items, with the open one checked.
private struct WorkspaceChoices: View {
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var workspaces = Workspaces.shared

    var body: some View {
        ForEach(workspaces.all) { workspace in
            Toggle(workspace.name, isOn: Binding(get: { workspaces.openID == workspace.id },
                                                  set: { if $0 { run("open_workspace", ["workspace_id": workspace.id]) } }))
            if workspace.id == Workspace.thisMacID, workspaces.all.count > 1 { Divider() }
        }
    }
}
