import SwiftUI
#if os(macOS)
import AppKit
import ApplicationServices
import UniformTypeIdentifiers
#endif

struct AssistantSettingsView: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var chat = ChatAppSettings.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.deskClose) private var deskClose
    private func finish() { if let deskClose { deskClose() } else { dismiss() } }
    @ObservedObject private var bridge = AssistantBridge.shared
    @ObservedObject private var permissions = Permissions.shared

    var body: some View {
        VStack(spacing: 0) {
            DeskHeading(title: "Assistant", symbol: "sparkles",
                        detail: "Choose who answers Ask AI, or let a chatbot control Screens directly", done: finish)
            DeskPageColumn(maxWidth: 640) {
                DeskSection(title: "Ask AI button", detail: "What opens when you press Ask AI.") {
                    SettingRow(title: "Opens", detail: chat.opensChatApp ? (chat.name.isEmpty ? "Choose the chat app below. Until then it opens the panel." : "Opens \(chat.name) beside Screens.") : "The Ask AI panel inside Screens.") {
                        Picker("", selection: Binding(get: { chat.opensChatApp }, set: { run("set_chat_app", ["ask_ai_opens": $0 ? "chat_app" : "panel"]) })) {
                            Text("Ask AI panel").tag(false)
                            Text("Chat app").tag(true)
                        }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    }.deskCard()
                }
                AskAISettings(run: { run($0, $1) })
                DeskSection(title: "Chat app", detail: "Another chat app beside Screens. The Ask AI button can open it, and so can the menu in the Ask AI panel.") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            #if os(macOS)
                            Button(chat.name.isEmpty ? "Choose an installed app…" : chat.name) { run("choose_chat_app") }
                                .buttonStyle(DeskControl())
                            #else
                            Menu {
                                ForEach(ChatAppSettings.chatApps, id: \.id) { app in
                                    Toggle(app.name, isOn: Binding(get: { chat.app == app.id }, set: { _ in run("set_chat_app", ["bundle_id": app.id]) }))
                                }
                            } label: {
                                Text(chat.name.isEmpty ? "Choose a chat app" : chat.name)
                            }
                            .buttonStyle(DeskControl())
                            #endif
                            Button("Open") { run("open_chat_app", closeOnSuccess: true) }
                                .buttonStyle(DeskControl(primary: true))
                                .disabled(chat.app.isEmpty)
                            Spacer()
                        }
                        #if os(macOS)
                        DeskRule()
                        Toggle("Arrange windows side by side", isOn: Binding(get: { chat.arrange }, set: { run("set_chat_app", ["arrange": $0]) }))
                            .toggleStyle(.switch).controlSize(.small).font(Desk.font(size: 12.5, weight: .medium))
                        if chat.arrange, permissions.status(.accessibility) != .authorized {
                            HStack {
                                Text("macOS needs your permission, called Accessibility, before Screens can place another app's window.")
                                    .font(.caption).foregroundStyle(Desk.secondary)
                                Spacer()
                                Button(permissions.status(.accessibility) == .notDetermined ? "Allow…" : "Open Privacy Settings") { run("request_permission", ["kind": "accessibility"]) }
                                    .buttonStyle(DeskControl())
                            }
                        }
                        #endif
                        if let message = bridge.launchMessage { Text(message).font(.caption).foregroundStyle(Desk.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .deskCard(padding: 14)
                }
            }
        }
        .onAppear { bridge.start(store: store) }
    }

    #if os(macOS)
    private static let computer = "Mac"
    #else
    private static let computer = PhoneLayout.isPhone ? "iPhone" : "iPad"
    #endif

    private func run(_ name: String, _ args: JSONRecord = [:], closeOnSuccess: Bool = false) {
        Task {
            do {
                try await store.performAsync(name, args)
                if closeOnSuccess { finish() }
            } catch { ServiceFiles.shared.issue = error.localizedDescription }
        }
    }
}

/// Settings › AI › MCP: chatbots that run Screens themselves, from anywhere through Screens Cloud or on this Mac.
struct MCPSettingsView: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var bridge = AssistantBridge.shared
    @ObservedObject private var cloud = CloudAssistants.shared
    @ObservedObject private var account = CloudAccount.shared

    #if os(macOS)
    private static let computer = "Mac"
    #else
    private static let computer = PhoneLayout.isPhone ? "iPhone" : "iPad"
    #endif

    var body: some View {
        DeskPageColumn(maxWidth: 640) {
            DeskSection(title: "From anywhere", detail: "Claude, ChatGPT or another chatbot runs Screens on this \(Self.computer), even from your phone.") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Let AI run this \(Self.computer) from the cloud", isOn: Binding(get: { cloud.isEnabled }, set: { run("set_cloud_assistant_control", ["enabled": $0]) }))
                        .toggleStyle(.switch).controlSize(.small).font(Desk.font(size: 12.5, weight: .semibold))
                        .disabled(!account.isSignedIn && !cloud.isEnabled)
                    Text("It can do everything you can do here while Screens is open, including changing what the audience sees. Only chatbots you or an owner of \(account.isSignedIn ? account.settings.churchName : "your organization") connected can run it.")
                        .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true)
                    if !account.isSignedIn {
                        DeskRule()
                        HStack {
                            Text("Needs Screens Cloud. Sign in or make an account first.").font(Desk.font(size: 12)).foregroundStyle(Desk.secondary)
                            Spacer()
                            Button("Open Cloud Settings") { run("open_settings", ["page": SettingsPage.cloud.rawValue]) }.buttonStyle(DeskControl())
                        }
                    } else if cloud.isEnabled {
                        DeskRule()
                        DeskPill(text: cloudState, color: cloud.line == .ready ? Desk.next : Desk.quiet)
                        Text("In your chatbot's settings, add a custom connector with this address, then sign in with your Screens account.")
                            .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true)
                        Text(CloudAssistants.address).font(Desk.font(size: 12, weight: .medium)).textSelection(.enabled)
                        HStack(spacing: 8) {
                            Button(cloud.addressCopied ? "Copied" : "Copy Address") { run("copy_cloud_assistant_address") }.buttonStyle(DeskControl(primary: true))
                            Button("Manage Chatbots…") { run("open_cloud_website", ["page": "ai"]) }.buttonStyle(DeskControl())
                                .help("See and remove connected chatbots on the Screens Cloud website")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .deskCard(padding: 14)
            }
            DeskSection(title: "On this Mac") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Allow local assistant control", isOn: Binding(get: { bridge.isEnabled }, set: { run("set_local_assistant_control", ["enabled": $0]) }))
                        .toggleStyle(.switch).controlSize(.small).font(Desk.font(size: 12.5, weight: .semibold))
                        .disabled(AssistantBridge.unavailableHere != nil)
                    Text(AssistantBridge.unavailableHere ?? "Compatible apps running under your Mac account can read this service, edit slides and change live displays while this is on.")
                        .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary)
                    if bridge.isEnabled {
                        DeskRule()
                        DeskPill(text: bridge.clientCount == 0 ? "Waiting for a local client" : "Local clients connected: \(bridge.clientCount)",
                                 color: bridge.clientCount == 0 ? Desk.quiet : Desk.next)
                        Text("Add this configuration to a chatbot that supports local MCP servers. Reconnect the client with Screens open.")
                            .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary)
                        Button(bridge.configurationCopied ? "Copied" : "Copy MCP configuration") { run("copy_assistant_configuration") }
                            .buttonStyle(DeskControl())
                    }
                    if let problem = bridge.problem { Text(problem).font(.caption).foregroundStyle(Desk.live) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .deskCard(padding: 14)
            }
        }
        .onAppear { bridge.start(store: store) }
    }

    private var cloudState: String {
        switch cloud.line {
        case .off, .signedOut: "Off"
        case .connecting: "Connecting to Screens Cloud"
        case .ready: cloud.assistants.isEmpty ? "Ready" : "In use by \(cloud.assistants.map(\.name).formatted(.list(type: .and)))"
        }
    }

    private func run(_ name: String, _ args: JSONRecord = [:]) {
        store.dispatch(name, args) { ServiceFiles.shared.issue = $0.localizedDescription }
    }
}

extension ChatAppSettings {
    static let toolbarTitle = "Ask AI"
    var toolbarHelp: String { opensChatApp && !name.isEmpty ? "Open \(name)" : "Ask for anything in Screens, typed or spoken" }

    /// The Ask AI button opens the panel, or the chosen chat app when the operator set it to.
    func launchFromToolbar(store: StudioStore) {
        guard opensChatApp, !app.isEmpty else { return AskAI.shared.toggle(in: store) }
        store.dispatch("open_chat_app", [:]) { ServiceFiles.shared.issue = $0.localizedDescription }
    }
}

#if os(macOS)
@MainActor
enum MacAssistantLauncher {
    static func open(path: String, arrange: Bool, completion: @escaping @MainActor (String?) -> Void) {
        guard FileManager.default.fileExists(atPath: path) else {
            completion("Choose the app again. Its saved location has changed.")
            return
        }
        let window = NSApp.keyWindow?.sheetParent ?? NSApp.mainWindow
        let canArrange = arrange && AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init()) { app, error in
            DispatchQueue.main.async {
                guard let app else { completion(error?.localizedDescription ?? "The chat app could not be opened."); return }
                if canArrange, let window {
                    Task { @MainActor in
                        let arranged = await AssistantWindowLayout.arrange(window, beside: app)
                        completion(arranged ? nil : "The app opened. Open a resizable window in each app to arrange them together.")
                    }
                } else if arrange {
                    completion("The app opened. After allowing Accessibility access, choose Open again to arrange the windows.")
                } else { completion(nil) }
            }
        }
    }
}

@MainActor
private enum AssistantWindowLayout {
    static func arrange(_ operatorWindow: NSWindow, beside app: NSRunningApplication) async -> Bool {
        guard !operatorWindow.styleMask.contains(.fullScreen), let screen = operatorWindow.screen,
              let primary = NSScreen.screens.first, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return false }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        let area = screen.visibleFrame
        let split = max(operatorWindow.minSize.width, floor(area.width * 0.65))
        guard area.width - split >= 320 else { return false }
        for _ in 0..<12 {
            var windows: CFTypeRef?
            if AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &windows) == .success,
               let target = (windows as? [AXUIElement])?.first {
                var size = CGSize(width: area.width - split, height: area.height)
                var point = CGPoint(x: area.minX + split, y: primary.frame.maxY - area.maxY)
                guard let s = AXValueCreate(.cgSize, &size), let p = AXValueCreate(.cgPoint, &point),
                      AXUIElementSetAttributeValue(target, kAXSizeAttribute as CFString, s) == .success,
                      AXUIElementSetAttributeValue(target, kAXPositionAttribute as CFString, p) == .success else { return false }
                operatorWindow.setFrame(CGRect(x: area.minX, y: area.minY, width: split, height: area.height), display: true, animate: true)
                return true
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        return false
    }
}
#endif
