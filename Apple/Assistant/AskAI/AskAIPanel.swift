import SwiftUI

/// The Ask AI panel beside the slides, and a page on iPhone. Nothing in it reaches a display except through commands.
struct AskAIPanel: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    @ObservedObject private var ai = AskAI.shared
    @ObservedObject private var chat = ChatAppSettings.shared
    @ObservedObject private var signIn = ChatGPTSignIn.shared
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Label("Ask AI", systemImage: "sparkles").font(Desk.font(size: 14, weight: .semibold)).foregroundStyle(Desk.primary)
                    .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                    .overlay { if !PhoneLayout.isPhone { AskAIHandle().help("Drag to the other side of Display, or away to its own window.") } }
                Menu {
                    Button { run("clear_ask_ai", [:]) } label: { MenuPictureLabel("New conversation", systemImage: "square.and.pencil") }.disabled(ai.entries.isEmpty)
                    if !chat.name.isEmpty { Button { run("open_chat_app", [:]) } label: { MenuPictureLabel("Open \(chat.name)", systemImage: "arrow.up.forward.app") } }
                    if !PhoneLayout.isPhone { Divider(); AskAIPlaceMenu(run: run) }
                    Divider()
                    Button { run("open_settings", ["page": SettingsPage.ai.rawValue]) } label: { MenuPictureLabel("AI Settings…", systemImage: "gearshape") }
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.button).menuIndicator(.hidden).buttonStyle(DeskIconButton(size: 26)).deskIcon("More for Ask AI")
                Button { run("show_ask_ai", ["visible": false]) } label: { Image(systemName: "xmark") }
                    .buttonStyle(DeskIconButton(size: 26)).deskIcon("Close Ask AI")
            }
            .padding(.leading, 14).padding(.trailing, 8).padding(.top, 10).padding(.bottom, 6)
            if ai.service.map({ !ai.isReady($0) }) ?? true { setup } else { conversation }
        }
        .foregroundStyle(Desk.primary)
        .accessibilityIdentifier("ask-ai-panel")
    }

    private var setup: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "sparkles").font(Desk.font(size: 26)).foregroundStyle(Desk.accent)
            Text("Ask for anything in Screens").font(Desk.font(size: 14, weight: .semibold))
            Text("Choose the AI that answers. You can change it in Settings › AI.").font(Desk.font(size: 12)).foregroundStyle(Desk.secondary)
            ChatGPTButton(run: run)
            if OnDeviceAI.isReady { Button("Use Apple Intelligence") { run("set_ask_ai", ["service": "on_device"]) }.buttonStyle(DeskControl()) }
            Button("Use an API key or a local model…") { run("open_settings", ["page": SettingsPage.ai.rawValue]) }.buttonStyle(DeskControl())
            Spacer()
        }
        .multilineTextAlignment(.center).padding(.horizontal, 16).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var conversation: some View {
        VStack(spacing: 0) {
            ScrollViewReader { page in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if ai.entries.isEmpty {
                            Text("Type or say what you want, such as “Show John 3:16”, “Make a countdown for 10 minutes” or “Put the chorus lyrics in yellow”.")
                                .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary).padding(.top, 6)
                        }
                        ForEach(ai.entries) { line($0).id($0.id) }
                        if ai.isWorking, ai.approval == nil { ProgressView().controlSize(.small).id("working").accessibilityLabel("Working") }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 6)
                }
                .onChange(of: ai.entries) { page.scrollTo(ai.entries.last?.id, anchor: .bottom) }
            }
            if let approval = ai.approval {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Allow this?").font(Desk.font(size: 12, weight: .semibold))
                    Text(approval.title).font(Desk.font(size: 12)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Don't allow") { run("answer_ask_ai", ["allow": false]) }.buttonStyle(DeskControl())
                        Button("Allow") { run("answer_ask_ai", ["allow": true]) }.buttonStyle(DeskControl(primary: true))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).deskCard(padding: 12).padding(.horizontal, 10).padding(.bottom, 8)
            }
            if signIn.showsNotice, ai.service == .chatgpt {
                HStack {
                    Text("You're using your ChatGPT plan.").font(Desk.font(size: 12))
                    Spacer()
                    Button("OK") { run("dismiss_ask_ai_notice", [:]) }.buttonStyle(DeskControl())
                }.deskCard(padding: 10).padding(.horizontal, 10).padding(.bottom, 8)
            }
            if ai.isListening || ai.listenProblem != nil {
                Text(ai.listenProblem ?? (ai.saying.isEmpty ? "Listening…" : ai.saying)).font(Desk.font(size: 12)).foregroundStyle(ai.listenProblem == nil ? Desk.accent : Desk.warning)
                    .lineLimit(3).truncationMode(.head).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.bottom, 6)
            }
            HStack(alignment: .bottom, spacing: 6) {
                TextField("Ask for anything", text: Binding(get: { ai.draft }, set: { run("set_ask_ai_draft", ["text": $0]) }), axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...5).font(Desk.font(size: 12.5)).focused($typing).padding(.vertical, 6)
                    .onSubmit(send)
                Button { run("listen_to_ask_ai", ["on": !ai.isListening]) } label: { Image(systemName: ai.isListening ? "mic.fill" : "mic") }
                    .buttonStyle(DeskIconButton(size: 28, active: ai.isListening)).deskIcon(ai.isListening ? "Stop listening" : "Talk to Ask AI")
                if ai.isWorking {
                    Button { run("stop_ask_ai", [:]) } label: { Image(systemName: "stop.fill") }.buttonStyle(DeskIconButton(size: 28)).deskIcon("Stop")
                } else {
                    Button(action: send) { Image(systemName: "arrow.up") }.buttonStyle(DeskIconButton(size: 28)).deskIcon("Send")
                        .disabled(ai.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(.leading, 12).padding(.trailing, 5).padding(.vertical, 3).background(.white.opacity(0.06), in: Desk.cardShape)
            .overlay { Desk.cardShape.strokeBorder(Desk.edge, lineWidth: 1).allowsHitTesting(false) }
            .padding(.horizontal, 10)
            HStack(spacing: 4) {
                Text(ai.service == .chatgpt ? "Using ChatGPT plan" : ai.service?.title ?? "")
                if ai.service == .chatgpt { Button("Manage usage") { run("open_ask_ai_page", ["page": "usage"]) }.buttonStyle(.plain).foregroundStyle(Desk.accent) }
                else { Button("Change…") { run("open_settings", ["page": SettingsPage.ai.rawValue]) }.buttonStyle(.plain).foregroundStyle(Desk.accent) }
                Spacer(minLength: 0)
            }
            .font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary).padding(.horizontal, 14).padding(.top, 5).padding(.bottom, 10)
        }
        .onAppear { typing = !PhoneLayout.isPhone }
    }

    private func send() {
        guard !ai.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        run("ask_ai", [:])
        typing = true
    }

    @ViewBuilder private func line(_ entry: AskAI.Entry) -> some View {
        switch entry.kind {
        case .asked:
            Text(entry.text).font(Desk.font(size: 12.5)).padding(.horizontal, 11).padding(.vertical, 7).background(Desk.selected, in: Desk.cardShape)
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 28)
        case .answer:
            Text((try? AttributedString(markdown: entry.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(entry.text))
                .font(Desk.font(size: 12.5)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        case .done:
            Label { Text(entry.text).foregroundStyle(Desk.secondary) } icon: { Image(systemName: "checkmark").foregroundStyle(Desk.next) }.font(Desk.font(size: 11.5))
        case .problem:
            Label { Text(entry.text).foregroundStyle(Desk.secondary).textSelection(.enabled) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(Desk.warning) }.font(Desk.font(size: 12))
        }
    }
}

/// Continue with ChatGPT, which becomes Cancel while the browser is open.
struct ChatGPTButton: View {
    /// Signing in from Ask AI also makes ChatGPT the AI that answers there.
    var answersAskAI = true
    let run: DeskRun
    @ObservedObject private var signIn = ChatGPTSignIn.shared

    var body: some View {
        VStack(spacing: 6) {
            Button(signIn.isWaiting ? "Cancel sign-in" : "Continue with ChatGPT") { run("sign_in_to_chatgpt", ["answer_ask_ai": answersAskAI]) }.buttonStyle(DeskControl(primary: !signIn.isWaiting))
            if signIn.isWaiting { Text("Finish signing in on the page that opened.").font(Desk.font(size: 11)).foregroundStyle(Desk.secondary) }
        }
    }
}

/// A saved API key: dots that can't be typed over, with Update to change it. The key itself is never shown.
struct SavedKeyControl: View {
    let saved: Bool
    /// The key was saved here, so it can be removed here.
    let removable: Bool
    var getKey: (() -> Void)?
    let save: (String) -> Void
    /// A key is a secret, so it stays in the field until it is saved, and no command shows it.
    @State private var key = ""
    @State private var updating = false

    var body: some View {
        HStack(spacing: 8) {
            if saved, !updating {
                Text("••••••••••••").foregroundStyle(Desk.secondary).accessibilityLabel("Key saved")
                Button("Update…") { updating = true }.buttonStyle(DeskControl())
                if removable { Button("Remove") { save("") }.buttonStyle(DeskControl()) }
            } else {
                SecureField(saved ? "Paste the new key" : "Paste a key", text: $key).textFieldStyle(.roundedBorder).frame(width: 180).onSubmit(commit)
                if !key.isEmpty { Button("Save", action: commit).buttonStyle(DeskControl(primary: true)) }
                else if updating { Button("Cancel") { updating = false }.buttonStyle(DeskControl()) }
                else if let getKey { Button("Get a key…", action: getKey).buttonStyle(DeskControl()) }
            }
        }
    }

    private func commit() {
        guard !key.isEmpty else { return }
        save(key)
        key = ""
        updating = false
    }
}

/// What an AI service needs before it can answer: a ChatGPT sign-in, a key, or where a model on the network is. Settings ›
/// AI and Settings › Director › AI Engine show the same rows, and what is set up in one is set up in the other.
struct AIServiceSetup: View {
    let service: AskAIService
    var answersAskAI = true
    let run: DeskRun
    @ObservedObject private var ai = AskAI.shared
    @ObservedObject private var signIn = ChatGPTSignIn.shared

    var body: some View {
        if service == .chatgpt {
            SettingRow(title: "Account", detail: signIn.isSignedIn ? signIn.email ?? "Signed in" : "Plus and Pro plans can be used in other apps.") {
                if signIn.isSignedIn {
                    HStack {
                        Button("Manage usage") { run("open_ask_ai_page", ["page": "usage"]) }.buttonStyle(DeskControl())
                        Button("Sign out") { run("sign_out_of_chatgpt", [:]) }.buttonStyle(DeskControl())
                    }
                } else { ChatGPTButton(answersAskAI: answersAskAI, run: run) }
            }
        }
        if service == .onDevice, let problem = OnDeviceAI.problem { SettingRow(title: "Not ready", detail: problem) { EmptyView() } }
        if service == .local {
            SettingRow(title: "Address", detail: "Ollama uses http://localhost:11434/v1 and LM Studio http://localhost:1234/v1.") {
                CommitField(prompt: "Address", value: ai.address, commit: { run("set_ask_ai", ["address": $0]) }).frame(width: 240)
            }
        }
        if service.takesKey {
            SettingRow(title: "API key", detail: detail) {
                SavedKeyControl(saved: service.key != nil, removable: service.hasOwnKey, getKey: service.keyPage == nil ? nil : { run("open_ask_ai_page", ["page": "key", "service": service.rawValue]) }) {
                    run("set_ai_key", ["service": service.rawValue, "key": $0])
                }.id(service)
            }
        }
    }

    private var detail: String {
        let shared = DirectorSetup.isOnScreen ? "Ask AI, Director and Pictures share it." : "Ask AI and Pictures share it."
        if service.key == nil { return service == .local ? "Most local models need none." : "Kept in the Keychain on this \(SystemWords.device). \(shared)" }
        return service.hasOwnKey ? "Saved. \(shared)" : "Uses the key saved in Pictures."
    }
}

/// The Ask AI part of Settings › AI: which AI answers, its sign-in or key, and its model.
struct AskAISettings: View {
    let run: DeskRun
    @ObservedObject private var ai = AskAI.shared
    @ObservedObject private var signIn = ChatGPTSignIn.shared

    var body: some View {
        DeskSection(title: "Ask AI", detail: "The AI that answers in the Ask AI panel. It runs Screens' own commands, and Undo works as usual.") {
            VStack(alignment: .leading, spacing: 4) {
                SettingRow(title: "Answered by", detail: ai.service?.detail ?? "Choose an AI to start.") {
                    Picker("", selection: Binding(get: { ai.chosen?.rawValue ?? "automatic" }, set: { run("set_ask_ai", ["service": $0]) })) {
                        Text(ai.chosen == nil && ai.service != nil ? "Automatic (\(ai.service!.title))" : "Automatic").tag("automatic")
                        ForEach(AskAIService.allCases) { Text($0.title).tag($0.rawValue) }
                    }.labelsHidden().frame(maxWidth: 240)
                }
                if let service = ai.service ?? ai.chosen {
                    AIServiceSetup(service: service, run: run)
                    if service != .onDevice, ai.isReady(service) { model(service) }
                } else { ChatGPTButton(run: run).padding(.vertical, 6) }
            }.deskCard()
        }
        .task(id: ai.service) { if ai.models.isEmpty { try? await ai.loadModels() } }
    }

    private func model(_ service: AskAIService) -> some View {
        SettingRow(title: "Model", detail: ai.modelProblem) {
            Picker("", selection: Binding(get: { ai.model(for: service) ?? "" }, set: { run("set_ask_ai", ["model": $0]) })) {
                Text("Usual" + (service.usual(among: ai.models).map { " (\($0))" } ?? "")).tag("")
                if let model = ai.model(for: service), !ai.models.contains(where: { $0.id == model }) { Text(model).tag(model) }
                ForEach(ai.models) { Text($0.title).tag($0.id) }
            }.labelsHidden().frame(maxWidth: 240)
        }
    }
}
