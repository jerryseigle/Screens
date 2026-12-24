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
    @ObservedObject private var cloud = CloudAssistants.shared
    @ObservedObject private var account = CloudAccount.shared

    var body: some View {
        VStack(spacing: 0) {
            DeskHeading(title: "Assistant", symbol: "sparkles",
                        detail: "Open a chat app beside Screens or let one control it directly", done: finish)
            DeskPageColumn(maxWidth: 640) {
                DeskSection(title: "Chat app", detail: "Ask AI in the toolbar opens this app.") {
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
        }
        .onAppear { bridge.start(store: store) }
    }

    #if os(macOS)
    private static let computer = "Mac"
    #else
    private static let computer = PhoneLayout.isPhone ? "iPhone" : "iPad"
    #endif

    private var cloudState: String {
        switch cloud.line {
        case .off, .signedOut: "Off"
        case .connecting: "Connecting to Screens Cloud"
        case .ready: cloud.assistants.isEmpty ? "Ready" : "In use by \(cloud.assistants.map(\.name).formatted(.list(type: .and)))"
        }
    }

    private func run(_ name: String, _ args: JSONRecord = [:], closeOnSuccess: Bool = false) {
        Task {
            do {
                try await store.performAsync(name, args)
                if closeOnSuccess { finish() }
            } catch { ServiceFiles.shared.issue = error.localizedDescription }
        }
    }
}

extension ChatAppSettings {
    static let toolbarTitle = "Ask AI"
    var toolbarHelp: String { name.isEmpty ? "Choose your preferred chat app" : "Open \(name)" }

    func launchFromToolbar(store: StudioStore) {
        guard !app.isEmpty else {
            showSettings(in: store)
            return
        }
        Task {
            do { try await store.performAsync("open_chat_app") }
            catch {
                AssistantBridge.shared.launchMessage = error.localizedDescription
                showSettings(in: store)
            }
        }
    }

    private func showSettings(in store: StudioStore) {
        do { try store.perform("open_workspace_view", ["view": DeskDestination.assistant.rawValue]) }
        catch { ServiceFiles.shared.issue = error.localizedDescription }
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
