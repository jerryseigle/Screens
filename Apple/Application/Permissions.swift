#if os(macOS)
import AppKit
import ApplicationServices
#else
import UIKit
#endif
import AVFoundation
import Network
import Speech

/// The words for this computer's system, so the same sentence reads right on a Mac and an iPad.
enum SystemWords {
    #if os(macOS)
    static let system = "macOS"
    static let settingsApp = "System Settings"
    static let device = "Mac"
    #else
    static let system = "iPadOS"
    static let settingsApp = "Settings"
    static let device = "iPad"
    #endif
}

/// The app that shows files: Finder on Mac, Files on iPad.
enum FilesApp {
    #if os(macOS)
    static let name = "Finder"
    #else
    static let name = "Files"

    /// Opens the folder holding a file in the Files app.
    @MainActor static func show(_ file: URL) {
        let folder = file.deletingLastPathComponent().path
        guard let encoded = folder.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "shareddocuments://" + encoded) else { return }
        UIApplication.shared.open(url)
    }
    #endif
}

/// Something macOS lets Screens use only after the person at this Mac allows it.
enum SystemPermission: String, CaseIterable, Identifiable {
    case camera, microphone
    case screenRecording = "screen_recording"
    case speechRecognition = "speech_recognition"
    case localNetwork = "local_network"
    case accessibility, files

    #if os(iOS)
    /// iPadOS has no screen recording or accessibility permission for Screens to ask for: other apps' windows and
    /// placing the chat app beside Screens are Mac features.
    static var allCases: [SystemPermission] { [.camera, .microphone, .speechRecognition, .localNetwork, .files] }
    #endif

    enum Status: String, CaseIterable {
        case authorized, denied, restricted
        case notDetermined = "not_determined"

        var title: String {
            switch self {
            case .authorized: "Allowed"
            case .denied: "Not allowed"
            #if os(macOS)
            case .restricted: "Blocked by this Mac’s administrator"
            #else
            case .restricted: "Blocked by this iPad’s administrator"
            #endif
            case .notDetermined: "Not asked yet"
            }
        }
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .camera: "Camera"
        case .microphone: "Microphone"
        case .screenRecording: "Screen recording"
        case .speechRecognition: "Speech recognition"
        case .localNetwork: "Local network"
        case .accessibility: "Accessibility"
        case .files: "Files and folders"
        }
    }

    var symbol: String {
        switch self {
        case .camera: "video"
        case .microphone: "mic"
        case .screenRecording: "macwindow"
        case .speechRecognition: "waveform"
        case .localNetwork: "network"
        case .accessibility: "accessibility"
        case .files: "folder"
        }
    }

    /// What Screens does with it, as Settings › Permissions says.
    var purpose: String {
        switch self {
        case .camera: "Cameras and capture cards on the Video layer and inside slides."
        case .microphone: "Sound from a mixer, audio interface or capture card, streams, timecode and following the band."
        case .screenRecording: "Other apps’ windows as a video input."
        case .speechRecognition: "Find Scripture, which hears a passage being said or read, and timing songs from recordings, on this Mac."
        case .localNetwork: "NDI, ProPresenter, lighting, Companion and other equipment on your network."
        case .accessibility: "Placing your chat app’s window beside Screens."
        case .files: "The Screens folder in Documents and the folders in your Media bin."
        }
    }

    /// Its page in System Settings › Privacy & Security.
    var settingsAnchor: String {
        switch self {
        case .camera: "Privacy_Camera"
        case .microphone: "Privacy_Microphone"
        case .screenRecording: "Privacy_ScreenCapture"
        case .speechRecognition: "Privacy_SpeechRecognition"
        case .localNetwork: "Privacy_LocalNetwork"
        case .accessibility: "Privacy_Accessibility"
        case .files: "Privacy_FilesAndFolders"
        }
    }

    /// macOS applies a change to these only after Screens opens again.
    var needsReopening: Bool { self == .screenRecording }
}

/// Every permission Screens uses, in one place: what macOS allows now, asking for one, and opening its page in System
/// Settings. macOS takes the answer only from the person at the Mac, so a command can ask but never allow.
@MainActor
final class Permissions: ObservableObject {
    static let shared = Permissions()

    @Published private(set) var statuses: [SystemPermission: SystemPermission.Status] = [:]
    /// Folders Screens uses that macOS won't let it read.
    @Published private(set) var blockedFolders: [String] = []
    /// The permission waiting for the operator's answer.
    @Published private(set) var asking: SystemPermission?

    private weak var store: StudioStore?
    private var observer: NSObjectProtocol?
    private let defaults = ScreensPreferences.current
    private static let askedKey = "screens.permissions.asked"
    /// Checks run without touching the operator's folders or network, so macOS never asks about a test program.
    private static let testing = ProcessInfo.processInfo.arguments.contains("--screens-ui-test")
    private static let networkKey = "screens.permissions.local_network"

    private init() {}

    private var asked: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.askedKey) ?? []) }
        set { defaults.set(newValue.sorted(), forKey: Self.askedKey) }
    }

    func status(_ permission: SystemPermission) -> SystemPermission.Status { statuses[permission] ?? current(permission) }

    /// What macOS says now, without asking the operator anything. The local network and folders have no such question,
    /// so theirs is the answer from the last check.
    private func current(_ permission: SystemPermission) -> SystemPermission.Status {
        switch permission {
        case .camera: Self.status(AVCaptureDevice.authorizationStatus(for: .video))
        case .microphone: Self.status(AVCaptureDevice.authorizationStatus(for: .audio))
        case .speechRecognition:
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: .authorized
            case .denied: .denied
            case .restricted: .restricted
            default: .notDetermined
            }
        // macOS says only yes or no for these two, so no means not asked yet until Screens has asked.
        #if os(macOS)
        case .screenRecording: CGPreflightScreenCaptureAccess() ? .authorized : asked.contains(permission.rawValue) ? .denied : .notDetermined
        case .accessibility: AXIsProcessTrusted() ? .authorized : asked.contains(permission.rawValue) ? .denied : .notDetermined
        #else
        case .screenRecording, .accessibility: .restricted
        #endif
        case .localNetwork: defaults.string(forKey: Self.networkKey).flatMap(SystemPermission.Status.init) ?? .notDetermined
        case .files: statuses[.files] ?? .notDetermined
        }
    }

    private static func status(_ access: AVAuthorizationStatus) -> SystemPermission.Status {
        switch access {
        case .authorized: .authorized
        case .denied: .denied
        case .restricted: .restricted
        default: .notDetermined
        }
    }

    // MARK: Checking

    /// Watches for the operator coming back from System Settings, where they may have changed an answer.
    func start(_ store: StudioStore) {
        self.store = store
        guard observer == nil else { return }
        #if os(macOS)
        let becameActive = NSApplication.didBecomeActiveNotification
        #else
        let becameActive = UIApplication.didBecomeActiveNotification
        #endif
        observer = NotificationCenter.default.addObserver(forName: becameActive, object: nil, queue: .main) { _ in
            Task { @MainActor in await Permissions.shared.operatorReturned() }
        }
        refresh()
    }

    /// A no may have become a yes in System Settings. The two that macOS won't simply report are looked at again.
    private func operatorReturned() async {
        refresh()
        guard asking == nil else { return }
        if status(.files) == .denied { await checkFolders() }
        if status(.localNetwork) == .denied { await checkLocalNetwork(waitingForAnswer: false) }
    }

    /// Reads every permission that can be read without asking, and tells what uses a permission that changed.
    func refresh() {
        var next = statuses
        for permission in SystemPermission.allCases where permission != .files { next[permission] = current(permission) }
        guard next != statuses else { return }
        let before = statuses
        statuses = next
        guard !before.isEmpty else { return }
        for permission in SystemPermission.allCases where before[permission] != next[permission] { changed(permission) }
    }

    /// Starts what was waiting for a permission, so nothing has to be switched off and on again.
    private func changed(_ permission: SystemPermission) {
        switch permission {
        case .camera: VideoInputs.shared.refresh()
        case .microphone:
            InputAudio.shared.refreshAccess()
            if let store {
                TimecodeInput.shared.apply(store.showSetup.inputs.timecode)
                BandFollowing.shared.listenAgain(store.showSetup.band); Director.shared.listenAgain()
            }
        case .speechRecognition: if let store { BandFollowing.shared.listenAgain(store.showSetup.band); Director.shared.listenAgain() }
        case .screenRecording: Task { await LiveSources.shared.refresh() }
        case .localNetwork, .accessibility, .files: break
        }
    }

    /// Reads the folders Screens already uses. Only a folder macOS refuses counts; one that is unplugged does not.
    func checkFolders() async {
        guard !Self.testing else { return }
        let folders = [LibraryPaths.root.path] + (store?.showSetup.mediaFolders.map(\.path) ?? [])
        let blocked = await Self.within(seconds: 4) {
            folders.filter { path in
                do { _ = try FileManager.default.contentsOfDirectory(atPath: path); return false }
                catch { return (error as NSError).code == NSFileReadNoPermissionError }
            }
        }
        // A shared drive that doesn't answer says nothing about permission, so the last answer stands.
        guard let blocked else { return }
        blockedFolders = blocked
        statuses[.files] = blocked.isEmpty ? .authorized : .denied
    }

    /// Runs slow file work away from the interface, giving up on it after a while.
    private static func within<Value: Sendable>(seconds: Double, _ work: @escaping @Sendable () -> Value) async -> Value? {
        await withCheckedContinuation { continuation in
            let gate = OneAnswer(continuation)
            DispatchQueue.global(qos: .userInitiated).async { gate.answer(work()) }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { gate.answer(nil) }
        }
    }

    /// Looks for this Mac on its own network, which macOS allows only with the local network permission. The first time,
    /// macOS asks the operator.
    func checkLocalNetwork(waitingForAnswer: Bool) async {
        guard !Self.testing else { return }
        let found = await LocalNetworkCheck.run(seconds: waitingForAnswer ? 20 : 4)
        // Silence after the operator was asked means they haven't answered, or this Mac is on no network.
        if let found {
            defaults.set(found.rawValue, forKey: Self.networkKey)
            asked.insert(SystemPermission.localNetwork.rawValue)
        }
        refresh()
    }

    // MARK: Asking

    /// Asks the operator through macOS. Once they have said no, macOS never asks again, so this opens System Settings at
    /// the right page instead. Returns whether it did that.
    @discardableResult
    func request(_ permission: SystemPermission) async -> Bool {
        guard asking == nil else { return false }
        asking = permission
        defer { asking = nil }
        refresh()
        let before = status(permission)
        if before == .authorized, permission != .files, permission != .localNetwork { return false }
        // The local network and folders are looked at again, because an old answer may have changed.
        if permission == .files || permission == .localNetwork {
            if permission == .files { await checkFolders() } else { await checkLocalNetwork(waitingForAnswer: before == .notDetermined) }
            guard before != .notDetermined, status(permission) == .denied else { return false }
            return openSettings(permission)
        }
        if status(permission) == .denied || status(permission) == .restricted { return openSettings(permission) }
        switch permission {
        case .camera: _ = await AVCaptureDevice.requestAccess(for: .video)
        case .microphone: _ = await AVCaptureDevice.requestAccess(for: .audio)
        case .speechRecognition: await Self.requestSpeech()
        #if os(macOS)
        case .screenRecording:
            asked.insert(permission.rawValue)
            _ = CGRequestScreenCaptureAccess()
        case .accessibility:
            asked.insert(permission.rawValue)
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        #else
        case .screenRecording, .accessibility: break
        #endif
        case .localNetwork, .files: break
        }
        refresh()
        return false
    }

    /// macOS answers on a background queue, so this stays off the main actor.
    nonisolated static func requestSpeech() async {
        _ = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
    }

    @discardableResult
    func openSettings(_ permission: SystemPermission) -> Bool {
        #if os(macOS)
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + permission.settingsAnchor) else { return false }
        return NSWorkspace.shared.open(url)
        #else
        // iPadOS keeps every permission Screens has on its own page in the Settings app.
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return false }
        UIApplication.shared.open(url)
        return true
        #endif
    }

    // MARK: Commands

    private func record(_ permission: SystemPermission) -> JSONRecord {
        let status = status(permission)
        var result: JSONRecord = ["kind": permission.rawValue, "title": permission.title, "status": status.rawValue, "purpose": permission.purpose,
                                  "needs_reopening": permission.needsReopening && status == .denied]
        if permission == .files, !blockedFolders.isEmpty { result["blocked_folders"] = blockedFolders }
        return result
    }

    func register(in store: StudioStore) {
        self.store = store
        let kinds = SystemPermission.allCases.map(\.rawValue)
        let kind = CommandField("kind", "string", "Which permission.", choices: kinds)
        let entry = [
            CommandField("kind", "string", "The permission, for request_permission and open_privacy_settings.", choices: kinds),
            CommandField("title", "string", "Its name in Settings › Permissions."),
            CommandField("status", "string", "What macOS allows now. not_determined means Screens has not asked yet, or for the local network and folders, has not checked.", choices: SystemPermission.Status.allCases.map(\.rawValue)),
            CommandField("purpose", "string", "What Screens uses it for."),
            CommandField("needs_reopening", "boolean", "After the operator allows it, Screens must be opened again (quit_screens with reopen)."),
            CommandField("blocked_folders", "array", "Folders macOS won't let Screens read.", required: false, items: ["type": "string"])
        ]
        store.registerNativeAsyncTool(name: "get_permissions", description: "Read every macOS permission Screens uses, as Settings › General › Permissions shows: camera, microphone, screen recording, speech recognition, local network, accessibility, and files and folders. Reading never asks the operator anything.",
                                      inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                                        CommandField("permissions", "array", "Each permission.", items: CommandField.structure(entry)),
                                        CommandField("asking", "string", "The permission waiting for the operator's answer.", required: false, choices: kinds)
                                      ]), readOnly: true) { [self] _ in
            refresh()
            await checkFolders()
            // Looking at the network before the operator has been asked would make macOS ask, so it waits for that.
            if asked.contains(SystemPermission.localNetwork.rawValue) { await checkLocalNetwork(waitingForAnswer: false) }
            var result: JSONRecord = ["permissions": SystemPermission.allCases.map(record)]
            result["asking"] = asking?.rawValue
            return result
        }
        store.registerNativeAsyncTool(name: "request_permission", description: "Ask the operator for one macOS permission, as its Allow button in Settings › General › Permissions does. macOS shows its own question the first time. After they have said no it never asks again, so this opens System Settings at the right page instead. Only the person at the Mac can allow it.",
                                      inputs: CommandField.structure([kind]),
                                      outputSchema: CommandField.structure(entry + [CommandField("opened_settings", "boolean", "System Settings opened, because macOS no longer asks.")])) { [self] args in
            guard let permission = SystemPermission(rawValue: args["kind"] as? String ?? "") else { throw StudioError("Choose a permission from get_permissions.") }
            if let asking { throw StudioError("macOS is still asking about \(asking.title.lowercased()). Answer that first.") }
            let opened = await request(permission)
            var result = record(permission)
            result["opened_settings"] = opened
            return result
        }
        store.registerNativeTool(name: "open_privacy_settings", description: "Open System Settings at Privacy & Security for one permission, as the Open Privacy Settings buttons do, so the operator can change their answer. Only the operator can change it there.",
                                 inputs: CommandField.structure([kind]),
                                 outputSchema: CommandField.structure([CommandField("opened", "boolean", "System Settings opened.")])) { [self] args in
            guard let permission = SystemPermission(rawValue: args["kind"] as? String ?? "") else { throw StudioError("Choose a permission from get_permissions.") }
            return ["opened": openSettings(permission)]
        }
    }
}

/// Finds out whether macOS lets Screens use the local network. macOS has no question for it, so Screens announces itself
/// on the network for a moment and looks for that announcement: finding it means yes, and a policy refusal means no.
private final class LocalNetworkCheck: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.churchpolished.screens.local-network-check")
    private let name = UUID().uuidString
    private static let type = "_screens-check._tcp"
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var refused = false

    /// Nil when nothing answered in time, such as while macOS waits for the operator or with no network at all.
    static func run(seconds: Double) async -> SystemPermission.Status? {
        let check = LocalNetworkCheck()
        return await withCheckedContinuation { continuation in
            let gate = OneAnswer<SystemPermission.Status>(continuation)
            check.queue.async { check.begin(gate, seconds: seconds) }
        }
    }

    private func begin(_ gate: OneAnswer<SystemPermission.Status>, seconds: Double) {
        let finish: (SystemPermission.Status?) -> Void = { [self] status in
            listener?.cancel(); listener = nil
            browser?.cancel(); browser = nil
            gate.answer(status)
        }
        // It only announces a name. Anything that connects is turned away.
        listener = try? NWListener(using: .tcp)
        listener?.service = NWListener.Service(name: name, type: Self.type)
        listener?.newConnectionHandler = { $0.cancel() }
        listener?.stateUpdateHandler = { [self] state in if Self.isRefusal(state) { refused = true } }
        listener?.start(queue: queue)
        let browser = NWBrowser(for: .bonjour(type: Self.type, domain: nil), using: .tcp)
        browser.stateUpdateHandler = { [self] state in
            switch state {
            case .waiting(let error), .failed(let error): if Self.isRefusal(error) { refused = true }
            default: break
            }
        }
        browser.browseResultsChangedHandler = { [self] results, _ in
            let found = results.contains { if case .service(let found, _, _, _) = $0.endpoint { found == name } else { false } }
            if found { finish(.authorized) }
        }
        browser.start(queue: queue)
        self.browser = browser
        queue.asyncAfter(deadline: .now() + seconds) { [self] in finish(refused ? .denied : nil) }
    }

    private static func isRefusal(_ state: NWListener.State) -> Bool {
        switch state {
        case .waiting(let error), .failed(let error): isRefusal(error)
        default: false
        }
    }

    /// kDNSServiceErr_PolicyDenied: the operator said no to the local network.
    private static func isRefusal(_ error: NWError) -> Bool { if case .dns(-65570) = error { true } else { false } }
}

/// Passes on the first answer and ignores later ones, for work that races a time limit.
private final class OneAnswer<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value?, Never>?
    init(_ continuation: CheckedContinuation<Value?, Never>) { self.continuation = continuation }
    func answer(_ value: Value?) {
        lock.lock()
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(returning: value)
    }
}
