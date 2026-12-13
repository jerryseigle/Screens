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
    #if os(macOS)
    @ObservedObject private var bridge = AssistantBridge.shared
    @ObservedObject private var permissions = Permissions.shared
    #endif

    var body: some View {
        VStack(spacing: 0) {
            DeskHeading(title: "Assistant", symbol: "sparkles",
                        detail: "Open a chat app beside Screens or let one control it directly", done: finish)
            DeskPageColumn(maxWidth: 640) {
                #if os(macOS)
                DeskSection(title: "Chat app", detail: "Ask AI in the toolbar opens this app.") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            Button(chat.name.isEmpty ? "Choose an installed app…" : chat.name) { run("choose_chat_app") }
                                .buttonStyle(DeskControl())
                            Button("Open") { run("open_chat_app", closeOnSuccess: true) }
                                .buttonStyle(DeskControl(primary: true))
                                .disabled(chat.app.isEmpty)
                            Spacer()
                        }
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
                        if let message = bridge.launchMessage { Text(message).font(.caption).foregroundStyle(Desk.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .deskCard(padding: 14)
                }
                DeskSection(title: "Direct control") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Allow local assistant control", isOn: Binding(get: { bridge.isEnabled }, set: { run("set_local_assistant_control", ["enabled": $0]) }))
                            .toggleStyle(.switch).controlSize(.small).font(Desk.font(size: 12.5, weight: .semibold))
                        Text("Compatible apps running under your Mac account can read this service, edit slides and change live displays while this is on.")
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
                #else
                VStack(alignment: .leading, spacing: 14) {
                    Picker("Chat app", selection: Binding(get: { chat.app }, set: { run("set_chat_app", ["name": $0]) })) {
                        Text("ChatGPT").tag("ChatGPT")
                        Text("Claude").tag("Claude")
                    }
                    .pickerStyle(.segmented)
                    Button("Open \(chat.name)") { run("open_chat_app") }.buttonStyle(DeskControl(primary: true))
                    Text("The link opens in the app or browser. Local chatbot control is available in Screens for Mac.")
                        .font(.callout).foregroundStyle(Desk.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .deskCard(padding: 14)
                #endif
            }
        }
        #if os(macOS)
        .onAppear { bridge.start(store: store) }
        #endif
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
                #if os(macOS)
                AssistantBridge.shared.launchMessage = error.localizedDescription
                #endif
                showSettings(in: store)
            }
        }
    }

    private func showSettings(in store: StudioStore) {
        do { try store.perform("open_workspace_view", ["view": DeskDestination.assistant.rawValue]) }
        catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}

#if os(iOS)
struct AssistantLaunchButton: View {
    let store: StudioStore
    var showsTitleInToolbar = false
    @ObservedObject private var chat = ChatAppSettings.shared

    var body: some View {
        Button { chat.launchFromToolbar(store: store) } label: {
            if showsTitleInToolbar {
                MobileToolbarLabel(ChatAppSettings.toolbarTitle, icon: "sparkles", showsTitle: true)
            } else {
                Label(ChatAppSettings.toolbarTitle, systemImage: "sparkles")
            }
        }
        .accessibilityIdentifier("workspace-chat")
        .help(chat.toolbarHelp)
    }
}
#endif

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
