import AppKit
@testable import Screens

/// Updates a test copy of Screens for real, from a list of versions on this computer: held back while something is
/// live, a list and a download that were changed refused, then downloaded, put in place and opened again.
/// Run with Scripts/check-updates.sh after building the Mac app.
@main
@MainActor
struct UpdateChecks {
    static let store = ScreensSession.store
    static let updates = AppUpdates.shared
    static let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["UPDATE_FOLDER"]!)

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task {
            do { try await check() } catch { fail(error.localizedDescription) }
        }
        app.run()
    }

    static func check() async throws {
        // Something live that goes to another computer over NDI, without any equipment.
        let output = store.ownOutputs[0].id
        try store.perform("set_ndi_output", ["output_id": output, "enabled": true])
        func goLive() throws { try store.perform("show_quick_message", ["text": "Live", "output_id": output]) }
        func clear() throws { try store.perform("clear_output", ["output_id": output]) }

        try serve("good.xml")
        try goLive()
        guard updates.liveReason != nil else { return fail("The message didn't count as live.") }
        updates.start(store)
        try await expect(updates.waiting, "The update wasn't found when Screens opened.")
        try await Task.sleep(for: .seconds(5))
        guard !updates.isOpen else { return fail("The window opened while something was live.") }
        try clear()
        try await expect(updates.isOpen && updates.phase == .available, "The window didn't open once nothing was live.")
        guard updates.newVersion == "9.9.9", updates.notes.map(\.version) == ["9.9.9", "9.9.8"] else { return fail("Wrong version or notes: \(updates.newVersion ?? "none"), \(updates.notes.map(\.version)).") }
        picture("available")
        try answer("later")
        try await expect(updates.phase == .idle && !updates.isOpen, "Later didn't close the window.")

        // Nothing newer, a list changed after it was signed, and a download that isn't the one that was signed.
        try await checkNow("same.xml", ends: .upToDate)
        picture("up-to-date")
        try answer("close")
        try await checkNow("changed.xml", ends: .failed)
        picture("failed")
        try answer("close")
        try await checkNow("wrong-file.xml", ends: .available)
        try answer("install")
        try await expect(updates.phase == .failed, "A download that isn't ours was accepted (\(updates.phase)).")
        try answer("close")

        // A service that begins during the download is never cut off.
        try await checkNow("good.xml", ends: .available)
        try answer("install")
        try goLive()
        try await expect(updates.phase == .ready, "The update didn't get ready (\(updates.phase), \(updates.message ?? "")).")
        picture("ready-while-live")
        do { try answer("install"); return fail("Screens would have restarted while something was live.") } catch {}
        try clear()
        print("Verified the quiet check, waiting while live, Later, up to date, and refusing a changed list or download.")
        try answer("install")
        try await expect(false, "Screens didn't close for the update.")
    }

    static func checkNow(_ list: String, ends phase: AppUpdates.Phase) async throws {
        try await expect(updates.phase == .idle, "The last check didn't finish.")
        try await Task.sleep(for: .milliseconds(300))
        try serve(list)
        try store.perform("check_for_updates", [:])
        try await expect(updates.phase == phase, "\(list) ended with \(updates.phase): \(updates.message ?? "").")
    }

    static func serve(_ list: String) throws {
        try Data(contentsOf: folder.appendingPathComponent(list)).write(to: folder.appendingPathComponent("mac.xml"))
    }

    static func answer(_ choice: String) throws { try store.perform("answer_update", ["choice": choice]) }

    /// Waits up to fifteen seconds for something to be true, so a busy computer never fails the check.
    static func expect(_ condition: @autoclosure () -> Bool, _ message: @autoclosure () -> String) async throws {
        for _ in 0..<150 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        fail(message())
        try await Task.sleep(for: .seconds(60))
    }

    static func fail(_ message: String) {
        print("FAILED: " + message)
        exit(1)
    }

    static func picture(_ name: String) {
        guard let pictures = ProcessInfo.processInfo.environment["PICTURES"], let view = updates.visibleWindow?.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: pictures + "/" + name + ".png"))
    }
}
