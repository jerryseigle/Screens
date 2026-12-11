import CoreImage.CIFilterBuiltins
import SwiftUI

/// Settings › Cloud: sign in to Cloudflare and press one button to set up the church's cloud services, then manage
/// workspaces, devices and the church's displays. Once this computer is set up or has joined, the page splits into
/// two tabs: Account (Cloudflare, media storage, the cloud services, this computer and devices) and Workspaces
/// (syncing, workspaces, screens and replaced changes). Every control runs a command from CloudCommands or
/// ScreenChoices. Remote control has its own page, Settings › Remote Control.
struct CloudSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var cloud = ScreensCloud.shared
    @ObservedObject private var sync = WorkspaceSync.shared
    @ObservedObject private var displays = KnownScreens.shared
    @ObservedObject private var choices = ScreenChoices.shared
    /// The API token stays in the view: a secret typed on screen is kept off the command layer.
    @State private var apiToken = ""
    @State private var computerName = ""
    @State private var accounts: [(id: String, name: String)] = []

    private var page: ScreenChoices.CloudPage { choices.cloudPage }

    /// Changes what the page shows (expanded groups, typed fields, the open prompt) through set_cloud_page.
    private func setPage(_ args: JSONRecord) { run("set_cloud_page", args) }

    /// A binding for whether one prompt is open. Closing it any way other than its buttons cancels it.
    private func promptBinding(_ names: String...) -> Binding<Bool> {
        Binding(get: { page.prompt.map(names.contains) ?? false }, set: { if !$0 { setPage(["prompt": "none"]) } })
    }

    /// Answers the open prompt. The prompt closes as its button is pressed, so its details go with the answer.
    private func answerPrompt(_ answer: String, _ extra: JSONRecord = [:]) {
        var args: JSONRecord = ["answer": answer, "prompt_name": page.promptName]
        args["prompt"] = page.prompt
        args["prompt_target"] = page.promptTarget
        let title = Self.promptFailureTitle[page.prompt ?? ""] ?? "Something didn't work"
        setPage(["prompt": "none"])
        cloud.dismissProblem()
        store.dispatch("finish_cloud_prompt", args.merging(extra) { $1 }) { cloud.report($0.localizedDescription, title: title) }
    }

    private static let promptFailureTitle = ["new_workspace": "Couldn't make the workspace", "rename_workspace": "Couldn't rename the workspace",
                                             "delete_workspace": "Couldn't delete the workspace", "remove_device": "Couldn't remove the device",
                                             "leave": "Couldn't leave the cloud setup", "delete_cloud_media": "Couldn't delete the file",
                                             "delete_unused_cloud_media": "Couldn't delete the unused files", "sign_out": "Couldn't sign out"]

    /// Runs a command and shows any problem in an alert named for what was being done.
    private func perform(_ name: String, _ args: JSONRecord = [:]) {
        cloud.dismissProblem()
        // Signing in goes straight on to Set Up, so a setup failure is titled as one whichever command started it.
        store.dispatch(name, args) { error in
            cloud.report(error.localizedDescription, title: error is CloudSetupError ? Self.failureTitle(for: "set_up_cloud_services") : Self.failureTitle(for: name))
        }
    }

    private static func failureTitle(for command: String) -> String {
        switch command {
        case "sign_in_to_cloudflare", "set_cloudflare_api_token": "Couldn't sign in to Cloudflare"
        case "set_up_cloud_services": "Couldn't set up the cloud services"
        case "update_cloud_services": "Couldn't update the cloud services"
        case "join_cloud": "Couldn't join"
        case "leave_cloud": "Couldn't leave the cloud setup"
        case "sync_now": "Couldn't sync"
        case "turn_on_cloud_media": "Couldn't activate storage"
        case "check_cloud_media": "Couldn't check the cloud storage"
        case "sync_media_now": "Couldn't sync media"
        default: "Something didn't work"
        }
    }

    /// The tab shown. Before this computer is set up or joined there is only the Account tab.
    private var tab: String { cloud.isJoined ? page.tab : "account" }

    var body: some View {
        VStack(spacing: 0) {
            if cloud.isJoined {
                HStack(spacing: 0) {
                    DeskTab(title: "Account", active: page.tab == "account") { setPage(["tab": "account"]) }
                    DeskTab(title: "Workspaces", active: page.tab == "workspaces") { setPage(["tab": "workspaces"]) }
                }
                .deskTabTrack()
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Cloud tabs")
                .padding(.top, 12)
            }
            Form {
                if tab == "workspaces" { workspacesTab } else { accountTab }
            }
            .formStyle(.grouped)
        }
        .labeledContentStyle(SettingsRowStyle())
        .onAppear {
            computerName = cloud.settings.computerName
            loadJoinedLists()
        }
        // Setup and joining finish while the page is open, so its lists load then too.
        .onChange(of: cloud.isJoined) { _, joined in
            computerName = cloud.settings.computerName
            if joined { loadJoinedLists() }
        }
        .task {
            await loadAccounts()
            if cloud.isSignedInToCloudflare { run("check_cloud_setup", [:]) }
        }
        .alert(page.prompt == "new_workspace" ? "New workspace" : "Rename workspace", isPresented: promptBinding("new_workspace", "rename_workspace")) {
            TextField("Name", text: Binding(get: { page.promptName }, set: { setPage(["prompt_name": $0]) }))
            if page.prompt == "new_workspace" {
                Button("Copy what's open now") { answerPrompt("confirm", ["start_from": "this_library"]) }
                Button("Start empty") { answerPrompt("confirm", ["start_from": "empty"]) }
            } else {
                Button("Rename") { answerPrompt("confirm") }
            }
            Button("Cancel", role: .cancel) { answerPrompt("cancel") }
        } message: {
            if page.prompt == "new_workspace" { Text("Every computer and browser in your church's setup can open it.") }
        }
        .confirmationDialog("Delete \(cloud.workspaces.first { $0.id == page.promptTarget }?.name ?? "")?", isPresented: promptBinding("delete_workspace")) {
            Button("Delete Workspace", role: .destructive) { answerPrompt("confirm") }
            Button("Cancel", role: .cancel) { answerPrompt("cancel") }
        } message: {
            Text("It's removed for every computer and browser. This can't be undone.")
        }
        .confirmationDialog("Remove \(cloud.devices.first { $0.id == page.promptTarget }?.name ?? "")?", isPresented: promptBinding("remove_device")) {
            Button("Remove Device", role: .destructive) { answerPrompt("confirm") }
            Button("Cancel", role: .cancel) { answerPrompt("cancel") }
        } message: {
            Text("It stops syncing and needs a new invite to join again.")
        }
        .alert(cloud.problemTitle ?? "Something didn't work", isPresented: Binding(get: { cloud.problem != nil }, set: { if !$0 { run("dismiss_cloud_problem", [:]) } })) {
            Button("OK") { run("dismiss_cloud_problem", [:]) }
        } message: {
            Text(cloud.problem ?? "")
        }
        .confirmationDialog("Delete \(cloudMediaFile?.name ?? "this file") from the cloud?", isPresented: promptBinding("delete_cloud_media")) {
            Button("Delete from Cloud", role: .destructive) { answerPrompt("confirm") }
            Button("Cancel", role: .cancel) { answerPrompt("cancel") }
        } message: {
            Text(cloudMediaFile.map { CloudMedia.shared.isUsed($0) == true } == true
                 ? "This workspace still uses it. Computers that have it keep it; others won't get it. This can't be undone."
                 : "This can't be undone.")
        }
        .confirmationDialog("Delete unused files from the cloud?", isPresented: promptBinding("delete_unused_cloud_media")) {
            Button("Delete \(CloudMedia.shared.unusedFiles().count) Files", role: .destructive) { answerPrompt("confirm") }
            Button("Cancel", role: .cancel) { answerPrompt("cancel") }
        } message: {
            Text("Photos and videos nothing uses anymore. This can't be undone.")
        }
        .confirmationDialog(cloud.settings.owner ? "Sign out of Cloudflare?" : "Leave your church's cloud?", isPresented: promptBinding("leave")) {
            Button(cloud.settings.owner ? "Sign Out" : "Leave", role: .destructive) { answerPrompt("confirm") }
            Button("Cancel", role: .cancel) { answerPrompt("cancel") }
        } message: {
            Text("This Mac stops syncing and keeps its own library. Other computers keep syncing.")
        }
    }

    @ViewBuilder private var accountTab: some View {
        if !cloud.isJoined {
            Section {
                Text("Sync your work to every computer and to Screens Web, through your church's own free Cloudflare account.")
                    .foregroundStyle(.secondary)
            }
        }
        if let progress = cloud.progress, cloud.setupStep == nil {
            Section { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(progress) } }
        }
        if cloud.isJoined {
            statusSection
            devicesSection
        } else {
            cloudflareSection
            if cloud.isSignedInToCloudflare { servicesSection } else { joinSection }
        }
    }

    @ViewBuilder private var workspacesTab: some View {
        syncSection
        workspacesSection
        displaysSection
        if cloud.settings.workspaceID != nil { replacedSection }
    }

    /// The stored file a Delete… prompt is about.
    private var cloudMediaFile: CloudMediaFile? { CloudMedia.shared.files.first { $0.id == page.promptTarget } }

    /// Reads the workspaces, screens, devices and replaced changes the page lists once this computer is joined.
    private func loadJoinedLists() {
        guard cloud.isJoined else { return }
        perform("list_workspaces")
        perform("list_screens")
        if cloud.settings.owner { perform("list_cloud_devices") }
        if cloud.settings.workspaceID != nil { perform("list_replaced_changes") }
    }

    /// Reads the cloud's version and account name for the status, and, while a Cloudflare sign-in is current, the
    /// accounts it can see. An expired sign-in is skipped quietly: nothing here asks to sign in.
    private func loadAccounts() async {
        if cloud.isJoined { await CloudflareSetup.shared.refreshDeployedVersion() }
        CloudflareSetup.shared.noteIfSignInEnded()
        guard cloud.isSignedInToCloudflare, !cloud.cloudflareSignInEnded else { accounts = []; return }
        accounts = (try? await CloudflareSetup.shared.accounts()) ?? []
    }

    // MARK: Status

    /// What a joined computer sees first: whether it is syncing, through which Cloudflare account, and a button only
    /// when there is something to do. Syncing never needs the hour-long Cloudflare sign-in, so nothing here asks to
    /// sign in; Update and Activate Storage open Cloudflare's sign-in themselves when they need it.
    @ViewBuilder private var statusSection: some View {
        Section {
            LabeledContent {
                statusButton
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(statusTitle)
                        ForEach(statusLines, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary) }
                    }
                } icon: {
                    if sync.state == .connecting || sync.state == .syncing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: statusSymbol.name).foregroundStyle(statusSymbol.color)
                    }
                }
            }
            if cloud.updateAvailable {
                LabeledContent {
                    Button("Update…") { perform("update_cloud_services") }
                        .disabled(cloud.progress != nil)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Update available")
                            Text("New cloud features. Asks for the church's Cloudflare login.").font(.callout).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "arrow.down.circle").foregroundStyle(Color.accentColor) }
                }
            }
            if cloud.isSignedInToCloudflare && accounts.count > 1 {
                Picker("Cloudflare account", selection: Binding(get: { cloud.settings.accountID ?? "" }, set: { perform("set_cloudflare_account", ["account_id": $0]) })) {
                    if cloud.settings.accountID == nil { Text("Choose an account").tag("") }
                    ForEach(accounts, id: \.id) { Text($0.name).tag($0.id) }
                }
            }
            if cloud.servicesInOtherAccount == true {
                Label {
                    Text("Screens Cloud is in a different Cloudflare account. Choose that account above, or pick this one to move it here.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            CloudMediaStorageRows(page: page, setPage: setPage, perform: perform)
            if let address = cloud.settings.address {
                LabeledContent {
                    Button("Open") { perform("open_cloud_in_browser") }
                } label: {
                    Text("Screens Web")
                    Text(address).textSelection(.enabled)
                }
            }
        } header: { Text("Screens Cloud") }
    }

    /// The Cloudflare account the cloud runs in: reported by the cloud itself, or remembered from signing in.
    private var accountLabel: String? { cloud.settings.servicesAccountName ?? cloud.settings.accountName }

    private var statusTitle: String {
        if cloud.settings.syncPaused { return "Paused" }
        if cloud.settings.workspaceID == nil { return "Connected" }
        switch sync.state {
        case .offline: return "Offline"
        case .problem: return "Not syncing"
        case .off: return "Connecting…"
        case .connecting, .syncing, .upToDate: return "Syncing"
        case .paused: return "Paused"
        }
    }

    private var statusLines: [String] {
        let account = accountLabel.map { "Cloudflare: \($0)" }
        if cloud.settings.syncPaused || sync.state == .paused { return ["Edits wait on this Mac until you resume."] }
        guard cloud.settings.workspaceID != nil else {
            return [account, "Open a workspace to sync it."].compactMap { $0 }
        }
        switch sync.state {
        case .offline: return ["Edits wait on this Mac and sync when it's back online."]
        case .problem: return [sync.message ?? "Screens couldn't reach the cloud."]
        default:
            let first = [cloud.openWorkspace?.name, account].compactMap { $0 }.joined(separator: " · ")
            let second = sync.pendingCount > 0 ? "\(sync.pendingCount) changes waiting"
                : sync.lastSynced.map { "Last synced \($0.formatted(date: .omitted, time: .shortened))" }
            return [first.isEmpty ? nil : first, second].compactMap { $0 }
        }
    }

    // Orange, not red, for trouble: red is kept for what is live. Green means it's working.
    private var statusSymbol: (name: String, color: Color) {
        if cloud.settings.syncPaused || sync.state == .paused { return ("pause.circle.fill", .secondary) }
        if cloud.settings.workspaceID == nil { return ("checkmark.circle", .secondary) }
        switch sync.state {
        case .offline: return ("wifi.slash", .orange)
        case .problem: return ("exclamationmark.triangle.fill", .orange)
        default: return ("checkmark.circle.fill", Desk.next)
        }
    }

    /// The one way out, beside the status: a Mac with the church's Cloudflare login signs out, which also leaves the
    /// cloud; a Mac that joined with an invite leaves. Workspaces, pausing and Sync Now have their own homes.
    @ViewBuilder private var statusButton: some View {
        Button(cloud.settings.owner ? "Sign Out…" : "Leave…") { setPage(["prompt": "leave"]) }
    }

    // MARK: Cloudflare (before joining)

    @ViewBuilder private var cloudflareSection: some View {
        Section {
            if cloud.isSignedInToCloudflare {
                LabeledContent {
                    Button("Sign Out") { perform("sign_out_of_cloudflare") }
                } label: {
                    Text("Signed in to Cloudflare")
                    Text(cloud.settings.accountName ?? "Choose an account.")
                }
                if accounts.count > 1 {
                    Picker("Account", selection: Binding(get: { cloud.settings.accountID ?? "" }, set: { perform("set_cloudflare_account", ["account_id": $0]) })) {
                        if cloud.settings.accountID == nil { Text("Choose an account").tag("") }
                        ForEach(accounts, id: \.id) { Text($0.name).tag($0.id) }
                    }
                }
            } else {
                LabeledContent {
                    Button("Sign In to Cloudflare…") { perform("sign_in_to_cloudflare") }
                        .disabled(!CloudflareSetup.oauthAvailable)
                } label: {
                    Text("Get started")
                    Text(CloudflareSetup.oauthAvailable
                         ? "Sign in and Screens sets up the rest."
                         : "Cloudflare sign-in isn't set up in this copy of Screens. Use an API token.")
                }
                DisclosureGroup("Use an API token instead", isExpanded: Binding(get: { page.tokenOpen }, set: { setPage(["token_open": $0]) })) {
                    Text("Make a token from the Edit Cloudflare Workers template and paste it here.")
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
            do {
                LabeledContent {
                    Button(cloud.setupFailedStep == nil ? "Set Up" : "Try Again") { perform("set_up_cloud_services") }
                        .disabled(cloud.settings.accountID == nil || cloud.progress != nil)
                } label: {
                    setupHeadline
                    Text(setupDetail)
                }
                ForEach(CloudSetupStep.allCases) { step in
                    SetupStepRow(step: step, state: cloud.setupState(step), detail: cloud.setupStep == step ? cloud.progress : nil)
                }
            }
        } header: { Text("Cloud services") }
    }

    /// Whether setup is running, stopped or not started, with a mark so an unfinished setup stands out.
    @ViewBuilder private var setupHeadline: some View {
        if cloud.setupStep != nil {
            Text("Setting up…")
        } else if cloud.setupFailedStep != nil {
            Label("Setup didn't finish", systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
        } else {
            // Orange, not red: red is kept for what is live.
            Label { Text("Not set up yet") } icon: { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange) }
        }
    }

    private var setupDetail: String {
        if cloud.setupStep != nil { return "Keep Screens open." }
        if let failed = cloud.setupFailedStep { return "Stopped at “\(failed.title)”. Nothing is made twice." }
        if cloud.settings.accountID == nil { return "Choose an account above." }
        if cloud.servicesInAccount == true { return "Press Set Up to join this Mac." }
        return "Press Set Up to finish."
    }

    @ViewBuilder private var joinSection: some View {
        Section {
            Text("Paste the invite link someone sent you from Invite a Device.")
                .font(.callout).foregroundStyle(.secondary)
            // The link carries the address and the code, so one box is enough. A bordered field with a placeholder,
            // because the grouped form's plain fields look like empty space.
            HStack {
                TextField("Invite link", text: Binding(get: { page.joinAddress }, set: { setPage(["join_address": $0]) }),
                          prompt: Text("https://…workers.dev/#join=ABC-123"))
                    .labelsHidden().textFieldStyle(.roundedBorder)
                    .onSubmit { if !page.joinAddress.isEmpty { perform("join_cloud", ["address": page.joinAddress, "code": page.joinCode]) } }
                Button("Join") { perform("join_cloud", ["address": page.joinAddress, "code": page.joinCode]) }
                    .disabled(page.joinAddress.isEmpty)
            }
        } header: { Text("Join with an invite") }
    }

    // MARK: Sync

    @ViewBuilder private var syncSection: some View {
        Section {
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
                Text("Edits wait on this Mac until you resume.")
            }
        } header: { Text("Syncing") }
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
        return cloud.settings.workspaceID == nil ? "Open a workspace to sync it." : "Waiting to connect."
    }

    // MARK: Workspaces

    @ViewBuilder private var workspacesSection: some View {
        Section {
            workspaceRow(name: "This Mac only", detail: "Never syncs.", open: cloud.settings.workspaceID == nil) {
                perform("open_workspace", ["workspace_id": "this_mac"])
            }
            ForEach(cloud.workspaces) { workspace in
                workspaceRow(name: workspace.name, detail: nil, open: workspace.id == cloud.settings.workspaceID) {
                    perform("open_workspace", ["workspace_id": workspace.id])
                }
                .contextMenu {
                    Button("Rename…") { setPage(["prompt": "rename_workspace", "prompt_target": workspace.id]) }
                    Button("Delete…", role: .destructive) { setPage(["prompt": "delete_workspace", "prompt_target": workspace.id]) }
                }
            }
            Button("New Workspace…") { setPage(["prompt": "new_workspace"]) }
        } header: {
            Text("Workspaces")
        } footer: {
            Text("Right-click to rename or delete. What's live stays live when you switch.")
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
                        Text("Send the link to the volunteer to paste in Settings › Cloud, or scan the code for Screens Web.")
                            .font(.callout).foregroundStyle(.secondary)
                        Text(code.link).font(.callout).textSelection(.enabled)
                        Button("Copy Link") { perform("copy_join_link") }
                        Text("Works once, until \(code.expires.formatted(date: .omitted, time: .shortened)).").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if cloud.settings.owner { Button("Invite a Device…") { perform("create_join_code") } }
            // This computer first, with its name editable here.
            LabeledContent {
                Text("This computer").foregroundStyle(.secondary)
            } label: {
                TextField("Name", text: $computerName).labelsHidden().frame(maxWidth: 260)
                    .onSubmit { perform("set_computer_name", ["name": computerName]) }
                Text(cloud.settings.owner ? "Computer · Signed in" : "Computer · Invited")
            }
            ForEach(cloud.devices.filter { $0.id != cloud.settings.deviceID }) { device in
                LabeledContent {
                    Button("Remove…") { setPage(["prompt": "remove_device", "prompt_target": device.id]) }
                } label: {
                    Text(device.name)
                    Text([device.kind == "browser" ? "Browser" : "Computer", device.owner ? "Signed in" : "Invited"].joined(separator: " · "))
                }
            }
        } header: {
            Text("Devices")
        } footer: {
            if cloud.settings.owner { Text("Invite volunteers who shouldn't have the church's Cloudflare login. Anyone with the login just signs in.") }
        }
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

    // MARK: Screens on your computers

    @ViewBuilder private var displaysSection: some View {
        Section {
            if displays.computers.isEmpty {
                Text("Screens appear once Screens opens on each computer.").foregroundStyle(.secondary)
            }
            ForEach(displays.computers) { computer in
                DisclosureGroup(isExpanded: Binding(get: { page.expandedComputerIDs.contains(computer.id) }, set: { open in
                    let others = page.expandedComputerIDs.filter { $0 != computer.id }
                    setPage(["expanded_computer_ids": open ? others + [computer.id] : others])
                })) {
                    ForEach(computer.displays) { display in
                        ScreenRow(display: display, outputs: store.outputs.filter { $0.assignedScreen == display.id }.map(\.name), perform: perform)
                    }
                } label: {
                    Text(computer.name + (computer.id == cloud.settings.computerID ? " (this computer)" : ""))
                }
                .contextMenu {
                    if computer.id != cloud.settings.computerID {
                        Button("Remove from List", role: .destructive) { perform("remove_cloud_computer", ["computer_id": computer.id]) }
                    }
                }
            }
        } header: {
            Text("Screens on your computers")
        } footer: {
            Text("Assign outputs to these screens in Settings › Displays.")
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

/// One remembered screen, with its name, size and connection, and the outputs assigned to it.
private struct ScreenRow: View {
    let display: KnownScreen
    let outputs: [String]
    let perform: (String, JSONRecord) -> Void
    @State private var name = ""

    var body: some View {
        LabeledContent {
            HStack {
                TextField("Name", text: $name).labelsHidden().frame(maxWidth: 180)
                    .onSubmit { perform("rename_screen", ["screen_id": display.id, "name": name]) }
                Button("Forget") { perform("forget_screen", ["screen_id": display.id]) }
            }
        } label: {
            Text(display.name)
            Text([display.systemName, "\(display.width)×\(display.height)", display.connected ? "Connected" : "Not connected",
                  outputs.isEmpty ? nil : "Shows " + outputs.joined(separator: ", ")].compactMap { $0 }.joined(separator: " · "))
        }
        .onAppear { name = display.name }
    }
}

/// A System Settings row: the name, with its help underneath in secondary text, on the left and the control
/// centered against both on the right. Grouped forms otherwise line the control up with the name's first line.
struct SettingsRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if #available(macOS 15, *) {
                    // The first line is the name; any lines after it are help, in smaller secondary text.
                    Group(subviews: configuration.label) { lines in
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                            if index == 0 { line } else { line.font(.callout).foregroundStyle(.secondary) }
                        }
                    }
                } else {
                    configuration.label
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            configuration.content
        }
    }
}

/// One step of the setup checklist in Settings › Cloud: checked when done, spinning while it runs, marked when it
/// stopped, and dimmed while it waits.
struct SetupStepRow: View {
    let step: CloudSetupStep
    let state: String
    let detail: String?

    var body: some View {
        HStack(spacing: 10) {
            Group {
                switch state {
                case "done": Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case "working": ProgressView().controlSize(.small)
                case "failed": Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                default: Image(systemName: "circle").foregroundStyle(.tertiary)
                }
            }
            .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title).foregroundStyle(state == "waiting" ? .secondary : .primary)
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(state == "done" ? "Done" : state == "working" ? "In progress" : state == "failed" ? "Stopped" : "Not started")
    }
}
