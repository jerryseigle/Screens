import SwiftUI

/// Settings › Cloud. Signed out, it offers Create Account and Sign In, which open the person's own browser. Signed in,
/// the Account tab shows the church, who is signed in and the storage used, and the Workspaces tab shows syncing and the
/// workspaces. People, computers, storage and billing are on the website. Every control runs a command from CloudCommands
/// or ScreenChoices.
struct CloudSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var account = CloudAccount.shared
    @ObservedObject private var workspaces = Workspaces.shared
    @ObservedObject private var sync = WorkspaceSync.shared
    @ObservedObject private var media = CloudMedia.shared
    @ObservedObject private var choices = ScreenChoices.shared

    private var page: ScreenChoices.CloudPage { choices.cloudPage }
    private func setPage(_ args: JSONRecord) { run("set_cloud_page", args) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                DeskTab(title: "Account", active: page.tab == "account") { setPage(["tab": "account"]) }
                DeskTab(title: "Workspaces", active: page.tab == "workspaces") { setPage(["tab": "workspaces"]) }
            }
            .deskTabTrack()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Cloud tabs")
            .padding(.top, 12)
            Form {
                if page.tab == "workspaces" { workspacesTab } else { accountTab }
            }
            .formStyle(.grouped)
        }
        .labeledContentStyle(SettingsRowStyle())
        .task { checkAccount() }
        #if os(macOS)
        // Coming back from the website, where the plan, the name or a role may have changed.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in checkAccount() }
        #endif
        .modifier(CloudPrompts(store: store, setPage: setPage))
        .alert(account.problem?.title ?? "", isPresented: Binding(get: { account.problem != nil }, set: { if !$0 { run("dismiss_cloud_problem", [:]) } })) {
            Button("OK") { run("dismiss_cloud_problem", [:]) }
        } message: {
            Text(account.problem?.message ?? "")
        }
    }

    private func checkAccount() {
        if account.isSignedIn { store.dispatch("check_cloud_account", [:]) { _ in } }
    }

    /// Runs a command and shows any problem in an alert titled with what failed.
    private func perform(_ name: String, _ args: JSONRecord = [:], failure: String) {
        store.dispatch(name, args) { account.report($0, title: failure) }
    }

    // MARK: Account

    @ViewBuilder private var accountTab: some View {
        if account.settings.churchID == nil || account.settings.signInEnded { signedOut } else { signedIn }
    }

    @ViewBuilder private var signedOut: some View {
        Section {
            VStack(spacing: 12) {
                Image(systemName: "cloud").font(.system(size: 40, weight: .light)).foregroundStyle(.secondary)
                Text(account.settings.signInEnded ? "Sign in again" : "Your services on every computer").font(.title3.weight(.semibold))
                Text(account.settings.signInEnded
                     ? "This Mac was signed out of \(account.settings.churchName). Your edits are kept here and go out once you sign in."
                     : "Prepare anywhere and open it on any of your computers. Songs, slides and media stay the same everywhere.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if account.signingIn {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Finish signing in in your browser.").foregroundStyle(.secondary)
                        Button("Cancel") { run("cancel_cloud_sign_in", [:]) }
                    }
                } else {
                    HStack(spacing: 10) {
                        if !account.settings.signInEnded {
                            Button("Create Account") { perform("sign_in_to_cloud", ["create_account": true], failure: "Couldn't open the sign-in page") }
                        }
                        Button("Sign In") { perform("sign_in_to_cloud", failure: "Couldn't open the sign-in page") }.buttonStyle(.borderedProminent)
                    }
                    .controlSize(.large)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
        }
        if account.settings.signInEnded {
            Section { Button("Sign Out…") { setPage(["prompt": "sign_out"]) } }
        }
    }

    @ViewBuilder private var signedIn: some View {
        Section {
            LabeledContent {
                Button("Manage Account…") { perform("open_cloud_website", failure: "Couldn't open the website") }
            } label: {
                Text(account.settings.churchName)
                Text("People, computers, storage and billing are on the website.")
            }
            LabeledContent {
                Button("Sign Out…") { setPage(["prompt": "sign_out"]) }
            } label: {
                Text(account.settings.personName)
                Text([account.settings.personEmail, account.settings.role.capitalized].filter { !$0.isEmpty && $0 != account.settings.personName }.joined(separator: " · "))
            }
            SettingsLinkRow(page: .organizations, run: run)
        }
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Storage")
                    Spacer()
                    Text(storage).foregroundStyle(.secondary)
                }
                if account.limitBytes > 0 { ProgressView(value: min(1, Double(account.usedBytes) / Double(account.limitBytes))) }
                // Offered only when it helps. The rest of the time the plan is under Manage Account….
                if account.storageRunningLow {
                    HStack {
                        Text(media.storageFull ? "Storage is full, so new media stays on this Mac. Songs and slides still sync." : "You're running low on space for media.")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        if account.isOwner {
                            Button("Get More Storage…") { perform("open_cloud_website", ["page": "billing"], failure: "Couldn't open the website") }
                        } else {
                            Text("An owner can add more.").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        Section {
            LabeledContent {
                FormTextField(title: "Name", prompt: "Booth Mac", value: account.settings.computerName) { perform("set_computer_name", ["name": $0], failure: "Couldn't rename this Mac") }
                    .labelsHidden().multilineTextAlignment(.trailing).frame(maxWidth: 220)
            } label: {
                Text("This Mac's name")
                Text("How other computers and the website show it.")
            }
        }
    }

    private var storage: String {
        let used = account.usedBytes.formatted(.byteCount(style: .file))
        return account.limitBytes > 0 ? "\(used) of \(account.limitBytes.formatted(.byteCount(style: .file)))" : used
    }

    // MARK: Workspaces

    private var chosen: Workspace { workspaces.all.first { $0.id == page.selectedWorkspaceID } ?? workspaces.open }

    @ViewBuilder private var workspacesTab: some View {
        if workspaces.open.isCloud {
            Section {
                LabeledContent {
                    if account.settings.syncPaused {
                        Button("Resume") { perform("set_sync_paused", ["paused": false], failure: "Couldn't resume syncing") }
                    } else if sync.state != .signedOut {
                        HStack {
                            Button("Sync Now") { perform("sync_now", failure: "Couldn't sync") }.disabled(sync.state == .syncing)
                            Button("Pause") { perform("set_sync_paused", ["paused": true], failure: "Couldn't pause syncing") }
                        }
                    }
                } label: {
                    Label(sync.headline, systemImage: sync.symbol)
                    if let detail { Text(detail) }
                }
            }
        }
        Section {
            SettingsListBox(empty: "", removeTitle: "Remove", canRemove: chosen.id != Workspace.thisMacID && workspaces.opening == nil,
                            remove: { setPage(["prompt": "remove_workspace", "prompt_target": chosen.id]) }) {
                ForEach(workspaces.all) { workspace in
                    SettingsListRow(symbol: symbol(workspace), name: workspace.name, selected: workspace.id == chosen.id, status: status(workspace), statusIsLive: false) {
                        setPage(["selected_workspace_id": workspace.id])
                    }
                    .contextMenu { actions(workspace) }
                }
            } add: {
                Button { setPage(["prompt": "new_workspace"]) } label: { Label("New Workspace…", systemImage: "plus") }
                    .buttonStyle(.borderless).disabled(workspaces.opening != nil)
            } more: {
                Menu { actions(chosen) } label: { Label("More", systemImage: "ellipsis.circle") }
            }
            LabeledContent {
                if workspaces.opening != nil { ProgressView().controlSize(.small) }
                Button("Open") { perform("open_workspace", ["workspace_id": chosen.id], failure: "Couldn't open the workspace") }
                    .disabled(chosen.id == workspaces.openID || workspaces.opening != nil)
            } label: {
                Text(chosen.name)
                Text(explanation(chosen))
            }
        }
    }

    @ViewBuilder private func actions(_ workspace: Workspace) -> some View {
        Button("Open") { perform("open_workspace", ["workspace_id": workspace.id], failure: "Couldn't open the workspace") }
            .disabled(workspace.id == workspaces.openID || workspaces.opening != nil)
        if workspace.id != Workspace.thisMacID {
            Button("Rename…") { setPage(["prompt": "rename_workspace", "prompt_target": workspace.id]) }
            if !workspace.isCloud, account.isSignedIn {
                Button("Keep in the Cloud…") { setPage(["prompt": "keep_in_cloud", "prompt_target": workspace.id]) }
            }
            Divider()
            Button("Remove…") { setPage(["prompt": "remove_workspace", "prompt_target": workspace.id]) }
        }
    }

    private func symbol(_ workspace: Workspace) -> String {
        if workspace.id == Workspace.thisMacID { return "laptopcomputer" }
        if !workspace.isCloud { return "internaldrive" }
        return workspaces.isHere(workspace) ? "cloud" : "icloud.and.arrow.down"
    }

    private func status(_ workspace: Workspace) -> String? {
        if workspaces.opening == workspace.id { return workspaces.isHere(workspace) ? "Opening…" : "Downloading…" }
        var parts: [String] = []
        if workspace.id == workspaces.openID { parts.append("Open") }
        if workspace.isCloud {
            parts.append(workspace.byteCount.formatted(.byteCount(style: .file)))
            if let changed = workspace.changedAt { parts.append(changed.formatted(.relative(presentation: .named))) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func explanation(_ workspace: Workspace) -> String {
        if workspace.id == Workspace.thisMacID { return "This computer's own library. It never goes to the cloud." }
        if !workspace.isCloud { return "Only on this Mac." }
        if workspace.unsent > 0, workspace.id != workspaces.openID { return "Some edits made here aren't in the cloud yet. Open it to send them." }
        return workspaces.isHere(workspace) ? "In the cloud and on this Mac, so it opens without the internet." : "In the cloud. It downloads when you open it."
    }

    private var detail: String? {
        if let message = sync.message { return message }
        let last = sync.lastSynced.map { "Last synced \($0.formatted(date: .omitted, time: .shortened))" }
        return [sync.state == .upToDate ? media.readiness : nil, last].compactMap { $0 }.first
    }
}

extension WorkspaceSync {
    /// How syncing stands in a few words, with its icon, as Settings › Cloud and the Service panel show it.
    var headline: String {
        switch state {
        case .upToDate: pendingCount > 0 ? "\(pendingCount) changes waiting to sync" : "Up to date"
        case .syncing: "Syncing…"
        case .offline: "Offline. Edits are kept here"
        case .paused: "Paused. Edits are kept here"
        case .signedOut: "Signed out. Edits are kept here"
        case .off: "Not syncing"
        }
    }

    var symbol: String {
        switch state {
        case .upToDate: pendingCount > 0 ? "arrow.triangle.2.circlepath" : "checkmark.icloud"
        case .syncing: "arrow.triangle.2.circlepath"
        case .offline, .signedOut: "exclamationmark.icloud"
        case .paused, .off: "pause.circle"
        }
    }
}

/// The questions Settings › Cloud asks: the New workspace sheet, renaming, keeping a workspace in the cloud, removing one
/// and signing out. finish_cloud_prompt answers each of them.
private struct CloudPrompts: ViewModifier {
    @ObservedObject var store: StudioStore
    let setPage: (JSONRecord) -> Void
    @ObservedObject private var account = CloudAccount.shared
    @ObservedObject private var workspaces = Workspaces.shared
    @ObservedObject private var choices = ScreenChoices.shared

    private var page: ScreenChoices.CloudPage { choices.cloudPage }
    private var target: Workspace? { page.promptTarget.flatMap(workspaces.find) }

    private func isOpen(_ prompt: String) -> Binding<Bool> {
        Binding(get: { page.prompt == prompt }, set: { if !$0, page.prompt == prompt { setPage(["prompt": "none"]) } })
    }

    /// For alerts: macOS closes an alert before it runs the button that was pressed, so closing must not forget the
    /// question. Every button, Cancel included, answers it instead.
    private func asks(_ prompt: String) -> Binding<Bool> {
        Binding(get: { page.prompt == prompt }, set: { _ in })
    }

    private func answer(_ answer: String, failure: String = "") {
        store.dispatch("finish_cloud_prompt", ["answer": answer]) { account.report($0, title: failure) }
    }

    private var name: Binding<String> { Binding(get: { page.promptName }, set: { setPage(["prompt_name": $0]) }) }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: isOpen("new_workspace")) { newWorkspace }
            .alert("Rename workspace", isPresented: asks("rename_workspace")) {
                TextField("Name", text: name)
                Button("Rename") { answer("confirm", failure: "Couldn't rename the workspace") }
                Button("Cancel", role: .cancel) { answer("cancel") }
            }
            .alert("Keep \(target?.name ?? "") in the cloud?", isPresented: asks("keep_in_cloud")) {
                Button("Keep in the Cloud") { answer("confirm", failure: "Couldn't move it to the cloud") }
                Button("Cancel", role: .cancel) { answer("cancel") }
            } message: {
                Text("Everyone at \(account.settings.churchName) can open it on their computers. It opens here and starts uploading.")
            }
            .alert(target?.isCloud == true ? "Remove \(target?.name ?? "")?" : "Delete \(target?.name ?? "")?", isPresented: asks("remove_workspace")) {
                if target?.isCloud == true {
                    Button("Remove from This Mac") { answer("confirm", failure: "Couldn't remove the workspace") }
                    if account.isOwner { Button("Delete for Everyone", role: .destructive) { answer("delete_for_everyone", failure: "Couldn't delete the workspace") } }
                } else {
                    Button("Delete", role: .destructive) { answer("confirm", failure: "Couldn't delete the workspace") }
                }
                Button("Cancel", role: .cancel) { answer("cancel") }
            } message: {
                Text(removal)
            }
            .alert("Sign out of \(account.settings.churchName)?", isPresented: asks("sign_out")) {
                Button("Sign Out") { answer("confirm", failure: "Couldn't sign out") }
                Button("Cancel", role: .cancel) { answer("cancel") }
            } message: {
                Text("This Mac goes back to its own library. Cloud workspaces stay in the cloud, and other computers carry on.")
            }
    }

    private var removal: String {
        guard let target, target.isCloud else { return "It is only on this Mac, so its services, slides and songs are gone for good." }
        let unsent = target.id == workspaces.openID ? WorkspaceSync.shared.pendingCount : target.unsent
        return (unsent > 0 ? "\(unsent) changes made here aren't in the cloud yet and would be lost. " : "")
            + "Removing it from this Mac keeps it in the cloud, and you can open it again later."
            + (account.isOwner ? " Deleting it for everyone can't be undone." : "")
    }

    private var newWorkspace: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("New workspace").font(.headline).padding([.horizontal, .top], 20)
            Form {
                TextField("Name", text: name, prompt: Text("Sunday Services"))
                Picker("Start with", selection: Binding(get: { page.startFrom }, set: { setPage(["start_from": $0]) })) {
                    Text("An empty workspace").tag(Workspaces.Start.empty.rawValue)
                    Text("A copy of \(workspaces.open.name)").tag(Workspaces.Start.thisLibrary.rawValue)
                }
                Toggle(isOn: Binding(get: { page.inCloud }, set: { setPage(["in_cloud": $0]) })) {
                    Text("Keep in the cloud")
                    Text(account.isSignedIn ? "Everyone at \(account.settings.churchName) can open it." : "Sign in on the Account tab first.")
                }
                .disabled(!account.isSignedIn)
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { answer("cancel") }.keyboardShortcut(.cancelAction)
                Button("Create") { answer("confirm", failure: "Couldn't make the workspace") }.keyboardShortcut(.defaultAction)
                    .disabled(page.promptName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 440, height: 290)
    }
}

/// Settings › Cloud › Switch Organization, opened from its row on the Account tab: every organization the person signed
/// in here belongs to, with Switch beside the others. Switching asks first, because the open workspace closes. Every
/// control runs a command from CloudCommands or ScreenChoices.
struct CloudOrganizationsSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var account = CloudAccount.shared
    @ObservedObject private var choices = ScreenChoices.shared

    private var page: ScreenChoices.CloudPage { choices.cloudPage }

    var body: some View {
        Form {
            if !account.isSignedIn {
                Section { Text("Sign in on the Account tab first.").foregroundStyle(.secondary) }
            } else {
                Section {
                    if account.organizations.isEmpty {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Loading your organizations…").foregroundStyle(.secondary) }
                    }
                    ForEach(account.organizations) { organization in
                        LabeledContent {
                            if organization.current {
                                Text("This Mac is in it").foregroundStyle(.secondary)
                            } else if account.switchingTo == organization.id {
                                ProgressView().controlSize(.small)
                            } else {
                                Button("Switch") { run("set_cloud_page", ["prompt": "switch_organization", "prompt_target": organization.id]) }
                                    .disabled(account.switchingTo != nil)
                            }
                        } label: {
                            Text(organization.name)
                            Text(organization.role == "owner" ? "Owner" : "Editor")
                        }
                    }
                } footer: {
                    Text("This Mac works in one organization at a time, with its workspaces and Bibles. Anyone added to another organization by email can switch to it here.")
                }
            }
        }
        .formStyle(.grouped)
        .task { if account.isSignedIn { store.dispatch("list_cloud_organizations", [:]) { account.report($0, title: "Couldn't read your organizations") } } }
        // macOS closes an alert before it runs the button that was pressed, so every button answers it instead.
        .alert("Switch to \(page.promptName)?", isPresented: Binding(get: { page.prompt == "switch_organization" }, set: { _ in })) {
            Button("Switch") { answer("confirm") }
            Button("Cancel", role: .cancel) { answer("cancel") }
        } message: {
            Text("This Mac sends its last edits and leaves \(account.settings.churchName): its workspaces close here and its Bibles come off this Mac. Then \(page.promptName)'s workspaces and Bibles are available. What is live on each display stays live.")
        }
        .alert(account.problem?.title ?? "", isPresented: Binding(get: { account.problem != nil }, set: { _ in })) {
            Button("OK") { run("dismiss_cloud_problem", [:]) }
        } message: {
            Text(account.problem?.message ?? "")
        }
    }

    private func answer(_ answer: String) {
        store.dispatch("finish_cloud_prompt", ["answer": answer]) { account.report($0, title: "Couldn't switch organization") }
    }
}
