import AppKit
import CryptoKit
import Foundation
@testable import Screens

/// Checks that a chatbot in the cloud and one on this Mac are the same: every command is offered to both, and both get
/// the same answers. It signs a chatbot in as Claude or ChatGPT would, against a copy of Screens Cloud running on this
/// computer, and keeps its own library and preferences, so nothing of the Screens on this Mac is read or changed.
/// Run with Scripts/check-cloud-assistants.sh after building the Mac app.
@main
@MainActor
struct CloudAssistantChecks {
    static let account = CloudAccount.shared, cloud = CloudAssistants.shared
    static let service = CommandLine.arguments[1]
    static let run = UUID().uuidString.prefix(8).lowercased()
    static var church = "", token = ""
    static var store: StudioStore!

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("Failed: \(what). Line \(cloud.line), problem \(account.problem?.message ?? "none")") }
    }

    static func wait(_ what: String, until done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(15)
        while !done() {
            guard Date() < end else { fatalError("Timed out waiting: \(what). Line \(cloud.line)") }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
    }

    static func send(_ method: String, _ address: String, _ body: Data? = nil, type: String = "application/json", bearer: String? = nil) async throws -> (Int, Any) {
        var request = URLRequest(url: URL(string: address)!)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(type, forHTTPHeaderField: "content-type")
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "authorization") }
        if !church.isEmpty { request.setValue(church, forHTTPHeaderField: "x-church") }
        let (data, response) = try await URLSession.shared.data(for: request)
        return ((response as! HTTPURLResponse).statusCode, (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) ?? [:])
    }

    /// The website, signed in as a person.
    static func web(_ method: String, _ path: String, _ body: JSONRecord? = nil) async throws -> Any {
        let (status, answer) = try await send(method, "\(service)/api/v1/\(path)", body.map { try! JSONSerialization.data(withJSONObject: $0) }, bearer: "local:maya-\(run)@check.test")
        check(status < 300, "\(method) \(path): \(status) \(answer)")
        return answer
    }

    static func signIn() async throws {
        var opened: URL?
        CloudAccount.open = { opened = $0 }
        try account.signIn(creatingAccount: false)
        let query = URLComponents(url: opened!, resolvingAgainstBaseURL: false)!.queryItems!
        func value(_ name: String) -> String { query.first { $0.name == name }!.value! }
        let code = (try await web("POST", "app", ["challenge": value("challenge")]) as! JSONRecord)["code"] as! String
        check(account.finishSignIn(URL(string: "com.churchpolished.screens://signed-in?code=\(code)&state=\(value("state"))")!), "signing in")
        try await wait("signing in") { !account.signingIn && account.isSignedIn }
    }

    /// Signs a chatbot in: it introduces itself, the person allows it, and it trades the code for a token.
    static func connectChatbot() async throws {
        let back = "https://chat.example/back", secret = UUID().uuidString + UUID().uuidString
        let challenge = Data(SHA256.hash(data: Data(secret.utf8))).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let (_, client) = try await send("POST", service + "/oauth/register", try JSONSerialization.data(withJSONObject: ["client_name": "Check Chat", "redirect_uris": [back]]))
        let id = (client as! JSONRecord)["client_id"] as! String
        let allowed = try await web("POST", "assistants/allow", ["client_id": id, "redirect_uri": back, "code_challenge": challenge, "code_challenge_method": "S256"]) as! JSONRecord
        var form = URLComponents()
        form.queryItems = [.init(name: "grant_type", value: "authorization_code"), .init(name: "client_id", value: id), .init(name: "redirect_uri", value: back), .init(name: "code_verifier", value: secret),
                           .init(name: "code", value: URLComponents(string: allowed["url"] as! String)!.queryItems!.first { $0.name == "code" }!.value!)]
        let (status, answer) = try await send("POST", service + "/oauth/token", Data(form.percentEncodedQuery!.utf8), type: "application/x-www-form-urlencoded")
        check(status == 200, "the chatbot signs in: \(answer)")
        token = (answer as! JSONRecord)["access_token"] as! String
    }

    static func request(_ method: String, _ params: JSONRecord) -> Data {
        try! JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": method, "params": params] as JSONRecord)
    }
    /// The same request to the chatbot address in the cloud, and to what answers a chatbot on this Mac.
    static func far(_ method: String, _ params: JSONRecord = [:]) async throws -> JSONRecord {
        let (status, answer) = try await send("POST", service + "/mcp", request(method, params), bearer: token)
        check(status == 200, "\(method) \(params["name"] ?? ""): \(status) \(answer)")
        return answer as! JSONRecord
    }
    static func near(_ method: String, _ params: JSONRecord = [:]) async throws -> JSONRecord {
        try JSONSerialization.jsonObject(with: await AssistantSession(store: store, greeted: true).response(to: request(method, params))!) as! JSONRecord
    }
    static func content(_ answer: JSONRecord) -> JSONRecord { (answer["result"] as? JSONRecord)?["structuredContent"] as? JSONRecord ?? [:] }
    static func same(_ a: Any, _ b: Any) -> Bool { (a as! NSObject).isEqual(b) }
    /// The answer without its text copy, whose words come in any order.
    static func plain(_ answer: JSONRecord) -> JSONRecord {
        guard var result = answer["result"] as? JSONRecord, result["structuredContent"] != nil else { return answer }
        result["content"] = nil
        return ["result": result]
    }

    static func main() async throws {
        setvbuf(stdout, nil, _IONBF, 0)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let defaults = UserDefaults.standard
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("screens-cloud-assistants-\(run)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = folder.appendingPathComponent("session-v1.json")
        defaults.set(library.path, forKey: StudioStore.sessionPathKey)
        defaults.set(service, forKey: "screens.cloud.test_address")
        try JSONEncoder().encode(StudioSession.sample.persisted()).write(to: library)

        store = ScreensSession.configured(StudioStore())
        account.start(store: store)
        cloud.start(store: store)
        do { try store.perform("set_cloud_assistant_control", ["enabled": true]); check(false, "turning it on signed out is refused") } catch {}
        church = (try await web("POST", "churches", ["name": "Check \(run)"]) as! JSONRecord)["id"] as! String
        try await signIn()
        try await connectChatbot()
        var answer = try await far("tools/call", ["name": "get_service", "arguments": JSONRecord()])
        check((answer["result"] as? JSONRecord)?["isError"] as? Bool == true, "nothing runs here until the switch is on")
        try store.perform("set_cloud_assistant_control", ["enabled": true])
        try await wait("the line") { cloud.line == .ready }
        // Until now it was setting up in the cloud. It never moves to a computer by itself.
        answer = try await far("tools/call", ["name": "get_service", "arguments": JSONRecord()])
        check((answer["result"] as? JSONRecord)?["isError"] as? Bool == true, "it asks before moving to this Mac")
        let computers = content(try await far("tools/call", ["name": "list_screens_computers", "arguments": JSONRecord()]))["computers"] as! [JSONRecord]
        let thisMac = computers.first { $0["id"] as? String != "cloud" }!["id"]!
        _ = try await far("tools/call", ["name": "choose_screens_computer", "arguments": ["computer_id": thisMac]])

        // This Mac's own library is open, which never goes to the cloud. It works all the same.
        check(Workspaces.shared.openID == Workspace.thisMacID, "This Mac is open")
        let here = content(["result": ["structuredContent": (try await near("tools/list"))["result"]!]])["tools"] as! [JSONRecord]
        let there = ((try await far("tools/list"))["result"] as! JSONRecord)["tools"] as! [JSONRecord]
        check(same(Array(there.dropFirst(2)), here), "every command is offered with the same description, inputs and results")

        // Every command that only reads and needs nothing chosen, asked both ways.
        var compared = 0, moving: [String] = []
        for tool in here where (tool["annotations"] as? JSONRecord)?["readOnlyHint"] as? Bool == true && ((tool["inputSchema"] as? JSONRecord)?["required"] as? [String] ?? []).isEmpty {
            let call: JSONRecord = ["name": tool["name"]!, "arguments": JSONRecord()]
            var matched = false
            for _ in 0..<3 where !matched {
                let before = try await near("tools/call", call), across = try await far("tools/call", call), after = try await near("tools/call", call)
                matched = same(plain(across), plain(before)) || same(plain(across), plain(after))
                if !matched, !same(plain(before), plain(after)) { moving.append(tool["name"] as! String); matched = Set(content(across).keys) == Set(content(before).keys) }
            }
            check(matched, "\(tool["name"]!) answers the same")
            compared += 1
        }

        // Changes: an edit, a mistake, a big one, undo, and a slide on the audience's screen.
        try store.perform("rename_service", ["title": "Before"])
        _ = try await far("tools/call", ["name": "rename_service", "arguments": ["title": "Ünïcode 🎉"]])
        check(store.service.title == "Ünïcode 🎉", "an edit lands here")
        _ = try await far("tools/call", ["name": "undo", "arguments": JSONRecord()])
        check(store.service.title == "Before", "and is one step to undo")
        for wrong in [["name": "rename_service", "arguments": ["title": 5]], ["name": "no_such_command"], ["name": "rename_service", "arguments": ["title": "x", "extra": true] as JSONRecord]] as [JSONRecord] {
            check(same(try await far("tools/call", wrong), try await near("tools/call", wrong)), "a mistake is explained the same: \(wrong)")
        }
        let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 900, pixelsHigh: 900, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        for index in 0..<900 * 900 * 4 { picture.bitmapData![index] = .random(in: 0...255) }
        let png = picture.representation(using: .png, properties: [:])!
        _ = try await far("tools/call", ["name": "import_media", "arguments": ["name": "Large picture", "mime_type": "image/png", "data": png.base64EncodedString()]])
        check(store.service.media.contains { $0.id == MediaAsset.identifier(for: png) }, "a \(png.count / 1_000_000) MB picture arrives whole")
        let slide = store.service.items.flatMap(\.slides).first!, output = store.outputs[0].id
        let started = Date()
        answer = try await far("tools/call", ["name": "show_slide", "arguments": ["slide_id": slide.id, "output_id": output]])
        check(store.outputs[0].live?.slide.id == slide.id, "a slide goes live")
        print(String(format: "A slide went live through the cloud in %.0f ms on this computer.", Date().timeIntervalSince(started) * 1000))

        // Who is running it shows here, and turning it off answers first and then ends it.
        check(cloud.assistants.map(\.name) == ["Check Chat"] && cloud.assistants[0].person.hasPrefix("maya"), "it says who is running it")
        answer = try await far("tools/call", ["name": "set_cloud_assistant_control", "arguments": ["enabled": false]])
        check(content(answer)["enabled"] as? Bool == false, "the chatbot that turned it off hears so")
        try await wait("the line ending") { cloud.line == .off && cloud.assistants.isEmpty }
        try await Task.sleep(nanoseconds: 600_000_000)
        answer = try await far("tools/call", ["name": "rename_service", "arguments": ["title": "Too late"]])
        check((answer["result"] as? JSONRecord)?["isError"] as? Bool == true && store.service.title == "Before", "nothing runs after that")
        check(store.outputs[0].live?.slide.id == slide.id, "what is live stays up")

        // Signing out ends it, and signing in again brings it back.
        try store.perform("set_cloud_assistant_control", ["enabled": true])
        try await wait("the line again") { cloud.line == .ready }
        try await account.signOut()
        try await wait("signing out") { cloud.line == .signedOut }
        try await signIn()
        try await wait("signing in again") { cloud.line == .ready }
        try await account.signOut()
        print("Verified a chatbot in the cloud against one on this Mac: all \(here.count) commands offered alike, \(compared) answers compared, and edits, media, mistakes, undo and live slides the same.\(moving.isEmpty ? "" : " Changing by themselves: \(Set(moving).sorted().joined(separator: ", ")).")")
        exit(0)
    }
}
