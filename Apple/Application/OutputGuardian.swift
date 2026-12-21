#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Combine
import CoreImage
import Foundation

/// Holds the screens if Screens quits unexpectedly. While the app runs it saves what each display shows. On Mac a
/// small helper (Screens started with --output-guardian) watches the app: if the app stops without quitting
/// normally, the helper covers each display with its last picture, opens Screens again, and steps aside once Screens
/// has put every display back where it was. iPadOS lets no helper run, so there Screens itself puts every display
/// back the next time it opens after an unexpected quit.
@MainActor
enum OutputGuardian {
    #if os(macOS)
    static var helper: Process?
    #endif
    private static var observation: AnyCancellable?
    private static var capture: FeedCapture?
    static let folder = LibraryPaths.cache.appendingPathComponent("Guardian")
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "studio.guardian.enabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "studio.guardian.enabled") }
    }

    private struct Snapshot: Codable {
        var outputs: [StudioOutput]
        var routes: [String: String]
        var displays: [String: UInt32]
        /// Where Next goes from, and the running timers, so the service carries on where it was.
        var position: ServicePlaybackPosition?
        var live: ShowLive?
    }

    /// Whether the guardian is watching now.
    static var running: Bool {
        #if os(macOS)
        helper?.isRunning ?? false
        #else
        watching
        #endif
    }

    /// Stops watching, for when the operator turns the guardian off.
    static func stop() {
        #if os(macOS)
        helper?.terminate()
        #else
        watching = false
        cleanExit()
        #endif
    }

    #if os(iOS)
    private static var watching = false

    /// Marks this run as not yet finished, so the next launch knows if it ended unexpectedly.
    static func launchHelper() {
        guard enabled, !watching else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("clean-exit"))
        FileManager.default.createFile(atPath: folder.appendingPathComponent("running").path, contents: Data())
        watching = true
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { cleanExit() }
        }
    }

    /// A normal quit: the next launch leaves the displays alone.
    static func cleanExit() {
        FileManager.default.createFile(atPath: folder.appendingPathComponent("clean-exit").path, contents: Data())
    }

    /// The last run ended without quitting normally while the guardian was on.
    private static var endedUnexpectedly: Bool {
        let manager = FileManager.default
        return manager.fileExists(atPath: folder.appendingPathComponent("running").path)
            && !manager.fileExists(atPath: folder.appendingPathComponent("clean-exit").path)
    }
    #else
    static func launchHelper() {
        guard enabled, helper?.isRunning != true, !ProcessInfo.processInfo.arguments.contains("--screens-ui-test"),
              let executable = Bundle.main.executableURL else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("clean-exit"))
        let process = Process()
        process.executableURL = executable
        process.arguments = ["--output-guardian", String(ProcessInfo.processInfo.processIdentifier)]
        try? process.run()
        helper = process
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { cleanExit() }
        }
    }

    /// A normal quit: the helper sees the marker and leaves the screens alone.
    static func cleanExit() {
        FileManager.default.createFile(atPath: folder.appendingPathComponent("clean-exit").path, contents: Data())
        helper?.terminate()
    }
    #endif

    /// Saves the live state and a picture of each display shown on a physical screen.
    static func writeSnapshot(_ store: StudioStore) {
        guard enabled else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let routes = OutputRouter.shared.routes.filter { $0.value != "preview" }
        var displays: [String: UInt32] = [:]
        for (output, destination) in routes {
            if let number = UInt32(destination.replacingOccurrences(of: "monitor-", with: "").components(separatedBy: "-").first ?? "") { displays[output] = number }
        }
        let snapshot = Snapshot(outputs: store.session.outputs, routes: routes, displays: displays, position: store.session.servicePlayback, live: store.session.showLive)
        if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: folder.appendingPathComponent("live.json"), options: .atomic) }
        #if os(macOS)
        // The helper covers each display with these pictures; iPadOS has no helper to show them.
        if capture == nil { capture = try? FeedCapture(size: .fullHD) }
        for (id, _) in routes {
            guard let output = store.ownOutputs.first(where: { $0.id == id }), let buffer = capture?.image(for: output) else { continue }
            let image = CIImage(cvPixelBuffer: buffer)
            if let data = CIContext().jpegRepresentation(of: image, colorSpace: CGColorSpaceCreateDeviceRGB()) {
                try? data.write(to: folder.appendingPathComponent(id + ".jpg"), options: .atomic)
            }
        }
        #endif
    }

    /// After an unexpected quit, puts each display back as it was and tells the helper it can step aside.
    static func restoreIfNeeded(store: StudioStore?) {
        #if os(macOS)
        let reopened = ProcessInfo.processInfo.arguments.contains("--restore-live")
        #else
        let reopened = enabled && endedUnexpectedly
        #endif
        guard let store, reopened,
              let data = try? Data(contentsOf: folder.appendingPathComponent("live.json")),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        store.updateLive { session in
            if let position = snapshot.position, position.serviceID == session.service.id { session.servicePlayback = position }
            if let live = snapshot.live { session.showLive = live }
            for saved in snapshot.outputs {
                guard let index = session.outputs.firstIndex(where: { $0.id == saved.id }) else { continue }
                session.outputs[index].live = saved.live
                session.outputs[index].channels = saved.channels
            }
        }
        for (output, destination) in snapshot.routes { _ = try? store.perform("open_output", ["output_id": output, "destination_id": destination]) }
        ShowAutomation.shared.log("guardian", "Screens reopened after an unexpected quit and put every display back.", ok: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            FileManager.default.createFile(atPath: folder.appendingPathComponent("restored").path, contents: Data())
        }
    }

    #if os(macOS)
    // MARK: The helper process

    /// Runs the guardian instead of the app when Screens is started with --output-guardian. Never returns.
    static func runIfRequested() {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--output-guardian"), arguments.indices.contains(flag + 1), let parent = Int32(arguments[flag + 1]) else { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        // The helper shares Screens' identity, so a request to quit Screens can reach it. It passes the request on
        // and keeps guarding until Screens itself has quit normally.
        let forwarder = GuardianDelegate(parent: parent)
        app.delegate = forwarder
        let folder = LibraryPaths.cache.appendingPathComponent("Guardian")
        var windows: [NSWindow] = []
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { timer in
            guard kill(parent, 0) != 0 else { return }
            timer.invalidate()
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent("clean-exit").path) { exit(0) }
            // Cover each display with its last picture before anything else.
            if let data = try? Data(contentsOf: folder.appendingPathComponent("live.json")),
               let snapshot = try? JSONDecoder().decode(GuardianSnapshot.self, from: data) {
                for (output, display) in snapshot.displays {
                    guard let screen = NSScreen.screens.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display }),
                          let image = NSImage(contentsOf: folder.appendingPathComponent(output + ".jpg")) else { continue }
                    let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
                    window.level = .screenSaver
                    window.backgroundColor = .black
                    window.collectionBehavior = [.canJoinAllSpaces, .stationary]
                    let view = NSImageView(image: image)
                    view.imageScaling = .scaleAxesIndependently
                    window.contentView = view
                    window.setFrame(screen.frame, display: true)
                    window.orderFrontRegardless()
                    windows.append(window)
                }
            }
            try? FileManager.default.removeItem(at: folder.appendingPathComponent("restored"))
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.arguments = ["--restore-live"]
            configuration.createsNewApplicationInstance = true
            if let app = Bundle.main.bundleURL as URL? { NSWorkspace.shared.openApplication(at: app, configuration: configuration) }
            let started = Date()
            Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
                if FileManager.default.fileExists(atPath: folder.appendingPathComponent("restored").path) || Date().timeIntervalSince(started) > 90 {
                    windows.forEach { $0.orderOut(nil) }
                    exit(0)
                }
            }
        }
        app.run()
        exit(0)
    }

    private struct GuardianSnapshot: Codable { var displays: [String: UInt32] }
    #endif
}

#if os(macOS)

private final class GuardianDelegate: NSObject, NSApplicationDelegate {
    let parent: Int32
    init(parent: Int32) { self.parent = parent }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard kill(parent, 0) == 0, let screens = NSRunningApplication(processIdentifier: parent) else { return .terminateNow }
        screens.terminate()
        return .terminateCancel
    }
}
#endif
