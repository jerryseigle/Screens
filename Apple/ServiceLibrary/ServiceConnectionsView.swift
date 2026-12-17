import SwiftUI
import AuthenticationServices

// Register additional service-plan providers here when they publish a supported import API.
// MultiTracks / Playback and Loop Community / Prime will need their own sign-in and
// plan mappers. Their plans should enter the service library through import_service.
struct ServiceConnectionsView: View {
    @ObservedObject var store: StudioStore
    var onFinish: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.webAuthenticationSession) private var authentication
    @ObservedObject private var account = PlanningCenterConnection.shared
    @Environment(\.openURL) private var openURL
    @Environment(\.inSettingsWindow) private var inSettingsWindow
    @State private var applicationID = ""
    @State private var secret = ""
    @State private var task: Task<Void, Never>?

    private var clientID: String { account.publicClientID }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DeskHeading(title: "Connections", symbol: "link",
                        detail: "Connect a planning account to bring its service orders into your library.", done: finish)
            // Settings shows Planning Center's steps as pages of their own.
            if account.browser.page != .connection && account.connected && !inSettingsWindow {
                PlanningCenterImportView(store: store, onFinish: finish)
            } else {
                DeskPageColumn(maxWidth: 620) {
                        Text("Service planning").font(Desk.font(size: 13, weight: .semibold))
                        VStack(alignment: .leading, spacing: 16) {
                            HStack(spacing: 12) {
                                DeskSymbolTile(symbol: "calendar", size: 42)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Planning Center Services").font(Desk.font(size: 15, weight: .semibold))
                                    DeskPill(text: account.connected ? "Connected" : "Disconnected",
                                             color: account.connected ? Desk.next : Desk.quiet)
                                }
                            }
                            DeskRule()
                            if account.connected {
                                Text("Choose a plan to import or refresh a service you already prepared.")
                                    .font(.callout).foregroundStyle(Desk.secondary)
                                ViewThatFits(in: .horizontal) {
                                    HStack { browseButton; disconnectButton }
                                    VStack(alignment: .leading) { browseButton; disconnectButton }
                                }
                            } else {
                                if clientID.isEmpty || account.editingSetup { setup }
                                Button {
                                    do { try store.perform("request_planning_sign_in") }
                                    catch { account.setupIssue = error.localizedDescription }
                                } label: {
                                    Label("Sign in with Planning Center", systemImage: "arrow.up.forward.square")
                                }.buttonStyle(DeskControl(primary: true)).disabled(!account.canSignIn)
                                if !clientID.isEmpty && !account.editingSetup && account.bundledClientID.isEmpty {
                                    Button("Edit sign-in setup") {
                                        setForm(["editing_public_id": true])
                                    }.buttonStyle(.plain).foregroundStyle(Desk.accent).font(.caption)
                                }
                                // Planning Center allows personal tokens only for a church's own tools, so builds that carry
                                // Screens' registered app offer the browser sign-in alone.
                                if account.bundledClientID.isEmpty {
                                DisclosureGroup("Use a personal access token", isExpanded: Binding(get: { account.showingToken }, set: { setForm(["show_personal_token": $0]) })) {
                                    tokenFields.padding(.top, 10)
                                }.font(.callout.weight(.medium))
                                }
                            }
                            if account.setupWorking || account.connectingToken || account.browserLoading || account.restoringSignIn { ProgressView().progressViewStyle(.linear) }
                            if let issue = account.setupIssue ?? account.browserIssue { Text(issue).font(.callout).foregroundStyle(Desk.live).textSelection(.enabled) }
                        }.frame(maxWidth: .infinity, alignment: .leading).deskCard(padding: 18)
                }
            }
        }.foregroundStyle(Desk.primary).tint(Desk.accent)
            .onChange(of: account.browserSignIn, initial: true) { _, phase in
                if phase == .requested, !account.setupWorking, let id = account.beginBrowserSignIn() { signIn(id) }
            }
            .onChange(of: account.setupWorking) { _, busy in
                if !busy, let id = account.beginBrowserSignIn() { signIn(id) }
            }
            .onChange(of: account.accountLink?.id, initial: true) { _, _ in
                if let url = account.takeAccountLink() { openURL(url) }
            }
            .onChange(of: applicationID) { _, _ in stageToken() }
            .onChange(of: secret) { _, _ in stageToken() }
            .onChange(of: account.connected) { _, connected in
                if connected { applicationID = ""; secret = "" }
            }
            .onDisappear { task?.cancel(); secret = ""; account.stageToken(nil) }
    }

    private var browseButton: some View {
        Button { perform { try await store.performAsync("set_planning_browser", ["page": "service_types"]) } } label: { Label("Browse plans", systemImage:"calendar") }.buttonStyle(DeskControl(primary:true))
    }

    private var disconnectButton: some View {
        Button("Disconnect") {
            do { try store.perform("disconnect_planning_center"); account.setupIssue = nil }
            catch { account.setupIssue = error.localizedDescription }
        }.buttonStyle(DeskControl())
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Set up browser sign-in").font(.subheadline.bold())
            Text("Enter the client ID of your registered public Planning Center app. Use this callback address when registering it.")
                .font(.caption).foregroundStyle(Desk.secondary)
            Text(PlanningCenterAuthorization.callback).font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
            TextField("Public client ID", text: Binding(get: { account.draftClientID }, set: { setForm(["public_id_draft": $0]) })).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            Button("Save sign-in setup") {
                do {
                    try store.perform("set_planning_public_client_id", ["public_client_id": account.draftClientID])
                } catch { account.setupIssue = error.localizedDescription }
            }.buttonStyle(DeskControl()).disabled(!account.canSaveSetup)
            accountPage("Manage Planning Center applications", page: .applications)
        }
    }

    private var tokenFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("For a private connection to one church, enter a personal token. Credentials are kept for this app session.")
                .font(.caption).foregroundStyle(Desk.secondary)
            TextField("Application ID", text: $applicationID).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            SecureField("Token secret", text: $secret).textFieldStyle(.roundedBorder)
            Button("Connect token") {
                perform {
                    try await store.performAsync("connect_planning_personal_token")
                }
            }.buttonStyle(DeskControl()).disabled(!account.canConnectToken)
            accountPage("Manage personal access tokens", page: .personalTokens)
        }
    }

    private func accountPage(_ title: String, page: PlanningCenterConnection.AccountPage) -> some View {
        Button(title) {
            do { try store.perform("open_planning_account_page", ["page": page.rawValue]) }
            catch { account.setupIssue = error.localizedDescription }
        }.buttonStyle(.plain).font(.caption).foregroundStyle(Desk.accent)
    }

    private func setForm(_ fields: JSONRecord) {
        do { try store.perform("set_planning_setup_form", fields) }
        catch { account.setupIssue = error.localizedDescription }
    }

    private func stageToken() {
        account.stageToken(try? PlanningCenterClient(applicationID: applicationID, secret: secret))
    }

    private func signIn(_ id: UUID) {
        perform {
            do {
                let request = try PlanningCenterAuthorization(clientID: clientID)
                let callback = try await authentication.authenticate(using: request.url, callbackURLScheme: PlanningCenterAuthorization.callbackScheme)
                let client = try await request.complete(callbackURL: callback)
                try Task.checkCancellation()
                _ = try await account.connect(client, using: store, browserRequest: id)
            } catch {
                let cancelled = Task.isCancelled || (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
                account.finishBrowserSignIn(id, cancelled: cancelled)
                throw error
            }
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !account.setupWorking else { return }
        account.setupWorking = true; account.setupIssue = nil
        task = Task { @MainActor in
            defer { account.setupWorking = false }
            do { try await action() }
            catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin { }
            catch { if !Task.isCancelled { account.setupIssue = error.localizedDescription } }
        }
    }

    private func finish() { if let onFinish { onFinish() } else { dismiss() } }
}
