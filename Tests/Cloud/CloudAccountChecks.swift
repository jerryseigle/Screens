import AppKit
import Foundation
@testable import Screens

/// Checks the app's side of Screens Cloud against a service running on this computer: signing in, workspaces, syncing
/// with other computers, media, deleting and signing out. It keeps its own preferences and library, so nothing of the
/// Screens on this Mac is read or changed.
/// Run with Scripts/check-cloud-account.sh after building the Mac app.
@main
@MainActor
struct CloudAccountChecks {
    static let account = CloudAccount.shared, workspaces = Workspaces.shared, sync = WorkspaceSync.shared, media = CloudMedia.shared
    static let service = CommandLine.arguments[1]
    static let run = UUID().uuidString.prefix(8).lowercased()
    static var church = ""

    /// The website, signed in as a person.
    @discardableResult
    static func web(_ method: String, _ path: String, _ body: JSONRecord? = nil, as email: String = "maya") async throws -> Any {
        var request = URLRequest(url: URL(string: "\(service)/api/v1/\(path)")!)
        request.httpMethod = method
        request.setValue("Bearer local:\(email)-\(run)@check.test", forHTTPHeaderField: "authorization")
        if !church.isEmpty { request.setValue(church, forHTTPHeaderField: "x-church") }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "content-type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as! HTTPURLResponse).statusCode
        guard status < 300 else { throw StudioError("\(method) \(path): \(status) \(String(decoding: data, as: UTF8.self))") }
        return try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
    }

    static func wait(_ what: String, _ seconds: Double = 25, until done: () async throws -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while try await !done() {
            guard Date() < end else {
                fatalError("Timed out waiting: \(what). State \(sync.state), \(sync.message ?? "no message"); media \(media.message ?? "no message"); problem \(account.problem?.message ?? "none")")
            }
            try await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("Failed: \(what). Problem: \(account.problem?.message ?? "none"); sync \(sync.state) \(sync.message ?? "")") }
    }

    static func refuses(_ what: String, _ work: () async throws -> Void) async {
        do { try await work() } catch { return }
        fatalError("Should have been refused: \(what)")
    }

    static func services(_ id: String) async throws -> [JSONRecord] {
        let answer = try await web("GET", "w/\(id)/changes?since=0") as! JSONRecord
        return (answer["records"] as! [JSONRecord]).filter { ($0["key"] as! String).hasPrefix("service:") && $0["deleted"] as? Bool != true }
    }

    static func title(_ id: String) async throws -> [String] {
        try await services(id).compactMap { (try JSONSerialization.jsonObject(with: Data(($0["data"] as! String).utf8)) as! JSONRecord)["title"] as? String }
    }

    /// An edit to the open service's title made in a browser.
    static func retitle(_ id: String, _ service: String, _ title: String) async throws {
        let record = try await services(id).first { $0["key"] as! String == "service:\(service)" }!
        var value = try JSONSerialization.jsonObject(with: Data((record["data"] as! String).utf8)) as! JSONRecord
        value["title"] = title
        try await web("POST", "w/\(id)/push", ["changes": [["key": record["key"]!, "base_rev": record["rev"]!, "edited_at": Date().timeIntervalSince1970 * 1000,
                                                             "data": String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)] as JSONRecord]])
    }

    static func signIn() async throws {
        var opened: URL?
        CloudAccount.open = { opened = $0 }
        try account.signIn(creatingAccount: false)
        let query = URLComponents(url: opened!, resolvingAgainstBaseURL: false)!.queryItems!
        func value(_ name: String) -> String { query.first { $0.name == name }!.value! }
        check(opened!.path == "/connect" && !opened!.absoluteString.contains("verifier"), "the page gets only the secret's hash")
        let code = (try await web("POST", "app", ["challenge": value("challenge")]) as! JSONRecord)["code"] as! String
        check(account.finishSignIn(URL(string: "com.churchpolished.screens://signed-in?code=\(code)&state=someone-else")!), "the address is for signing in")
        check(!account.isSignedIn && account.problem != nil, "an answer to someone else's sign-in is refused")
        account.dismissProblem()
        check(account.finishSignIn(URL(string: "com.churchpolished.screens://signed-in?code=\(code)&state=\(value("state"))")!), "signing in")
        try await wait("signing in") { !account.signingIn }
        check(account.problem == nil && account.isSignedIn, "signed in")
    }

    static func main() async throws {
        setvbuf(stdout, nil, _IONBF, 0)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let defaults = UserDefaults.standard
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("screens-cloud-account-\(run)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let library = folder.appendingPathComponent("session-v1.json")
        defaults.set(library.path, forKey: StudioStore.sessionPathKey)
        defaults.set(service, forKey: "screens.cloud.test_address")

        // A computer with its own library, and a workspace kept only on it.
        var own = StudioSession.sample
        own.service.title = "My own service"
        try JSONEncoder().encode(own.persisted()).write(to: library)
        let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.representation(using: .png, properties: [:])! + Data(run.utf8)
        let pictureID = MediaAsset.identifier(for: picture)

        let store = StudioStore()
        ScreenChoices.shared.register(in: store)
        CloudCommands.register(in: store)
        account.start(store: store)
        let saved = try JSONDecoder().decode(CloudAccountSettings.self, from: defaults.data(forKey: "screens.cloud.account") ?? Data())
        check(saved.computerID == account.settings.computerID, "the computer keeps its ID from the first launch")
        let computer = account.settings.computerID
        check(store.recoveryMessage == nil, "the library opens: \(store.recoveryMessage ?? "")")
        check(workspaces.openID == Workspace.thisMacID && workspaces.all.count == 1 && store.service.title == "My own service", "a new computer opens its own library")
        let old = try await store.performAsync("duplicate_workspace", ["workspace_id": Workspace.thisMacID, "name": "Local", "in_cloud": false])["workspace_id"] as! String
        try store.perform("rename_service", ["title": "Workspace service"])
        try store.perform("import_media", ["name": "Check picture", "mime_type": "image/png", "data": picture.base64EncodedString()])
        check(!workspaces.open.isCloud, "kept only on this Mac")
        try await workspaces.open(Workspace.thisMacID)
        check(store.service.title == "My own service", "This Mac is the computer's own library")
        try await workspaces.open(old)
        check(store.service.title == "Workspace service", "and back")
        check(!store.service.media.filter { $0.id == pictureID }.isEmpty, "with its media")
        print("This Mac and a workspace kept only on it stay apart.")

        // Signing in, then a workspace goes up.
        await refuses("the cloud without signing in") { _ = try await workspaces.create(name: "X", inCloud: true) }
        church = (try await web("POST", "churches", ["name": "Check Church"]) as! JSONRecord)["id"] as! String
        try await signIn()
        check(account.settings.churchName == "Check Church" && account.isOwner, "whose account it is")
        check(store.service.title == "Workspace service", "signing in changes nothing that is open")
        try await store.performAsync("set_cloud_page", ["prompt": "keep_in_cloud", "prompt_target": old])
        try await store.performAsync("finish_cloud_prompt", ["answer": "confirm"])
        let cloud = workspaces.openID
        check(cloud != old && workspaces.open.isCloud && workspaces.find(old) == nil, "the workspace is in the cloud")
        try await wait("the first sync") { sync.state == .upToDate && sync.pendingCount == 0 }
        check(try await title(cloud).contains("Workspace service"), "its services are in the cloud")
        let syncing = try WorkspaceRecords.mediaAssets(in: store.session).filter { $0.syncsToCloud && $0.isHere }.count
        try await wait("its media") { media.files.count == syncing && media.waitingUploads == 0 }
        check(media.isStored(pictureID) && account.usedBytes > 0, "its media is in the cloud")
        print("Signed in and moved a workspace to the cloud with \(syncing) media files.")

        // This computer's own settings are in the cloud. Someone sets it up while it is in another workspace, and it has
        // that when it comes back, with nothing of theirs overwritten by what it had.
        func ownRecord(_ field: String) async throws -> JSONRecord? {
            let answer = try await web("GET", "w/\(cloud)/changes?since=0") as! JSONRecord
            return (answer["records"] as! [JSONRecord]).first { $0["key"] as! String == "show:computer/\(computer)/\(field)" }
        }
        func push(_ field: String, _ value: Any) async throws {
            let revision = try await ownRecord(field)?["rev"] ?? 0
            try await web("POST", "w/\(cloud)/push", ["changes": [["key": "show:computer/\(computer)/\(field)", "base_rev": revision, "edited_at": Date().timeIntervalSince1970 * 1000,
                                                                 "data": String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)] as JSONRecord]])
        }
        try await wait("its own settings") { try await ownRecord("director") != nil && sync.pendingCount == 0 && sync.state == .upToDate }
        check(!store.showSetup.director.enabled, "Director starts off")
        try await workspaces.open(Workspace.thisMacID)
        try await push("waiting", [["command": "set_director", "arguments": ["enabled": true, "wait_seconds": 11]], ["command": "set_band_sync", "arguments": ["vocal_channels": [4, 5]]]])
        try await workspaces.open(cloud)
        try await wait("what was set up for it") { store.showSetup.director.enabled && store.showSetup.director.waitSeconds == 11 && store.showSetup.band.followedChannels == [4, 5] }
        try await wait("saying it is done") {
            let left = try await ownRecord("waiting")?["data"] as? String, done = try await ownRecord("director")?["data"] as? String
            return left == "[]" && done?.contains("11") == true && sync.pendingCount == 0
        }
        // And while it is open.
        var director = try JSONSerialization.jsonObject(with: Data((try await ownRecord("director")!["data"] as! String).utf8)) as! JSONRecord
        director["waitSeconds"] = 7
        try await push("director", director)
        try await wait("a change while it is open") { store.showSetup.director.waitSeconds == 7 }
        try store.perform("set_director", ["enabled": false])
        try await wait("a change made here") { (try await ownRecord("director")?["data"] as? String)?.contains("\"enabled\":false") == true && sync.pendingCount == 0 }
        let settled = try await ownRecord("director")!["rev"] as! NSNumber
        try await Task.sleep(nanoseconds: 2_000_000_000)
        check(try await ownRecord("director")!["rev"] as! NSNumber == settled, "it settles")
        print("Set up from elsewhere while it was away, and while it was open.")

        // Edits go both ways.
        let open = store.service.id
        try store.perform("rename_service", ["title": "Edited on the Mac"])
        try await wait("an edit made here") { try await title(cloud).contains("Edited on the Mac") }
        try await retitle(cloud, open, "Edited in a browser")
        try await wait("an edit made elsewhere", 8) { store.service.title == "Edited in a browser" }
        print("Edits go both ways over the live connection.")

        // Paused edits wait here, and the later of two edits wins with the other kept.
        try await store.performAsync("set_sync_paused", ["paused": true])
        try store.perform("rename_service", ["title": "Made while paused"])
        try await Task.sleep(nanoseconds: 2_000_000_000)
        check(try await !title(cloud).contains("Made while paused"), "nothing goes out while paused")
        try await retitle(cloud, open, "Later, in a browser")
        try await store.performAsync("set_sync_paused", ["paused": false])
        try await wait("resuming") { sync.state == .upToDate && sync.pendingCount == 0 }
        check(try await title(cloud).contains(store.service.title), "both sides agree: \(store.service.title)")
        let replaced = try await store.performAsync("list_replaced_changes")["changes"] as! [JSONRecord]
        check(!replaced.isEmpty, "the other edit is kept")
        try await store.performAsync("restore_replaced_change", ["change_id": replaced[0]["change_id"]!])
        try await wait("bringing it back") { try await title(cloud).contains(store.service.title) && sync.pendingCount == 0 }
        print("Paused edits, competing edits and bringing one back.")

        // Another workspace never mixes with this one.
        let before = store.service.title
        let youth = try await store.performAsync("create_workspace", ["name": "Youth", "in_cloud": true])["workspace_id"] as! String
        check(store.service.title == "Youth" && store.service.items.isEmpty && store.changeHistory.isEmpty, "an empty workspace")
        try await wait("Youth syncs") { sync.state == .upToDate && sync.pendingCount == 0 }
        check(try await title(youth) == ["Youth"], "only its own service")
        check(try await title(cloud).contains(before), "the first workspace is as it was")
        await refuses("a name that is taken") { _ = try await workspaces.create(name: "youth", inCloud: true) }
        try store.perform("rename_service", ["title": "Youth night"])
        try await workspaces.open(cloud)
        check(store.service.title == before, "back to the first")
        check(try await title(youth) == ["Youth night"], "the last edit went out before switching")
        for _ in 0..<4 { try await workspaces.open(youth); try await workspaces.open(cloud) }
        try await wait("settling") { sync.state == .upToDate && sync.pendingCount == 0 }
        check(try await title(youth) == ["Youth night"], "switching back and forth leaves Youth alone")
        check(try await title(cloud).contains(before), "and the first workspace")
        print("Workspaces stay apart.")

        // A computer that doesn't have it yet.
        let showing = store.outputs.count
        try await workspaces.removeFromThisMac(cloud, discardingUnsent: false)
        check(!workspaces.isHere(workspaces.find(cloud)!) && workspaces.openID == Workspace.thisMacID && store.service.title == "My own service", "removed from this Mac")
        CloudMediaCache.remove(id: pictureID, mimeType: "image/png")
        try await workspaces.open(cloud)
        check(store.service.title == before && store.outputs.count == showing, "downloaded again")
        try await wait("media arriving") { store.service.media.first { $0.id == pictureID }?.data == picture }
        try await wait("no echo") { sync.state == .upToDate && sync.pendingCount == 0 }
        print("A workspace and its media download to a computer that doesn't have them.")

        // Deleting media everywhere, then Restore on the website.
        try await store.performAsync("delete_media", ["media_id": pictureID])
        check(!store.service.media.contains { $0.id == pictureID }, "gone here")
        try await wait("gone in the cloud") { (try await web("GET", "w/\(cloud)/deleted-media") as! [JSONRecord]).contains { $0["media_id"] as? String == pictureID } }
        try await web("POST", "w/\(cloud)/deleted-media/\(pictureID)/restore", [:])
        try await wait("back from the website") { store.service.media.contains { $0.id == pictureID } }
        try await wait("its picture") { store.service.media.first { $0.id == pictureID }?.isHere == true && media.recentlyDeleted.isEmpty }
        print("Deleted media everywhere and restored it from the website.")

        // Screens stops partway through a switch.
        struct List: Codable { var openID: String; var workspaces: [Workspace]; var openingID: String? }
        let listFile = Workspaces.folder.appendingPathComponent("workspaces.json")
        let whole = try Data(contentsOf: listFile)
        var list = try JSONDecoder().decode(List.self, from: whole)
        try JSONEncoder().encode(store.session.persisted()).write(to: Workspaces.file(cloud, "library"))
        list.openingID = youth
        try JSONEncoder().encode(list).write(to: listFile)
        let again = StudioStore(), relaunched = Workspaces()
        relaunched.start(store: again)
        check(relaunched.openID == youth && again.service.title == "Youth night", "the next launch finishes the switch")
        try JSONEncoder().encode(again.session.persisted()).write(to: Workspaces.file(youth, "library"))
        try FileManager.default.removeItem(at: Workspaces.file(cloud, "library"))
        try whole.write(to: listFile)
        print("An interrupted switch finishes at the next launch.")

        // Deleted by someone else while open here.
        try await workspaces.open(youth)
        try await web("DELETE", "workspaces/\(youth)")
        try await wait("a workspace deleted elsewhere") { !workspaces.open.isCloud }
        check(store.service.title == "Youth night" && account.problem != nil, "this Mac keeps its copy and says so")
        account.dismissProblem()
        try await workspaces.delete(youth)
        check(workspaces.openID == Workspace.thisMacID && workspaces.find(youth) == nil, "and it can be deleted here")
        print("A workspace deleted elsewhere stays here as a copy.")

        // Signed out on the website, then back in.
        try await workspaces.open(cloud)
        try await wait("syncing") { sync.state == .upToDate }
        try await web("DELETE", "computers/\(computer)")
        try await wait("being signed out") { !account.isSignedIn && account.settings.churchID == nil }
        check(workspaces.openID == Workspace.thisMacID && !workspaces.all.contains { $0.id == cloud }, "This Mac opens and the cloud workspaces go out of sight")
        try await signIn()
        check(workspaces.all.contains { $0.id == cloud }, "they come back after signing in again")
        print("Signed out elsewhere means signed out here, with nothing half signed in.")

        // Another church sees none of it.
        let church = Self.church
        try await account.signOut()
        check(!account.isSignedIn && workspaces.openID == Workspace.thisMacID && workspaces.all.count == 1, "signed out: only This Mac")
        check(Keychain.get("cloud.pass.\(URL(string: service)!.host!)") == nil, "the pass is forgotten")
        Self.church = ""
        Self.church = (try await web("POST", "churches", ["name": "Other Church"], as: "eve") as! JSONRecord)["id"] as! String
        await refuses("someone else's church") { try await web("GET", "w/\(cloud)/changes?since=0", as: "eve") }
        Self.church = church
        try await signIn()
        check(workspaces.all.contains { $0.id == cloud } && workspaces.isHere(workspaces.find(cloud)!), "signing in again brings it back")
        try await account.signOut()

        CloudMediaCache.remove(id: pictureID, mimeType: "image/png")
        try FileManager.default.removeItem(at: folder)
        print("Verified the app's side of Screens Cloud.")
        exit(0)
    }
}
