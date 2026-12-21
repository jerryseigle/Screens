import Combine
import Foundation
#if os(macOS)
import AppKit
#endif

/// Keeps the church's work safe: automatic backups with restore, the library folder, a log when the app stops
/// responding, and (on Mac) a guardian that holds the screens if Screens quits unexpectedly and brings it back
/// where it was.
@MainActor
final class LibraryManager: ObservableObject {
    static let shared = LibraryManager()

    @Published private(set) var backups: [URL] = []
    private weak var store: StudioStore?
    private var timer: Timer?
    private var snapshotObservation: AnyCancellable?
    private var watchdog: Watchdog?

    static var sessionFile: URL { StudioStore.defaultStorageURL }
    nonisolated static var freezeLogs: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/Screens")
    }

    func register(in store: StudioStore) {
        self.store = store
        let backupSchema = CommandField.structure([CommandField("backup_id", "string", "Backup name, its date and time."),
                                                   CommandField("size", "integer", "Bytes."), CommandField("automatic", "boolean", "Made automatically.")])
        store.registerNativeTool(name: "back_up_now", description: "Back up the library now: every service, presentation, theme and show setting. Media inside services is included.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("backup_id", "string", "The new backup.")])) { [self] _ in
            ["backup_id": try backUp(automatic: false).lastPathComponent]
        }
        store.registerNativeTool(name: "list_backups", description: "List backups of the library, newest first.", inputs: CommandField.structure([]),
                                 outputSchema: CommandField.structure([CommandField("backups", "array", "Backups.", items: backupSchema), CommandField("folder", "string", "Where they are kept.")]),
                                 readOnly: true) { [self] _ in
            refreshBackups()
            return ["backups": backups.map { url in
                ["backup_id": url.lastPathComponent, "size": (try? FileManager.default.attributesOfItem(atPath: url.appendingPathComponent("session.json").path)[.size] as? Int) ?? 0,
                 "automatic": FileManager.default.fileExists(atPath: url.appendingPathComponent("automatic").path)]
            }, "folder": LibraryPaths.backups.path]
        }
        store.registerNativeTool(name: "restore_backup", description: "Put the library back the way it was in a backup. The current library is backed up first, then Screens reopens with the restored library. Live displays are cleared by the reopen.",
                                 inputs: CommandField.structure([CommandField("backup_id", "string", "Backup from list_backups.")]),
                                 outputSchema: CommandField.structure([CommandField("restored", "boolean", "The backup was put in place and Screens is reopening.")])) { [self] args in
            let source = LibraryPaths.backups.appendingPathComponent(args["backup_id"] as? String ?? "").appendingPathComponent("session.json")
            guard FileManager.default.fileExists(atPath: source.path) else { throw StudioError("Choose a backup from list_backups.") }
            // A backup holds one workspace. Put into another, it would replace that one's contents, on every computer if it
            // is in the cloud. Backups from before December 2026 don't say which workspace they hold.
            let holds = (try? String(contentsOf: source.deletingLastPathComponent().appendingPathComponent("workspace"), encoding: .utf8))
            let open = Workspaces.shared.open
            if holds.map({ $0 != open.id }) ?? open.isCloud {
                throw StudioError("That backup is of \(holds.flatMap(Workspaces.shared.find)?.name ?? "another workspace"), not \(open.name). Open that workspace first, or open This Mac to restore an older backup.")
            }
            _ = try backUp(automatic: false)
            let target = Self.sessionFile
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.copyItem(at: source, to: target)
            relaunch()
            return ["restored": true]
        }
        store.registerNativeTool(name: "get_library_location", description: "Read where the library is: the session file, and the folder for music, backups and graphics.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                                    CommandField("session_file", "string", "The saved library file."), CommandField("folder", "string", "Folder for music, backups and graphics.")
                                 ]), readOnly: true) { _ in
            ["session_file": Self.sessionFile.path, "folder": LibraryPaths.root.path]
        }
        store.registerNativeTool(name: "move_library", description: "Move the library to another folder, such as a shared drive, and reopen Screens from there. The library file, its workspaces, music, backups and graphics are copied; the old copies are left in place.",
                                 inputs: CommandField.structure([CommandField("folder", "string", "Full path of the new folder.")]),
                                 outputSchema: CommandField.structure([CommandField("moved", "boolean", "Screens is reopening from the new folder.")])) { [self] args in
            let folder = URL(fileURLWithPath: ((args["folder"] as? String ?? "") as NSString).expandingTildeInPath)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in ["Music", "Backups", "Graphics"] {
                let from = LibraryPaths.root.appendingPathComponent(name), to = folder.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: from.path), !FileManager.default.fileExists(atPath: to.path) { try FileManager.default.copyItem(at: from, to: to) }
            }
            let file = folder.appendingPathComponent("Screens Library.json")
            if !FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.copyItem(at: Self.sessionFile, to: file)
                let workspaces = Workspaces.folder(for: file)
                if FileManager.default.fileExists(atPath: Workspaces.folder.path) {
                    try? FileManager.default.removeItem(at: workspaces)
                    try FileManager.default.copyItem(at: Workspaces.folder, to: workspaces)
                }
            }
            UserDefaults.standard.set(folder.path, forKey: LibraryPaths.folderKey)
            UserDefaults.standard.set(file.path, forKey: StudioStore.sessionPathKey)
            relaunch()
            return ["moved": true]
        }
        store.registerNativeTool(name: "open_library", description: "Open another library file, such as one on a shared drive or a backup copy, and reopen Screens with it. The current library stays where it is.",
                                 inputs: CommandField.structure([CommandField("path", "string", "Full path of a Screens library file, or empty to go back to the standard library.")]),
                                 outputSchema: CommandField.structure([CommandField("opened", "boolean", "Screens is reopening with that library.")])) { [self] args in
            let path = ((args["path"] as? String ?? "") as NSString).expandingTildeInPath
            if path.isEmpty {
                UserDefaults.standard.removeObject(forKey: StudioStore.sessionPathKey)
            } else {
                guard FileManager.default.fileExists(atPath: path), (try? JSONDecoder().decode(StudioSession.self, from: Data(contentsOf: URL(fileURLWithPath: path)))) != nil else {
                    throw StudioError("That file is not a Screens library.")
                }
                UserDefaults.standard.set(path, forKey: StudioStore.sessionPathKey)
            }
            relaunch()
            return ["opened": true]
        }
        store.registerNativeTool(name: "list_freeze_reports", description: "List reports Screens wrote when it stopped responding, newest first, with what was happening, for sending to whoever looks after the app.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("reports", "array", "Report files.", items: ["type": "object"])]),
                                 readOnly: true) { _ in
            let files = (try? FileManager.default.contentsOfDirectory(at: Self.freezeLogs, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            return ["reports": files.sorted { $0.lastPathComponent > $1.lastPathComponent }.map { ["file": $0.path, "name": $0.lastPathComponent] }]
        }
        store.registerNativeTool(name: "get_crash_protection", description: "Read whether a guardian holds the screens if Screens quits unexpectedly, and whether it is running now.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                                    CommandField("enabled", "boolean", "The guardian is turned on."), CommandField("running", "boolean", "The guardian is watching now.")
                                 ]), readOnly: true) { _ in
            ["enabled": OutputGuardian.enabled, "running": OutputGuardian.running]
        }
        store.registerNativeTool(name: "set_crash_protection", description: "Turn the guardian on or off. When on, if Screens quits unexpectedly the displays keep their last picture and Screens reopens with every display showing what it showed.",
                                 inputs: CommandField.structure([CommandField("enabled", "boolean", "Hold the screens and reopen after a crash.")]),
                                 outputSchema: CommandField.structure([CommandField("enabled", "boolean", "Turned on.")])) { args in
            OutputGuardian.enabled = args["enabled"] as? Bool ?? true
            if OutputGuardian.enabled { OutputGuardian.launchHelper() } else { OutputGuardian.stop() }
            return ["enabled": OutputGuardian.enabled]
        }
    }

    func start() {
        refreshBackups()
        backUpIfDue()
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in Task { @MainActor in self?.backUpIfDue() } }
        watchdog = Watchdog()
        OutputGuardian.restoreIfNeeded(store: store)
        OutputGuardian.launchHelper()
        if let store {
            snapshotObservation = store.rawOutputChanges.debounce(for: .seconds(1), scheduler: RunLoop.main)
                .sink { [weak store] _ in if let store { OutputGuardian.writeSnapshot(store) } }
        }
    }

    private func backUpIfDue() {
        guard let store, store.showSetup.backups.enabled else { return }
        let last = store.showSetup.library.lastBackup ?? backups.first.flatMap { try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate }
        guard last.map({ Date().timeIntervalSince($0) >= store.showSetup.backups.intervalHours * 3600 }) ?? true else { return }
        _ = try? backUp(automatic: true)
    }

    @discardableResult
    func backUp(automatic: Bool) throws -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let folder = LibraryPaths.backups.appendingPathComponent(formatter.string(from: Date()))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Self.sessionFile, to: folder.appendingPathComponent("session.json"))
        try Data(Workspaces.shared.openID.utf8).write(to: folder.appendingPathComponent("workspace"))
        if automatic { FileManager.default.createFile(atPath: folder.appendingPathComponent("automatic").path, contents: nil) }
        refreshBackups()
        let keep = store?.showSetup.backups.keep ?? 30
        for old in backups.dropFirst(keep) { try? FileManager.default.removeItem(at: old) }
        refreshBackups()
        store?.updateLive { $0.showSetup.library.lastBackup = Date() }
        return folder
    }

    private func refreshBackups() {
        let items = (try? FileManager.default.contentsOfDirectory(at: LibraryPaths.backups, includingPropertiesForKeys: nil)) ?? []
        backups = items.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("session.json").path) }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Opens Screens again with the library just put in place. iPadOS doesn't let an app reopen itself, so there the
    /// operator is asked to.
    func relaunch() {
        #if os(iOS)
        OutputGuardian.cleanExit()
        ServiceFiles.shared.issue = "Close Screens and open it again to use the library you chose."
        #else
        OutputGuardian.cleanExit()
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; open \"\(path)\""]
        try? task.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
        #endif
    }
}

/// Notices when the app stops responding: a background thread checks the main thread every two seconds, and if it
/// has not answered for eight, records what every thread is doing, once per freeze.
final class Watchdog: @unchecked Sendable {
    private var lastBeat = Date()
    private let lock = NSLock()
    private var reported = false

    init() {
        Thread.detachNewThread { [weak self] in
            while let self {
                DispatchQueue.main.async { self.lock.lock(); self.lastBeat = Date(); self.reported = false; self.lock.unlock() }
                Thread.sleep(forTimeInterval: 2)
                self.lock.lock()
                let stalled = Date().timeIntervalSince(self.lastBeat) > 8 && !self.reported
                if stalled { self.reported = true }
                self.lock.unlock()
                if stalled { Self.report() }
            }
        }
    }

    private static func report() {
        let folder = LibraryManager.freezeLogs
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let file = folder.appendingPathComponent("Freeze \(formatter.string(from: Date())).txt")
        #if os(macOS)
        let sample = Process()
        sample.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        sample.arguments = [String(ProcessInfo.processInfo.processIdentifier), "3", "-file", file.path]
        try? sample.run()
        #else
        // iPadOS can't sample the app from outside, so the report says when it froze and on which version.
        let info = Bundle.main.infoDictionary
        let lines = ["Screens stopped responding for more than eight seconds at \(formatter.string(from: Date())).",
                     "Version \(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? "")) on \(ProcessInfo.processInfo.operatingSystemVersionString)."]
        try? lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        #endif
    }
}
