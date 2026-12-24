import Foundation
import SwiftUI
#if os(macOS)
import AppKit
import Sparkle
#else
import UIKit
#endif

/// Finds and installs new versions of Screens on Mac, and shows what's new. Sparkle checks the list of versions on
/// app.churchpolished.com, makes sure a download is really from ChurchPolished and puts it in place; everything the
/// operator sees and decides is here. Nothing opens by itself, and Screens never restarts, while anything is live. On
/// iPhone and iPad the App Store updates Screens, so there only What's New is shown.
@MainActor
final class AppUpdates: NSObject, ObservableObject {
    static let shared = AppUpdates()

    /// What the updates window shows.
    enum Phase: String, CaseIterable {
        case idle, checking, available, downloading, preparing, ready, installing
        case upToDate = "up_to_date", failed
        case whatsNew = "whats_new"
    }

    @Published private(set) var phase = Phase.idle {
        didSet {
            #if os(macOS)
            fitWindow()
            #endif
        }
    }
    /// What changed since this copy, or in this copy when showing What's New.
    @Published private(set) var notes: [ReleaseNotes] = []
    @Published private(set) var newVersion: String?
    @Published private(set) var downloadSize: Int64?
    /// How much of the download or the preparing is done, from 0 to 1.
    @Published private(set) var progress: Double?
    @Published private(set) var message: String?
    /// An update was found while something is live, so the window waits.
    @Published private(set) var waiting = false
    @Published private(set) var isOpen = false
    private weak var store: StudioStore?
    private var wait: Timer?

    #if os(macOS)
    private var window: NSWindow?
    private var updater: SPUUpdater?
    private var answer: ((SPUUserUpdateChoice) -> Void)?
    private var cancel: (() -> Void)?
    private var acknowledge: (() -> Void)?
    private var received: Int64 = 0
    var visibleWindow: NSWindow? { window?.isVisible == true ? window : nil }

    /// Development copies never look for updates, so a release can't replace a build being worked on. A test gives
    /// one its own list of versions with SCREENS_UPDATE_FEED; copies people download ignore it.
    private static var testFeed: String? {
        #if DEBUG
        ProcessInfo.processInfo.environment["SCREENS_UPDATE_FEED"]
        #else
        nil
        #endif
    }
    private static var isDevelopmentCopy: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }
    #endif

    // MARK: - Checking

    var checksAutomatically: Bool {
        #if os(macOS)
        updater?.automaticallyChecksForUpdates ?? (UserDefaults.standard.object(forKey: "SUEnableAutomaticChecks") as? Bool ?? true)
        #else
        false
        #endif
    }

    var lastChecked: Date? {
        #if os(macOS)
        updater?.lastUpdateCheckDate
        #else
        nil
        #endif
    }

    /// Called once the operator window is up: looks for a new version quietly, then once a day.
    func start(_ store: StudioStore) {
        self.store = store
        #if os(macOS)
        guard updater == nil, !Self.isDevelopmentCopy || Self.testFeed != nil else { return }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        do { try updater.start() } catch { return }
        self.updater = updater
        if updater.automaticallyChecksForUpdates { updater.checkForUpdatesInBackground() }
        #else
        showWhatsNewOnce()
        #endif
    }

    #if os(iOS)
    /// After the App Store has updated Screens, What's New opens once, when nothing is live.
    private func showWhatsNewOnce() {
        let key = "screens.whats_new.version"
        let last = ScreensPreferences.current.string(forKey: key)
        guard last != AboutScreens.version else { return }
        ScreensPreferences.current.set(AboutScreens.version, forKey: key)
        // A first install shows Welcome to Screens instead.
        guard last != nil, WelcomeTour.shared.finished else { return }
        whenNothingIsLive { [weak self] in self?.showWhatsNew() }
    }
    #endif

    // MARK: - Never during a service

    /// Why Screens can't interrupt or restart now, or nil when nothing is live.
    var liveReason: String? {
        guard let store else { return nil }
        let router = OutputRouter.shared
        let showing = store.ownOutputs.contains { output in
            guard output.hasContent else { return false }
            let settings = store.showSetup.outputSettings[output.id] ?? OutputSettings()
            return router.isOnScreen(output.id) || settings.ndi.enabled || settings.sdi.enabled || output.isActive(.audio)
        }
        if showing { return "Something is showing on a display." }
        if BroadcastCoordinator.shared.streaming { return "Screens is streaming." }
        if BroadcastCoordinator.shared.busy { return "Screens is recording." }
        return nil
    }

    /// Why Screens can't restart now. An upload doesn't stop the window from opening, only the restart.
    var restartReason: String? { liveReason ?? AppCommands.uploading.map { "\($0) is still uploading." } }

    /// Runs the work once nothing is live, looking again every few seconds. Welcome to Screens and Show mode, which
    /// is for volunteers, come first too.
    private func whenNothingIsLive(_ work: @escaping @MainActor () -> Void) {
        wait?.invalidate()
        let clear: @MainActor () -> Bool = { [weak self] in
            self?.liveReason == nil && !WelcomeTour.shared.visible && !ShowWorkspace.shared.showModeActive
        }
        // A moment first, so a service that is opening again has its displays back.
        waiting = true
        wait = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard timer.isValid, clear() else { return }
                self?.stopWaiting()
                work()
            }
        }
    }

    private func stopWaiting() {
        wait?.invalidate()
        wait = nil
        waiting = false
    }

    // MARK: - The window

    private func showWhatsNew() {
        phase = .whatsNew
        notes = ReleaseNotes.bundled()
        open()
    }

    /// A window that opens by itself never takes the keyboard, so a key meant for the slides can't answer it.
    private func open(byItself: Bool = false) {
        #if os(macOS)
        let window = window ?? makeWindow()
        self.window = window
        fitWindow()
        byItself ? window.orderFront(nil) : window.makeKeyAndOrderFront(nil)
        #endif
        isOpen = true
    }

    /// Closing the window is the quiet answer to whatever it asks. A download carries on, and asks again when ready.
    private func closed() {
        guard isOpen else { return }
        isOpen = false
        switch phase {
        case .whatsNew: phase = .idle
        #if os(macOS)
        case .checking: let stop = cancel; cancel = nil; phase = .idle; stop?()
        case .available, .ready: reply(.dismiss)
        case .upToDate, .failed: finishMessage()
        #endif
        default: break
        }
    }

    private func close() {
        #if os(macOS)
        window?.orderOut(nil)
        #endif
        closed()
    }

    #if os(macOS)
    private func makeWindow() -> NSWindow {
        let size = UpdateView.size
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Screens Updates"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        // The hosting view sits in a plain container so its layout never resizes the window.
        let host = NSHostingView(rootView: UpdateView(updates: self))
        host.sizingOptions = []
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        window.contentView = container
        window.setFrame(NSRect(origin: .zero, size: size), display: false)
        window.delegate = self
        window.center()
        return window
    }

    /// Tall enough for what's new, and compact for a check, a download or a message. The top edge stays where it is.
    private func fitWindow() {
        guard let window else { return }
        let height = UpdateView.height(for: phase)
        guard phase != .idle, window.frame.height != height else { return }
        window.setFrame(NSRect(x: window.frame.minX, y: window.frame.maxY - height, width: window.frame.width, height: height), display: true)
    }

    private func reply(_ choice: SPUUserUpdateChoice) {
        let answer = answer
        self.answer = nil
        stopWaiting()
        phase = choice == .install ? (phase == .ready ? .installing : .downloading) : .idle
        answer?(choice)
    }

    private func finishMessage() {
        let done = acknowledge
        acknowledge = nil
        phase = .idle
        message = nil
        done?()
    }
    #endif

    /// Runs a command for one of the window's controls.
    func run(_ name: String, _ arguments: JSONRecord = [:]) {
        (store ?? ScreensSession.store).dispatch(name, arguments) { ServiceFiles.shared.issue = $0.localizedDescription }
    }

    // MARK: - Commands

    func register(in store: StudioStore) {
        self.store = store
        let release = CommandField.structure([
            CommandField("version", "string", "The version."),
            CommandField("changes", "array", "What changed, one sentence each.", items: ["type": "string"])
        ])
        let state = CommandField.structure([
            CommandField("version", "string", "The version of Screens running now."),
            CommandField("build", "string", "Its build number."),
            CommandField("updates_here", "boolean", "Screens can update itself here. False on iPhone and iPad, where the App Store does it, and in development copies."),
            CommandField("automatic_checks", "boolean", "Screens looks for a new version when it opens and once a day."),
            CommandField("last_checked", "string", "When it last looked, in ISO 8601.", required: false),
            CommandField("window_open", "boolean", "The updates window is open."),
            CommandField("status", "string", "What the window shows, or idle.", choices: Phase.allCases.map(\.rawValue)),
            CommandField("new_version", "string", "The new version that was found.", required: false),
            CommandField("download_bytes", "integer", "The size of the download.", required: false),
            CommandField("progress", "number", "How much of the download or the preparing is done, from 0 to 1.", required: false),
            CommandField("waiting_until_clear", "boolean", "A window is waiting to open until nothing is live."),
            CommandField("restart_blocked_by", "string", "Why Screens can't restart for an update now.", required: false),
            CommandField("message", "string", "The problem or note the window shows.", required: false),
            CommandField("notes", "array", "What's new, newest version first, as the window shows it.", items: release)
        ])
        let nothing = CommandField.structure([])
        store.registerNativeTool(name: "get_app_updates", description: "Read whether a new version of Screens was found, what's new in it, how its download is going and whether Screens looks for new versions by itself.",
                                 inputs: nothing, outputSchema: state, readOnly: true) { [unowned self] _ in snapshot() }
        store.registerNativeTool(name: "check_for_updates", description: "Look for a new version of Screens now and show the answer in the updates window, as Check for Updates in the app menu does. Read the result with get_app_updates.",
                                 inputs: nothing, outputSchema: state) { [unowned self] _ in
            #if os(macOS)
            guard let updater else { throw StudioError(Self.isDevelopmentCopy ? "This is a development copy of Screens, which doesn't update itself." : "Move Screens to the Applications folder and open it again to check for updates.") }
            if phase == .whatsNew { close() }
            if updater.sessionInProgress { showUpdateInFocus() } else { updater.checkForUpdates() }
            return snapshot()
            #else
            throw StudioError("The App Store updates Screens here.")
            #endif
        }
        store.registerNativeTool(name: "set_update_checks", description: "Choose whether Screens looks for a new version when it opens and once a day (Settings › General). It never installs one without asking.",
                                 inputs: CommandField.structure([CommandField("enabled", "boolean", "Look for new versions automatically.")]), outputSchema: state) { [unowned self] args in
            #if os(macOS)
            let enabled = args["enabled"] as? Bool ?? true
            if let updater { updater.automaticallyChecksForUpdates = enabled } else { UserDefaults.standard.set(enabled, forKey: "SUEnableAutomaticChecks") }
            objectWillChange.send()
            return snapshot()
            #else
            throw StudioError("The App Store updates Screens here.")
            #endif
        }
        store.registerNativeTool(name: "answer_update", description: "Press a button in the updates window: install is Download and Install, or Restart Now once it is downloaded; later asks again another time; skip never offers this version again unless you check yourself; cancel stops the check or download; close closes a message. Installing restarts Screens, so it is refused while anything is live.",
                                 inputs: CommandField.structure([CommandField("choice", "string", "The button.", choices: ["install", "later", "skip", "cancel", "close"])]), outputSchema: state) { [unowned self] args in
            #if os(macOS)
            try press(args["choice"] as? String ?? "")
            return snapshot()
            #else
            throw StudioError("The App Store updates Screens here.")
            #endif
        }
        store.registerNativeTool(name: "show_whats_new", description: "Open or close What's New in Screens, the changes in this version and the ones before it, as Help › What's New in Screens does.",
                                 inputs: CommandField.structure([CommandField("visible", "boolean", "Open (true, the default) or close (false) it.", required: false)]), outputSchema: state) { [unowned self] args in
            if args["visible"] as? Bool ?? true {
                guard phase == .idle || phase == .whatsNew else { throw StudioError("Finish with the update in the updates window first.") }
                showWhatsNew()
            } else if phase == .whatsNew { close() }
            return snapshot()
        }
    }

    private func snapshot() -> JSONRecord {
        var result: JSONRecord = ["version": AboutScreens.version, "build": AboutScreens.build, "automatic_checks": checksAutomatically, "window_open": isOpen,
                                  "status": phase.rawValue, "waiting_until_clear": waiting, "notes": notes.map(\.record)]
        #if os(macOS)
        result["updates_here"] = updater != nil
        #else
        result["updates_here"] = false
        #endif
        result["last_checked"] = lastChecked.map { ISO8601DateFormatter().string(from: $0) }
        result["new_version"] = newVersion
        result["download_bytes"] = downloadSize.map { Int($0) }
        result["progress"] = progress
        result["restart_blocked_by"] = restartReason
        result["message"] = message
        return result
    }

    #if os(macOS)
    private func press(_ choice: String) throws {
        switch (choice, phase) {
        case ("install", .available):
            progress = nil
            open()
            reply(.install)
        case ("install", .ready):
            if let restartReason { throw StudioError("\(restartReason) Restart Screens for the update when that is finished.") }
            reply(.install)
        case ("later", .available), ("later", .ready):
            reply(.dismiss)
            close()
        case ("skip", .available):
            reply(.skip)
            close()
        case ("cancel", .checking), ("cancel", .downloading):
            let stop = cancel
            cancel = nil
            phase = .idle
            stop?()
            close()
        case ("close", .upToDate), ("close", .failed), ("close", .whatsNew):
            close()
        default:
            throw StudioError("That button isn't in the updates window now. Read get_app_updates to see what it shows.")
        }
    }
    #endif
}

#if os(macOS)
extension AppUpdates: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) { closed() }
}

// MARK: - What Sparkle asks for

extension AppUpdates: SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? { Self.testFeed }

    /// The displays are left alone by the crash guardian, because this is a restart the operator chose.
    func updaterWillRelaunchApplication(_ updater: SPUUpdater) { OutputGuardian.cleanExit() }
}

extension AppUpdates: SPUUserDriver {
    /// Automatic checks are on from the start and are turned off in Settings › General, so nobody is asked.
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        cancel = cancellation
        phase = .checking
        open()
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        cancel = nil
        answer = reply
        newVersion = item.displayVersionString
        downloadSize = item.contentLength > 0 ? Int64(item.contentLength) : nil
        // Someone several versions behind sees everything that changed since theirs.
        notes = ReleaseNotes.parse(item.itemDescription ?? "").filter {
            ReleaseNotes.isVersion($0.version, newerThan: AboutScreens.version) && !ReleaseNotes.isVersion($0.version, newerThan: item.displayVersionString)
        }
        phase = state.stage == .installing ? .ready : .available
        if state.userInitiated { open() } else { whenNothingIsLive { [weak self] in self?.open(byItself: true) } }
    }

    // The notes are inside the list of versions, so there is nothing else to download.
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        cancel = nil
        acknowledge = acknowledgement
        let reason = ((error as NSError).userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber)?.intValue
        message = reason == Int(SPUNoUpdateFoundReason.systemIsTooOld.rawValue)
            ? "There is a newer version of Screens, but it needs a newer macOS. Update macOS in System Settings, then check again."
            : "Version \(AboutScreens.version) is the newest."
        phase = .upToDate
        open()
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        cancel = nil
        // A quiet check that couldn't reach the internet isn't worth a window; the next one tries again.
        guard isOpen || phase != .idle else { return acknowledgement() }
        acknowledge = acknowledgement
        message = Self.explanation(of: error)
        phase = .failed
        open()
    }

    /// Why it failed and what to do, in plain words.
    private static func explanation(of error: Error) -> String {
        let error = error as NSError
        let codes = error.domain == SUSparkleErrorDomain ? SUError(rawValue: OSStatus(error.code)) : nil
        switch codes {
        case .signatureError, .validationError:
            return "Screens couldn't confirm that the update came from ChurchPolished, so it didn't install it. Try again later."
        case .appcastError, .downloadError, .appcastParseError:
            var cause: NSError? = error
            while let one = cause, one.domain != NSURLErrorDomain { cause = one.userInfo[NSUnderlyingErrorKey] as? NSError }
            return cause != nil ? "Screens couldn't reach the updates. Check this Mac's internet connection and try again."
                : "Screens couldn't read the list of updates, or confirm that it came from ChurchPolished. Try again later."
        case .runningFromDiskImageError, .runningTranslocated:
            return "Move ChurchPolished Screens to the Applications folder, open it from there and check again."
        default:
            return error.localizedDescription
        }
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        cancel = cancellation
        received = 0
        progress = 0
        phase = .downloading
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        if expectedContentLength > 0 { downloadSize = Int64(expectedContentLength) }
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        received += Int64(length)
        if let downloadSize, downloadSize > 0 { progress = min(1, Double(received) / Double(downloadSize)) }
    }

    func showDownloadDidStartExtractingUpdate() {
        cancel = nil
        progress = nil
        phase = .preparing
    }

    func showExtractionReceivedProgress(_ progress: Double) { self.progress = progress }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        answer = reply
        progress = nil
        phase = .ready
        // The operator already chose to install, so Screens restarts now, unless a service began during the download
        // or the window was closed, which asks once more.
        if isOpen, restartReason == nil { self.reply(.install) }
        else if !isOpen { whenNothingIsLive { [weak self] in self?.open(byItself: true) } }
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        phase = .installing
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }

    func dismissUpdateInstallation() {
        answer = nil
        cancel = nil
        acknowledge = nil
        progress = nil
        stopWaiting()
        guard phase != .whatsNew else { return }
        phase = .idle
        window?.orderOut(nil)
        isOpen = false
    }

    /// Check for Updates while one is already waiting or under way brings it forward.
    func showUpdateInFocus() {
        stopWaiting()
        open()
    }
}
#else
/// What's New on iPad and iPhone: a sheet over the operator's window.
struct WhatsNewSheet: ViewModifier {
    @ObservedObject private var updates = AppUpdates.shared

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(get: { updates.isOpen }, set: { if !$0 { updates.run("show_whats_new", ["visible": false]) } })) {
            UpdateView(updates: updates).presentationBackground(Desk.panel).presentationDetents([.large])
        }
    }
}
#endif
