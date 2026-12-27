import SwiftUI
#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#else
import UIKit
#endif

/// Launcher preferences are independent of the operator's permission to accept MCP clients.
@MainActor
final class ChatAppSettings: ObservableObject {
    static let shared = ChatAppSettings(defaults: ScreensPreferences.current)
    private let defaults: UserDefaults
    @Published private(set) var app: String
    /// The Ask AI button opens the chat app rather than the panel inside Screens.
    @Published private(set) var opensChatApp: Bool
    #if os(macOS)
    @Published private(set) var arrange: Bool
    var name: String { app.isEmpty ? "" : URL(fileURLWithPath: app).deletingPathExtension().lastPathComponent }
    #else
    var name: String { Self.chatApps.first(where: { $0.id == app })?.name ?? "" }
    #endif

    init(defaults: UserDefaults) {
        self.defaults = defaults
        opensChatApp = defaults.string(forKey: "screens.askAIOpens") == "chat_app"
        #if os(macOS)
        app = defaults.string(forKey: "screens.assistantBundlePath") ?? ""
        arrange = defaults.object(forKey: "screens.arrangeAssistant") as? Bool ?? true
        #else
        app = defaults.string(forKey: "screens.assistantApp") ?? ""
        #endif
    }

    func register(in store: StudioStore) {
        let noInputs = CommandField.structure([])
        let opens = CommandField("ask_ai_opens", "string", "What the Ask AI button opens: the panel inside Screens, or the chosen chat app.", required: false, choices: ["panel", "chat_app"])
        let name = CommandField("name", "string", "Chosen chat app, or empty until one is selected.")
        #if os(macOS)
        let bundleID = CommandField("bundle_id", "string", "Bundle identifier of the installed chat app.", required: false)
        let appPath = CommandField("app_path", "string", "Absolute path to an installed Mac application. Identifies the exact copy if several have the same bundle ID.", required: false)
        let arrangement = CommandField("arrange", "boolean", "Place the operator and chat windows side by side when macOS permits it.")
        let result = CommandField.structure([name, bundleID, appPath, arrangement, opens,
                                             CommandField("local_control", "boolean", "Whether the operator enabled local assistant access.")])
        store.registerNativeTool(name: "list_chat_apps", description: "Find installed Mac applications that Ask AI can launch. Searches the Applications folders and includes the current choice. For an app elsewhere, pass its absolute app_path to set_chat_app.",
                                 inputs: CommandField.structure([CommandField("query", "string", "Optional part of the app name or bundle ID.", required: false)]),
                                 outputSchema: CommandField.structure([CommandField("apps", "array", "Matching installed applications.",
                                    items: CommandField.structure([name, bundleID, CommandField("app_path", schema: appPath.schema)]))]),
                                 readOnly: true) { [self] args in
            ["apps": installedApps(matching: args["query"] as? String ?? "")]
        }
        store.registerNativeTool(name: "set_chat_app", description: "Choose the app launched by Ask AI using either its bundle identifier or its exact app_path, change how the chosen app opens, or choose what the Ask AI button opens. list_chat_apps returns choices.",
                                 inputs: CommandField.structure([bundleID, appPath, opens, CommandField("arrange", schema: arrangement.schema, required: false)]),
                                 outputSchema: result) { [self] args in
            if let next = args["ask_ai_opens"] as? String { opensChatApp = next == "chat_app"; defaults.set(next, forKey: "screens.askAIOpens") }
            if let path = args["app_path"] as? String {
                guard args["bundle_id"] == nil, path.hasPrefix("/") else { throw StudioError("Supply either an absolute app_path or a bundle_id.") }
                try choose(URL(fileURLWithPath: path, isDirectory: true))
            } else if let id = args["bundle_id"] as? String {
                guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
                    throw StudioError("No installed application has that bundle identifier.")
                }
                try choose(url)
            }
            if let value = args["arrange"] as? Bool {
                #if os(iOS)
                if value { throw StudioError("iPadOS places apps side by side itself. Open the chat app, then drag it beside Screens.") }
                #endif
                arrange = value
                defaults.set(value, forKey: "screens.arrangeAssistant")
            }
            return state()
        }
        store.registerNativeAsyncTool(name: "choose_chat_app", description: "Open the Mac application picker so the operator can choose an installed chat app.",
                                      inputs: noInputs, outputSchema: result) { [self] _ in
            let panel = NSOpenPanel()
            panel.title = "Choose your chat app"
            panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
            panel.allowedContentTypes = [.application]
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            if await panel.begin() == .OK, let url = panel.url { try choose(url) }
            return state()
        }
        store.registerNativeTool(name: "copy_assistant_configuration", description: "Copy the enabled local MCP connection configuration to the Mac clipboard.",
                                 inputs: noInputs, outputSchema: PresentationCommands.ack) { _ in
            let configuration = AssistantBridge.shared.clientConfiguration
            guard !configuration.isEmpty else { throw StudioError("Enable local assistant control in Assistant settings first.") }
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setString(configuration, forType: .string) else { throw StudioError("The clipboard could not be updated.") }
            AssistantBridge.shared.configurationCopied = true
            return ["ok": true]
        }
        #else
        let bundleID = CommandField("bundle_id", "string", "Which chat app, from list_chat_apps.", required: false)
        let result = CommandField.structure([name, bundleID, opens,
                                             CommandField("local_control", "boolean", "Whether the operator enabled local assistant access.")])
        store.registerNativeTool(name: "list_chat_apps", description: "List the chat apps Ask AI can open on this iPad or iPhone. Each opens in its own app when it is installed, or in the browser when it is not.",
                                 inputs: CommandField.structure([CommandField("query", "string", "Optional part of the app name.", required: false)]),
                                 outputSchema: CommandField.structure([CommandField("apps", "array", "Chat apps.",
                                    items: CommandField.structure([name, bundleID]))]),
                                 readOnly: true) { args in
            let query = args["query"] as? String ?? ""
            return ["apps": Self.chatApps.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
                .map { ["name": $0.name, "bundle_id": $0.id] as JSONRecord }]
        }
        store.registerNativeTool(name: "set_chat_app", description: "Choose the chat app, by its bundle_id from list_chat_apps, and whether the Ask AI button opens it or the panel inside Screens.",
                                 inputs: CommandField.structure([bundleID, opens]), outputSchema: result) { [self] args in
            if let next = args["ask_ai_opens"] as? String { opensChatApp = next == "chat_app"; defaults.set(next, forKey: "screens.askAIOpens") }
            if let id = args["bundle_id"] as? String {
                guard Self.chatApps.contains(where: { $0.id == id }) else { throw StudioError("Choose a chat app from list_chat_apps.") }
                app = id
                defaults.set(id, forKey: "screens.assistantApp")
                AssistantBridge.shared.launchMessage = nil
            }
            return state()
        }
        store.registerNativeAsyncTool(name: "choose_chat_app", description: "Show the Assistant page, where the operator chooses the chat app Ask AI opens.",
                                      inputs: noInputs, outputSchema: result) { [self, weak store] _ in
            try store?.perform("open_workspace_view", ["view": DeskDestination.assistant.rawValue])
            return state()
        }
        store.registerNativeTool(name: "copy_assistant_configuration", description: "Copy the enabled local MCP connection configuration to the clipboard. Direct control runs on a Mac.",
                                 inputs: noInputs, outputSchema: PresentationCommands.ack) { _ in
            throw StudioError(AssistantBridge.unavailableHere ?? "Enable local assistant control first.")
        }
        #endif
        store.registerNativeTool(name: "get_assistant_connection", description: "Read local control status, connected clients and the configuration for a compatible chatbot.",
                                 inputs: noInputs, outputSchema: CommandField.structure([
                                    CommandField("enabled", "boolean", "Whether local control is on."),
                                    CommandField("clients", "integer", "Number of connected clients."),
                                    CommandField("configuration_copied", "boolean", "The operator or caller copied this connection configuration to the clipboard."),
                                    CommandField("configuration", "string", "Local client configuration, empty while disabled."),
                                    CommandField("launcher_message", "string", "The latest message visible in chat app settings.", required: false),
                                    CommandField("issue", "string", "Most recent connection error, when present.", required: false)
                                 ]), readOnly: true) { _ in
            let bridge = AssistantBridge.shared
            var status: JSONRecord = ["enabled": bridge.isEnabled, "clients": bridge.clientCount, "configuration": bridge.clientConfiguration]
            status["configuration_copied"] = bridge.configurationCopied
            status["launcher_message"] = bridge.launchMessage
            status["issue"] = bridge.problem
            return status
        }
        store.registerNativeTool(name: "set_local_assistant_control", description: "Enable or disable this Mac user’s local connection. The operator grants initial access in Screens. Disabling disconnects clients after acknowledging the request.",
                                 inputs: CommandField.structure([CommandField("enabled", "boolean", "Allow local chatbot connections.")]),
                                 outputSchema: CommandField.structure([CommandField("enabled", "boolean", "Current connection setting.")])) { [weak store] args in
            guard let store else { throw StudioError("Open the operator workspace first.") }
            let bridge = AssistantBridge.shared
            bridge.start(store: store)
            bridge.setEnabled(args["enabled"] as? Bool == true)
            if let problem = bridge.problem { throw StudioError(problem) }
            return ["enabled": bridge.isEnabled]
        }
        store.registerNativeTool(name: "get_chat_app", description: "Read the chosen chat app, and whether the Ask AI button opens it or the panel inside Screens.",
                                 inputs: noInputs, outputSchema: result, readOnly: true) { [self] _ in state() }
        store.registerNativeAsyncTool(name: "open_chat_app", description: "Open the operator’s chosen chat app using the device launcher.",
                                      inputs: noInputs, outputSchema: PresentationCommands.ack) { [self] _ in
            #if os(macOS)
            guard !app.isEmpty else { throw StudioError("Choose an installed chat app first.") }
            let problem: String? = await withCheckedContinuation { continuation in
                MacAssistantLauncher.open(path: app, arrange: arrange) { continuation.resume(returning: $0) }
            }
            AssistantBridge.shared.launchMessage = problem
            if let problem { throw StudioError(problem) }
            #else
            guard let chosen = Self.chatApps.first(where: { $0.id == app }) else { throw StudioError("Choose a chat app first.") }
            let opened = await UIApplication.shared.open(chosen.link)
            AssistantBridge.shared.launchMessage = opened ? nil : "\(chosen.name) could not be opened."
            if !opened { throw StudioError("\(chosen.name) could not be opened.") }
            #endif
            return ["ok": true]
        }
    }

    private func state() -> JSONRecord {
        #if os(macOS)
        var result: JSONRecord = ["name": name, "ask_ai_opens": opensChatApp ? "chat_app" : "panel", "arrange": arrange, "local_control": AssistantBridge.shared.isEnabled]
        if !app.isEmpty {
            result["app_path"] = app
            result["bundle_id"] = Bundle(url: URL(fileURLWithPath: app))?.bundleIdentifier
        }
        return result
        #else
        var result: JSONRecord = ["name": name, "ask_ai_opens": opensChatApp ? "chat_app" : "panel", "local_control": false]
        if !app.isEmpty { result["bundle_id"] = app }
        return result
        #endif
    }

    #if os(iOS)
    /// A chat app Ask AI can open on iPad and iPhone. Its link opens the app when it is installed, and the website
    /// when it is not, so Screens never needs to know which apps are on the device.
    struct ChatApp { let id: String; let name: String; let link: URL }
    static let chatApps = [
        ChatApp(id: "claude", name: "Claude", link: URL(string: "https://claude.ai/new")!),
        ChatApp(id: "chatgpt", name: "ChatGPT", link: URL(string: "https://chatgpt.com/")!),
        ChatApp(id: "copilot", name: "Copilot", link: URL(string: "https://copilot.microsoft.com/")!),
        ChatApp(id: "grok", name: "Grok", link: URL(string: "https://grok.com/")!),
        ChatApp(id: "perplexity", name: "Perplexity", link: URL(string: "https://www.perplexity.ai/")!)
    ]
    #endif

    #if os(macOS)
    private func installedApps(matching query: String) -> [JSONRecord] {
        let manager = FileManager.default
        var urls = Set<URL>()
        if !app.isEmpty { urls.insert(URL(fileURLWithPath: app).standardizedFileURL) }
        for root in manager.urls(for: .applicationDirectory, in: .allDomainsMask) {
            guard let entries = manager.enumerator(at: root, includingPropertiesForKeys: nil,
                                                   options: [.skipsPackageDescendants, .skipsHiddenFiles]) else { continue }
            for case let url as URL in entries where url.pathExtension.lowercased() == "app" {
                urls.insert(url.standardizedFileURL)
            }
        }
        return urls.sorted { $0.path < $1.path }.compactMap { url in
            guard let bundle = Bundle(url: url), bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL" else { return nil }
            let name = url.deletingPathExtension().lastPathComponent
            guard query.isEmpty || name.localizedCaseInsensitiveContains(query) || bundle.bundleIdentifier?.localizedCaseInsensitiveContains(query) == true else { return nil }
            var row: JSONRecord = ["name": name, "app_path": url.path]
            row["bundle_id"] = bundle.bundleIdentifier
            return row
        }
    }

    private func choose(_ url: URL) throws {
        guard let bundle = Bundle(url: url), bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL" else {
            throw StudioError("Choose an installed application.")
        }
        app = url.path
        defaults.set(app, forKey: "screens.assistantBundlePath")
        AssistantBridge.shared.launchMessage = nil
    }
    #endif
}
