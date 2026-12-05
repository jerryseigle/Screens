import CoreImage.CIFilterBuiltins
import SwiftUI

/// Settings › Cloud: sign in to Cloudflare and press one button to set up the church's cloud services, then manage
/// workspaces, devices, remote control and the church's displays. Every control runs a command from CloudCommands.
struct CloudSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var cloud = ScreensCloud.shared
    @ObservedObject private var sync = WorkspaceSync.shared
    @ObservedObject private var displays = ChurchDisplays.shared
    @State private var apiToken = ""
    @State private var joinAddress = ""
    @State private var joinCode = ""
    @State private var computerName = ""
    @State private var accounts: [(id: String, name: String)] = []
    @State private var naming: Naming?
    @State private var newName = ""
    @State private var startEmpty = false
    @State private var deleting: CloudWorkspace?
    @State private var removing: CloudDevice?
    @State private var leaving = false

    private enum Naming: Identifiable {
        case newWorkspace, workspace(CloudWorkspace)
        var id: String { if case .workspace(let workspace) = self { return workspace.id }; return "new" }
    }

    /// Runs a command and shows any problem on this page, next to the controls that caused it.
    private func perform(_ name: String, _ args: JSONRecord = [:]) {
        cloud.problem = nil
        store.dispatch(name, args) { cloud.problem = $0.localizedDescription }
    }

    var body: some View {
        Form {
            Section {
                Text("Keep your work the same on every computer, set up the church's displays from home, and use Screens in a browser. Everything runs in your church's own Cloudflare account on its free plan.")
                    .foregroundStyle(.secondary)
                if let progress = cloud.progress {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text(progress) }
                }
                if let problem = cloud.problem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
            cloudflareSection
            if cloud.isSignedInToCloudflare { servicesSection }
            if !cloud.isJoined && !cloud.isSignedInToCloudflare { joinSection }
            if cloud.isJoined {
                computerSection
                workspacesSection
                if cloud.settings.owner { devicesSection }
                displaysSection
                if cloud.settings.workspaceID != nil { replacedSection }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            computerName = cloud.settings.computerName
            guard cloud.isJoined else { return }
            perform("list_workspaces")
            perform("list_church_displays")
            if cloud.settings.owner { perform("list_cloud_devices") }
            if cloud.settings.workspaceID != nil { perform("list_replaced_changes") }
        }
        .task { await loadAccounts() }
        .alert(naming.map { if case .newWorkspace = $0 { return "New workspace" }; return "Rename workspace" } ?? "", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $newName)
            if case .newWorkspace = naming {
                Button("Copy what's open now") { perform("create_workspace", ["name": newName, "start_from": "this_library"]) }
                Button("Start empty") { perform("create_workspace", ["name": newName, "start_from": "empty"]) }
            } else if case .workspace(let workspace) = naming {
                Button("Rename") { perform("rename_workspace", ["workspace_id": workspace.id, "name": newName]) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if case .newWorkspace = naming { Text("Every computer and browser in your church's setup can open it.") }
        }
        .confirmationDialog("Delete \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete Workspace", role: .destructive) { if let deleting { perform("delete_workspace", ["workspace_id": deleting.id]) } }
        } message: {
            Text("Everything in it is removed for every computer and browser. This cannot be undone. Each computer keeps its own copy of what it had open.")
        }
        .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove Device", role: .destructive) { if let removing { perform("remove_cloud_device", ["device_id": removing.id]) } }
        } message: {
            Text("It stops syncing at once and needs a new code to join again.")
        }
        .confirmationDialog("Leave your church's cloud setup?", isPresented: $leaving) {
            Button("Leave", role: .destructive) { perform("leave_cloud") }
        } message: {
            Text("This computer stops syncing and goes back to its own library. The workspaces stay in the cloud for everyone else, and this computer needs a new code to join again.")
        }
    }

    private func loadAccounts() async {
        guard cloud.isSignedInToCloudflare else { return }
        accounts = (try? await CloudflareSetup.shared.accounts()) ?? []
        await CloudflareSetup.shared.refreshDeployedVersion()
    }

    // MARK: Cloudflare

    @ViewBuilder private var cloudflareSection: some View {
        Section {
            if cloud.isSignedInToCloudflare {
                LabeledContent {
                    Button("Sign Out") { perform("sign_out_of_cloudflare") }
                } label: {
                    Text("Signed in to Cloudflare")
                    Text(cloud.settings.signIn == "api_token" ? "With an API token." : "Screens can set up and update the cloud services.")
                }
                if accounts.count > 1 {
                    Picker("Account", selection: Binding(get: { cloud.settings.accountID ?? "" }, set: { perform("set_cloudflare_account", ["account_id": $0]) })) {
                        if cloud.settings.accountID == nil { Text("Choose an account").tag("") }
                        ForEach(accounts, id: \.id) { Text($0.name).tag($0.id) }
                    }
                } else if let name = cloud.settings.accountName {
                    LabeledContent("Account", value: name)
                }
            } else {
                LabeledContent {
                    Button("Sign In to Cloudflare…") { perform("sign_in_to_cloudflare") }
                        .buttonStyle(.borderedProminent)
                        .disabled(!CloudflareSetup.oauthAvailable)
                } label: {
                    Text("Get started")
                    Text(CloudflareSetup.oauthAvailable
                         ? "Sign in, approve Screens, then press Set up. Screens does the rest."
                         : "Cloudflare sign-in is not set up in this copy of Screens yet. Use an API token below.")
                }
                DisclosureGroup("Use an API token instead") {
                    Text("In Cloudflare, create a token from the Edit Cloudflare Workers template, then paste it here. It is kept in the Keychain.")
                        .font(.callout).foregroundStyle(.secondary)
                    Link("Create a token in Cloudflare", destination: URL(string: "https://dash.cloudflare.com/profile/api-tokens")!)
                    HStack {
                        SecureField("API token", text: $apiToken)
                        Button("Use Token") {
                            perform("set_cloudflare_api_token", ["token": apiToken])
                            apiToken = ""
                            Task { try? await Task.sleep(nanoseconds: 1_500_000_000); await loadAccounts() }
                        }
                        .disabled(apiToken.isEmpty)
                    }
                }
            }
        } header: { Text("Cloudflare") }
    }

    @ViewBuilder private var servicesSection: some View {
        Section {
            if let address = cloud.settings.address, cloud.isJoined {
                LabeledContent {
                    HStack {
                        Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(address, forType: .string) }
                        Button("Open in Browser") { if let url = URL(string: address) { NSWorkspace.shared.open(url) } }
                    }
                } label: {
                    Text("Running")
                    Text(address).textSelection(.enabled)
                }
                LabeledContent {
                    if cloud.updateAvailable {
                        Button("Update Cloud Services") { perform("update_cloud_services") }.buttonStyle(.borderedProminent)
                    } else {
                        Text("Up to date").foregroundStyle(.secondary)
                    }
                } label: {
                    Text("Version \(cloud.settings.deployedVersion ?? CloudServices.bundledVersion)")
                    Text(cloud.updateAvailable ? "This version of Screens brings version \(CloudServices.bundledVersion). Updating keeps every workspace and device." : "The services match this version of Screens.")
                }
            } else {
                LabeledContent {
                    Button("Set Up") { perform("set_up_cloud_services") }
                        .buttonStyle(.borderedProminent)
                        .disabled(cloud.settings.accountID == nil || cloud.progress != nil)
                } label: {
                    Text("Cloud services")
                    Text("Creates them in your account, or picks up the ones already there. Nothing is made twice.")
                }
            }
        } header: { Text("Cloud services") }
    }

    @ViewBuilder private var joinSection: some View {
        Section {
            Text("Already set up on another computer? There, choose Invite a device, then enter the address and code here.")
                .font(.callout).foregroundStyle(.secondary)
            TextField("Address or join link", text: $joinAddress)
            TextField("Code", text: $joinCode)
            Button("Join") { perform("join_cloud", ["address": joinAddress, "code": joinCode]) }
                .disabled(joinAddress.isEmpty)
        } header: { Text("Join with a code") }
    }

    // MARK: This computer and sync

    @ViewBuilder private var computerSection: some View {
        Section {
            LabeledContent("Name") {
                TextField("Name", text: $computerName).labelsHidden().frame(maxWidth: 220)
                    .onSubmit { perform("set_computer_name", ["name": computerName]) }
            }
            LabeledContent {
                HStack {
                    if sync.state == .syncing { ProgressView().controlSize(.small) }
                    Button("Sync Now") { perform("sync_now") }.disabled(cloud.settings.workspaceID == nil || cloud.settings.syncPaused)
                }
            } label: {
                Text(syncTitle)
                Text(syncDetail)
            }
            Toggle(isOn: Binding(get: { cloud.settings.syncPaused }, set: { perform("set_sync_paused", ["paused": $0]) })) {
                Text("Pause syncing")
                Text("Edits stay on this computer and go out when syncing resumes.")
            }
            Toggle(isOn: Binding(get: { cloud.settings.remoteControl }, set: { perform("set_remote_control", ["enabled": $0]) })) {
                Text("Remote control")
                Text("Lets the browser version run this computer's service: take slides, step and clear layers.")
            }
            HStack {
                Spacer()
                Button("Leave Cloud Setup…", role: .destructive) { leaving = true }
            }
        } header: { Text("This computer") }
    }

    private var syncTitle: String {
        switch sync.state {
        case .off: cloud.settings.workspaceID == nil ? "This Mac only" : "Not syncing"
        case .connecting, .syncing: "Syncing…"
        case .upToDate: sync.pendingCount > 0 ? "\(sync.pendingCount) changes waiting to sync" : "Up to date"
        case .offline: "Offline"
        case .paused: "Paused"
        case .problem: "Needs attention"
        }
    }

    private var syncDetail: String {
        if let message = sync.message, sync.state == .offline { return message }
        if let last = sync.lastSynced { return "Last synced \(last.formatted(date: .omitted, time: .shortened))." }
        return cloud.settings.workspaceID == nil ? "Open a workspace to keep it the same on every computer." : "Waiting to connect."
    }

    // MARK: Workspaces

    @ViewBuilder private var workspacesSection: some View {
        Section {
            workspaceRow(name: "This Mac only", detail: "This computer's own library. It never syncs.", open: cloud.settings.workspaceID == nil) {
                perform("open_workspace", ["workspace_id": "this_mac"])
            }
            ForEach(cloud.workspaces) { workspace in
                workspaceRow(name: workspace.name, detail: nil, open: workspace.id == cloud.settings.workspaceID) {
                    perform("open_workspace", ["workspace_id": workspace.id])
                }
                .contextMenu {
                    Button("Rename…") { newName = workspace.name; naming = .workspace(workspace) }
                    Button("Delete…", role: .destructive) { deleting = workspace }
                }
            }
            Button("New Workspace…") { newName = ""; naming = .newWorkspace }
        } header: {
            Text("Workspaces")
        } footer: {
            Text("Right-click a workspace to rename or delete it. What is live on each display stays live when you switch.")
        }
    }

    private func workspaceRow(name: String, detail: String?, open: Bool, action: @escaping () -> Void) -> some View {
        LabeledContent {
            if open { Text("Open").foregroundStyle(.secondary) } else { Button("Open", action: action) }
        } label: {
            Text(name)
            if let detail { Text(detail) }
        }
    }

    // MARK: Devices

    @ViewBuilder private var devicesSection: some View {
        Section {
            if let code = cloud.joinCode, code.expires > Date() {
                HStack(alignment: .top, spacing: 16) {
                    if let qr = Self.qrCode(code.link) { Image(nsImage: qr).interpolation(.none).resizable().frame(width: 120, height: 120) }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(code.code).font(.system(size: 28, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                        Text("On another Mac, enter this code and the address in Settings › Cloud. In a browser, scan the code or open the link.")
                            .font(.callout).foregroundStyle(.secondary)
                        Text(code.link).font(.callout).textSelection(.enabled)
                        Text("Works once, until \(code.expires.formatted(date: .omitted, time: .shortened)).").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Button("Invite a Device…") { perform("create_join_code") }
            ForEach(cloud.devices) { device in
                LabeledContent {
                    if device.id == cloud.settings.deviceID { Text("This computer").foregroundStyle(.secondary) }
                    else { Button("Remove…") { removing = device } }
                } label: {
                    Text(device.name)
                    Text([device.kind == "browser" ? "Browser" : "Computer", device.owner ? "Signed in to Cloudflare" : nil].compactMap { $0 }.joined(separator: " · "))
                }
            }
        } header: { Text("Devices") }
    }

    static func qrCode(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage else { return nil }
        let representation = NSCIImageRep(ciImage: output.transformed(by: CGAffineTransform(scaleX: 8, y: 8)))
        let image = NSImage(size: representation.size)
        image.addRepresentation(representation)
        return image
    }

    // MARK: Church displays

    @ViewBuilder private var displaysSection: some View {
        Section {
            if displays.computers.isEmpty {
                Text("Displays appear here after Screens opens on each church computer.").foregroundStyle(.secondary)
            }
            ForEach(displays.computers) { computer in
                DisclosureGroup {
                    ForEach(computer.displays) { display in
                        ChurchDisplayRow(display: display, outputs: store.outputs.filter { $0.churchDisplay == display.id }.map(\.name), perform: perform)
                    }
                } label: {
                    Text(computer.name + (computer.id == cloud.settings.computerID ? " (this computer)" : ""))
                }
                .contextMenu {
                    if computer.id != cloud.settings.computerID {
                        Button("Remove from List", role: .destructive) { perform("remove_church_computer", ["computer_id": computer.id]) }
                    }
                }
            }
        } header: {
            Text("Church displays")
        } footer: {
            Text("Assign an output to a church display in Settings › Displays. The computer it belongs to puts the output there when Screens opens.")
        }
    }

    // MARK: Replaced changes

    @ViewBuilder private var replacedSection: some View {
        Section {
            if sync.replaced.isEmpty { Text("None. When two people change the same thing, the earlier edit is kept here.").foregroundStyle(.secondary) }
            ForEach(sync.replaced.prefix(20).map(CloudCommands.replacedRow).indices, id: \.self) { index in
                let row = CloudCommands.replacedRow(sync.replaced[index])
                LabeledContent {
                    HStack {
                        Button("Bring Back") { perform("restore_replaced_change", ["change_id": row["change_id"] ?? 0]) }
                        Button("Discard") { perform("discard_replaced_change", ["change_id": row["change_id"] ?? 0]) }
                    }
                } label: {
                    Text(Self.describe(row["record"] as? String ?? ""))
                    Text("By \(row["edited_by"] as? String ?? ""), replaced by \(row["replaced_by"] as? String ?? "")")
                }
            }
        } header: { Text("Replaced changes") }
    }

    static func describe(_ record: String) -> String {
        let kind = record.split(separator: ":").first.map(String.init) ?? record
        return ["service": "A service", "presentation": "A library presentation", "theme": "A layout", "gallery": "A gallery",
                "look": "A Look", "output": "A display's setup", "show": "Show settings", "order": "An order of items"][kind] ?? record
    }
}

/// One remembered church display, with its name, size and connection, and the outputs assigned to it.
private struct ChurchDisplayRow: View {
    let display: ChurchDisplay
    let outputs: [String]
    let perform: (String, JSONRecord) -> Void
    @State private var name = ""

    var body: some View {
        LabeledContent {
            HStack {
                TextField("Name", text: $name).labelsHidden().frame(maxWidth: 180)
                    .onSubmit { perform("rename_church_display", ["church_display_id": display.id, "name": name]) }
                Button("Forget") { perform("forget_church_display", ["church_display_id": display.id]) }
            }
        } label: {
            Text(display.name)
            Text([display.systemName, "\(display.width)×\(display.height)", display.connected ? "Connected" : "Not connected",
                  outputs.isEmpty ? nil : "Shows " + outputs.joined(separator: ", ")].compactMap { $0 }.joined(separator: " · "))
        }
        .onAppear { name = display.name }
    }
}
