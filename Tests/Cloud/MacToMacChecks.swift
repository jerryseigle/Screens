import AppKit
import Combine
import Foundation
@testable import Screens

/// Checks running one Mac from another, with two copies of Screens on this computer and a copy of Screens Cloud.
/// One plays the Mac in the building and one the Mac at home, each with its own library and preferences, so nothing
/// of the Screens on this Mac is read or changed. Their live video is drawn, so no camera opens.
/// Run with Scripts/check-mac-to-mac.sh after building the Mac app.
@main
@MainActor
struct MacToMacChecks {
    static let account = CloudAccount.shared, sync = WorkspaceSync.shared, other = OtherMac.shared, video = OtherMacVideo.shared
    static let service = CommandLine.arguments[1], folder = URL(fileURLWithPath: CommandLine.arguments[2]), role = CommandLine.arguments[3]
    static let run = folder.lastPathComponent.lowercased().filter(\.isLetter).prefix(12)
    static var church = ""
    static var store: StudioStore!

    @discardableResult
    static func web(_ method: String, _ path: String, _ body: JSONRecord? = nil) async throws -> Any {
        var request = URLRequest(url: URL(string: "\(service)/api/v1/\(path)")!)
        request.httpMethod = method
        request.setValue("Bearer local:maya-\(run)@check.test", forHTTPHeaderField: "authorization")
        if !church.isEmpty { request.setValue(church, forHTTPHeaderField: "x-church") }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "content-type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as! HTTPURLResponse).statusCode < 300 else { throw StudioError("\(method) \(path): \(String(decoding: data, as: UTF8.self))") }
        return try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
    }

    static func wait(_ what: String, _ seconds: Double = 25, until done: () throws -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while try !done() {
            guard Date() < end else {
                fatalError("\(role) timed out waiting: \(what). Sync \(sync.state) \(sync.message ?? ""); other \(other.connection); video \(video.state) \(video.notice ?? ""); issue \(ServiceFiles.shared.issue ?? "none"); there \(there())")
            }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
    }

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("\(role) failed: \(what). Issue: \(ServiceFiles.shared.issue ?? "none")") }
    }

    static func refuses(_ what: String, _ work: () async throws -> Void) async {
        do { try await work() } catch { return }
        fatalError("Should have been refused: \(what)")
    }

    static func signIn(_ name: String) async throws {
        var opened: URL?
        CloudAccount.open = { opened = $0 }
        account.update { $0.computerName = name }
        try account.signIn(creatingAccount: false)
        let query = URLComponents(url: opened!, resolvingAgainstBaseURL: false)!.queryItems!
        func value(_ name: String) -> String { query.first { $0.name == name }!.value! }
        let code = (try await web("POST", "app", ["challenge": value("challenge")]) as! JSONRecord)["code"] as! String
        check(account.finishSignIn(URL(string: "com.churchpolished.screens://signed-in?code=\(code)&state=\(value("state"))")!), "signing in")
        try await wait("signing in") { !account.signingIn && account.isSignedIn }
    }

    // MARK: The two sides talk through files, apart from the connection being checked

    static func write(_ name: String, _ value: JSONRecord) {
        try! JSONSerialization.data(withJSONObject: value).write(to: folder.appendingPathComponent(name), options: .atomic)
    }
    static func read(_ name: String) -> JSONRecord? {
        (try? Data(contentsOf: folder.appendingPathComponent(name))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? JSONRecord }
    }
    static func there() -> JSONRecord { read("building.json") ?? [:] }
    /// Someone in the building does this.
    static func atTheBuilding(_ name: String, _ args: JSONRecord = [:]) async throws {
        write("do.json", ["name": name, "args": args])
        try await wait("the building doing \(name)") { read("do.json") == nil }
    }
    static var shown: [String] { store.outputs.map(\.id) }
    static func assign(_ outputs: [String], to computer: String) async throws {
        for id in outputs { try store.perform("set_output_screen", ["output_id": id, "screen_id": computer + "/check"]) }
        try await wait("the displays to settle") { store.ownOutputs.filter { outputs.contains($0.id) }.allSatisfy { $0.assignedScreen == computer + "/check" } }
        try await Task.sleep(nanoseconds: 200_000_000)
    }

    /// Each Mac has its own displays, and one that is off can be prepared without sending it anything.
    static func prepare(_ booth: String, slides: [String]) async throws {
        let all = store.ownOutputs.map(\.id), home = account.settings.computerID
        check(all.count > 1 && shown == all, "with no screens chosen, every Mac shows every display")
        let theirs = Array(all.dropLast()), mine = all.last!
        try await assign(theirs, to: booth)
        check(shown == [mine], "a display on another Mac's screen leaves this one, but one with no screen stays")
        check(store.selectedOutput?.id == mine, "one that shows is selected")
        check(MacDisplays.shared.note(for: store.outputs[0])?.needsScreen == true, "it says it needs a screen")
        // One added here is this Mac's from the start, and one added while running the other is that Mac's.
        let added = try store.perform("add_output", ["name": "New one"])["output_id"] as! String
        check(shown == [mine, added] && MacDisplays.shared.owner(of: store.outputs[1]) == home, "a new display belongs to this Mac")
        check(MacDisplays.shared.number(of: store.outputs[1], in: store.ownOutputs) == 2, "its number in Settings is the one in the Display panel")
        try store.perform("run_other_mac", ["computer_id": booth])
        check(!shown.contains(added), "and doesn't show on the other")
        let addedThere = try store.perform("add_output", ["name": "New there"])["output_id"] as! String
        check(shown.contains(addedThere), "one added while running the other shows there")
        try store.perform("run_other_mac")
        check(shown == [mine, added], "and not here")
        try await wait("the new displays at the other Mac") { (there()["shown"] as? [String]).map { $0.contains(addedThere) && !$0.contains(added) } == true }
        for id in [added, addedThere] { try store.perform("remove_output", ["output_id": id]) }
        try await assign([mine], to: home)
        check(store.serviceFollowerIDs.allSatisfy { $0 == mine }, "Send to names only these")

        // While it is on.
        try store.perform("run_other_mac", ["computer_id": booth])
        check(shown == theirs, "choosing the other Mac shows only its displays")
        try await wait("running it once more") { other.connection == .running }
        check(shown == theirs && theirs.contains(store.selectedOutput?.id ?? ""), "and still does while running")

        // It shuts down while it is being run.
        write("do.json", ["name": "quit"])
        try await wait("noticing it is gone", 40) { other.connection == .lost && other.presence(booth) == .off }
        var sent = sync.messagesSent
        await refuses("a slide while it is lost") { try store.perform("take_service_slide", ["slide_id": slides[1]]) }
        try await Task.sleep(nanoseconds: 10_000_000_000)
        check(sync.messagesSent == sent, "nothing is sent while waiting for it")

        // Preparing it.
        try store.perform("run_other_mac", ["computer_id": booth])
        check(other.connection == .off && shown == theirs, "a Mac that is off can be chosen")
        check(!store.outputs.contains(where: \.hasContent), "with nothing on its displays")
        let ours = liveSlide(store.ownOutputs), place = store.session.servicePlayback
        sent = sync.messagesSent
        try store.perform("take_service_slide", ["slide_id": slides[1]])
        check(store.servicePlaybackSlideID == slides[1] && store.outputs.contains { $0.live?.slide.id == slides[1] }, "a slide shows as a preview")
        check(store.selectedSlide?.id == slides[1], "and is selected")
        try store.perform("step_workspace_playback", ["action": "next_slide"])
        check(store.servicePlaybackSlideID != nil && store.servicePlaybackSlideID != slides[1], "Next moves the preview")
        try store.perform("show_quick_message", ["text": "Try it"])
        check(store.outputs.contains { $0.channels?.message != nil } && !store.ownOutputs.contains { $0.channels?.message != nil }, "so does a message")
        try await store.performAsync("clear_output", ["output_id": theirs[0]])
        check(store.outputs[0].live == nil, "and clearing")
        check(liveSlide(store.ownOutputs) == ours && store.session.servicePlayback == place, "this Mac's own displays never change")
        await refuses("a macro there") { try await store.performAsync("run_macro", ["macro_id": read("ready.json")!["macro"]!]) }
        await refuses("streaming there") { try await store.performAsync("start_stream") }
        await refuses("a camera there") { try store.perform("show_video_input", ["video_input_id": "x"]) }
        let follows = store.outputs[0].displayLook.followsService
        try store.perform("set_output_look", ["output_id": theirs[0], "follows_service": !follows])
        check(store.outputs[0].displayLook.followsService == !follows, "its Look shows at once")
        try await wait("its Look saved to the workspace") { sync.state == .upToDate && sync.pendingCount == 0 && !sync.hasUnsentEdits }
        try await Task.sleep(nanoseconds: 9_000_000_000)
        check(sync.messagesSent == sent, "nothing was sent to a Mac that is off")
        check(store.session.outputs.first { $0.id == theirs[0] }?.displayLook.followsService == !follows, "the Look is in this library")

        // Back here, and a Mac with no displays of its own.
        try store.perform("run_other_mac")
        check(shown == [mine] && store.selectedOutput?.id == mine && liveSlide(store.ownOutputs) == ours, "back to this Mac's display")
        try await assign([mine], to: booth)
        check(store.outputs.map(\.name) == ["Preview"] && store.selectedOutput != nil, "a Mac with none of its own gets a preview")
        print("Each Mac shows its own displays, and one that is off is prepared with nothing sent to it.")
    }

    static func liveSlide(_ outputs: [StudioOutput]) -> [String] { outputs.map { $0.live?.slide.id ?? "" } }

    static func main() async throws {
        setvbuf(stdout, nil, _IONBF, 0)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let defaults = UserDefaults.standard
        let library = folder.appendingPathComponent("\(role)/session-v1.json")
        try FileManager.default.createDirectory(at: library.deletingLastPathComponent(), withIntermediateDirectories: true)
        defaults.set(library.path, forKey: StudioStore.sessionPathKey)
        defaults.set(service, forKey: "screens.cloud.test_address")
        let own = StudioSession.sample
        try JSONEncoder().encode(own.persisted()).write(to: library)
        store = ScreensSession.configured(StudioStore())
        ScreensSessionAccess.store = store
        account.start(store: store)
        Task {
            do { try await role == "building" ? building() : home() }
            catch { fatalError("\(role): \(error.localizedDescription)") }
        }
        NSApplication.shared.run()
    }

    // MARK: The Mac in the building

    static func building() async throws {
        church = (try await web("POST", "churches", ["name": "Two Macs"]) as! JSONRecord)["id"] as! String
        try await signIn("Booth Mac")
        let id = try await store.performAsync("duplicate_workspace", ["workspace_id": Workspaces.shared.openID, "name": "Sunday", "in_cloud": true])["workspace_id"] as! String
        let macro = try store.perform("create_macro", ["name": "Check"])["macro_id"] as! String
        try store.perform("update_macro", ["macro_id": macro, "actions": [["command": "show_quick_message", "arguments": ["text": "From a macro"]] as JSONRecord]])
        let timer = try store.perform("create_timer", ["name": "Check timer", "kind": "countdown"])["timer_id"] as! String
        for name in ["Center", "Left", "Wide"] { try store.perform("create_video_input", ["name": name, "source_id": "ndi:\(name)"]) }
        try store.perform("take_service_slide", ["slide_id": store.service.items[0].slides[0].id])
        // Each input is one flat color, so the other Mac can tell them apart.
        LiveVideoGrid.frame = { input in
            let color: NSColor = input.name == "Center" ? .red : input.name == "Left" ? .green : .blue
            let context = CGContext(data: nil, width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 640, height: 360))
            return context.makeImage()
        }
        try await wait("the first sync") { sync.state == .upToDate && sync.pendingCount == 0 }
        write("ready.json", ["church": church, "workspace": id, "macro": macro, "timer": timer])
        while true {
            write("building.json", ["shown": shown, "live": liveSlide(store.ownOutputs), "service": store.service.id, "selected": store.selectedSlide?.id ?? "",
                                    "visitors": MacVisitors.shared.visitors.map(\.person), "watching": MacVisitors.shared.visitors.filter(\.watching).count,
                                    "message": store.ownOutputs.first?.channels?.message != nil, "timer": store.ownShowLive.timers[timer]?.running == true,
                                    "remote": account.settings.remoteControl, "title": store.service.items[0].title])
            if let order = read("do.json") {
                if order["name"] as? String == "quit" { exit(0) }
                _ = try await store.performAsync(order["name"] as! String, order["args"] as? JSONRecord ?? [:])
                try FileManager.default.removeItem(at: folder.appendingPathComponent("do.json"))
            }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
    }

    // MARK: The Mac at home

    static func average(_ image: CGImage) -> NSColor {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return NSColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
    }

    static func home() async throws {
        try await wait("the building", 60) { read("ready.json") != nil }
        let ready = read("ready.json")!
        church = ready["church"] as! String
        try await signIn("Home Mac")
        try await Workspaces.shared.open(ready["workspace"] as! String)
        try await wait("the workspace here") { sync.state == .upToDate && store.service.items.count > 1 }
        let slides = store.service.items.filter { $0.kind != .announcement || $0.id == "welcome" }.flatMap(\.slides).map(\.id)
        try store.perform("take_service_slide", ["slide_id": slides[3]])
        let ours = liveSlide(store.ownOutputs)
        check(other.available.isEmpty, "a Mac that doesn't let others run it can't be run")
        try await wait("the Mac in the building in the menu") { other.choices.map(\.name) == ["Booth Mac"] }
        let booth = other.choices[0].id
        try await wait("it shows as on") { other.presence(booth) == .closed }
        await refuses("running it anyway") { try store.perform("run_other_mac", ["computer_id": "someone"]) }

        // Choosing it.
        try await atTheBuilding("set_remote_control", ["enabled": true])
        try await wait("the Mac in the building to be listed") { other.available.map(\.name) == ["Booth Mac"] }
        let began = Date()
        try store.perform("run_other_mac", ["computer_id": other.available[0].id])
        try await wait("running it") { other.connection == .running }
        print(String(format: "Running the other Mac after %.2f s.", Date().timeIntervalSince(began)))
        check(liveSlide(store.outputs) == there()["live"] as? [String], "the displays there show here")
        check(store.servicePlaybackSlideID == slides[0] && store.selectedSlide?.id == slides[0], "its place in the service")
        check(liveSlide(store.ownOutputs) == ours, "this Mac's own displays are untouched")
        try await wait("the building seeing who it is") { (there()["visitors"] as? [String])?.count == 1 }

        // Running the service.
        var times: [Double] = []
        for slide in [slides[1], slides[2], slides[4], slides[5]] {
            let sent = Date()
            try store.perform("take_service_slide", ["slide_id": slide])
            try await wait("a slide taken from here") { store.servicePlaybackSlideID == slide }
            times.append(Date().timeIntervalSince(sent))
            check((there()["live"] as! [String]).contains(slide) || liveSlide(store.outputs).contains(slide), "live there")
        }
        print("Slides show there and back here in " + times.map { String(format: "%.2f", $0) }.joined(separator: ", ") + " s.")
        try store.perform("step_service_playback", ["action": "next_slide"])
        try await wait("Next") { store.servicePlaybackSlideID == slides[6] }
        check(store.selectedSlide?.id == slides[6], "the slide grid follows")
        try store.perform("run_macro", ["macro_id": ready["macro"]!])
        try await wait("a macro") { there()["message"] as? Bool == true && store.outputs[0].channels?.message != nil }
        try store.perform("start_timer", ["timer_id": ready["timer"]!])
        try await wait("a timer") { store.showLive.timers[ready["timer"] as! String]?.running == true && there()["timer"] as? Bool == true }
        check(store.ownShowLive.timers[ready["timer"] as! String]?.running != true, "only there")
        try store.perform("clear_every_display")
        try await wait("Clear") { !store.outputs.contains(where: \.hasContent) }
        check(liveSlide(store.ownOutputs) == ours, "this Mac's own displays are still untouched")
        print("Next, macros, timers and clearing run there and not here.")

        // Nothing is sent while nothing changes, even with a timer running.
        var reports = 0
        let counting = other.$report.dropFirst().sink { _ in reports += 1 }
        try await Task.sleep(nanoseconds: 3_000_000_000)
        counting.cancel()
        check(reports == 0, "\(reports) reports while nothing changed")

        // An edit here is there before the slide that needs it.
        let words = try store.perform("duplicate_slide", ["slide_id": slides[1]])
        let made = words["slide_id"] as? String ?? store.service.items[0].slides.last!.id
        try store.perform("take_service_slide", ["slide_id": made])
        try await wait("a slide made just now") { store.servicePlaybackSlideID == made }
        print("A slide made here goes live there at once.")

        // Someone there takes over, and both see it.
        try await atTheBuilding("take_service_slide", ["slide_id": slides[0]])
        try await wait("a slide taken there") { store.servicePlaybackSlideID == slides[0] && store.selectedSlide?.id == slides[0] }
        // What can't be done from here.
        await refuses("a command that isn't for running a service") {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                Task { do { _ = try await other.run("delete_service", [:]); done.resume() } catch { done.resume(throwing: error) } }
            }
        }
        await refuses("changing a mixer's device") { _ = try await other.run("update_audio_input", ["audio_input_id": "x", "audio_device_uid": "y"]) }
        await refuses("a slide that isn't there") { try await store.performAsync("take_service_slide", ["slide_id": "missing"]) }
        print("Both can run it, and only a service's own commands go across.")

        // Live video.
        try store.perform("show_controls_drawer", ["visible": true, "tab": "video"])
        try store.perform("set_video_live_preview", ["enabled": true])
        try await Task.sleep(nanoseconds: 500_000_000)
        check(video.state == .off && other.report!.sharesVideo == false, "no video until someone there turns it on")
        let asked = Date()
        try await atTheBuilding("set_remote_video", ["enabled": true])
        let inputs = other.report!.videoInputs
        check(inputs.map(\.name) == ["Center", "Left", "Wide"], "its inputs")
        func color(_ index: Int) -> NSColor? { video.frame(for: inputs[index].id).map(average) }
        func isRed(_ c: NSColor?) -> Bool { c.map { $0.redComponent > 0.6 && $0.greenComponent < 0.4 && $0.blueComponent < 0.4 } ?? false }
        func isGreen(_ c: NSColor?) -> Bool { c.map { $0.greenComponent > 0.6 && $0.redComponent < 0.4 } ?? false }
        func isBlue(_ c: NSColor?) -> Bool { c.map { $0.blueComponent > 0.6 && $0.redComponent < 0.4 } ?? false }
        try await wait("live video") { isRed(color(0)) && isGreen(color(1)) && isBlue(color(2)) }
        print(String(format: "Three inputs arrive as live video after %.2f s.", Date().timeIntervalSince(asked)))
        try await wait("the building seeing that someone watches") { there()["watching"] as? Int == 1 }
        let small = video.frame(for: inputs[1].id)!.width
        try store.perform("enlarge_video_input", ["video_input_id": inputs[1].id])
        try await wait("a larger picture") { (video.frame(for: inputs[1].id)?.width ?? 0) > small && isGreen(color(1)) && isRed(color(0)) }
        try store.perform("show_controls_drawer", ["visible": false])
        try await wait("video stopping when nobody looks") { video.state == .off && there()["watching"] as? Int == 0 }
        try store.perform("show_controls_drawer", ["visible": true, "tab": "video"])
        try await wait("and starting again") { video.state == .on && isGreen(color(1)) }
        try await atTheBuilding("set_remote_video", ["enabled": false])
        try await wait("video turned off there") { video.state == .stopped || video.state == .off }
        check(other.connection == .running, "the service can still be run")
        print("Live video enlarges, stops when nobody looks, and ends when someone there turns it off.")

        // Stop there.
        let live = liveSlide(store.outputs)
        try await atTheBuilding("set_remote_control", ["enabled": false])
        try await wait("being stopped") { other.mac == nil }
        check(there()["live"] as? [String] == live, "what was live there stays up")
        check(liveSlide(store.outputs) == ours, "this Mac's displays are back")
        check(ServiceFiles.shared.issue?.contains("stopped") == true, "and it says why")
        ServiceFiles.shared.issue = nil
        try await wait("nobody running it") { (there()["visitors"] as? [String])?.isEmpty == true }

        // The internet drops here.
        try await atTheBuilding("set_remote_control", ["enabled": true])
        try await wait("being listed again") { !other.available.isEmpty }
        try store.perform("run_other_mac", ["computer_id": other.available[0].id])
        try await wait("running it again") { other.connection == .running }
        sync.reconnect()
        check(other.connection == .lost, "a dropped connection shows")
        await refuses("a command while it is lost") { try store.perform("clear_every_display") }
        check((there()["live"] as? [String]) == live, "the building keeps showing")
        try await wait("coming back by itself") { other.connection == .running }
        try store.perform("run_other_mac")
        check(other.mac == nil && liveSlide(store.outputs) == ours, "back to this Mac")
        try await wait("leaving") { (there()["visitors"] as? [String])?.isEmpty == true }
        print("Stopped from there, a dropped connection, and back to this Mac.")

        try await prepare(booth, slides: slides)
        print("Verified running one Mac from another.")
        exit(0)
    }
}
