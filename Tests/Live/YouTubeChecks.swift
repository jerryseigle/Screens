import AppKit
@testable import Screens

/// Streaming to YouTube from signing in to ending, against a stand-in for Google that keeps its broadcasts in memory.
/// The picture and sound go to the RTMP address given as the first argument.
final class FakeGoogle: URLProtocol {
    struct Entry { var title: String; var status: String; var stream: String?; var body: [String: Any] }
    nonisolated(unsafe) static var broadcasts: [String: Entry] = [:]
    nonisolated(unsafe) static var streams: Set<String> = []
    nonisolated(unsafe) static var log: [String] = []
    nonisolated(unsafe) static var messages: [String] = []
    nonisolated(unsafe) static var refusal: (path: String, reason: String)?
    nonisolated(unsafe) static var endedSignIn = false
    nonisolated(unsafe) static var tokens = 0
    nonisolated(unsafe) static var server = ""

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeGoogle.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let (code, answer) = Self.respond(request)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        if let answer { client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: answer)) }
        client?.urlProtocolDidFinishLoading(self)
    }

    static func body(_ request: URLRequest) -> Data {
        guard let stream = request.httpBodyStream else { return request.httpBody ?? Data() }
        stream.open()
        defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
        return data
    }

    static func item(_ id: String) -> [String: Any] {
        let entry = broadcasts[id]!
        var details: [String: Any] = [:]
        if let stream = entry.stream { details["boundStreamId"] = stream }
        return ["id": id, "snippet": ["title": entry.title, "scheduledStartTime": "2026-12-20T15:00:00Z", "liveChatId": "chat-" + id],
                "status": ["lifeCycleStatus": entry.status, "privacyStatus": "unlisted", "selfDeclaredMadeForKids": false], "contentDetails": details]
    }

    static func respond(_ request: URLRequest) -> (Int, Any?) {
        let url = request.url!
        let path = url.lastPathComponent == "bind" || url.lastPathComponent == "transition" || url.lastPathComponent == "messages"
            ? url.pathComponents.suffix(2).joined(separator: "/") : url.lastPathComponent
        let query = Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 }
        let method = request.httpMethod ?? "GET"
        let data = body(request)
        log.append(method + " " + path)
        if path == "token" {
            let form = String(decoding: data, as: UTF8.self)
            if endedSignIn { return (400, ["error": "invalid_grant"]) }
            precondition(form.contains("client_id=") && !form.contains("client_secret"), "Only the public client ID is sent.")
            precondition(form.contains("code_verifier=") || form.contains("refresh_token=refresh-1"))
            tokens += 1
            var answer: [String: Any] = ["access_token": "access-\(tokens)", "expires_in": 3600, "scope": YouTubeAccount.scope]
            if form.contains("code=") { answer["refresh_token"] = "refresh-1" }
            return (200, answer)
        }
        if path == "revoke" { return (200, [:] as [String: Any]) }
        guard request.value(forHTTPHeaderField: "Authorization") == "Bearer access-\(tokens)" else { return (401, ["error": ["code": 401, "message": "old", "errors": [["reason": "authError"]]]]) }
        if let refusal, refusal.path == method + " " + path { return (403, ["error": ["code": 403, "message": "<b>no</b>", "errors": [["reason": refusal.reason]]]]) }
        let sent = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        switch method + " " + path {
        case "GET channels": return (200, ["items": [["id": "channel-1", "snippet": ["title": "First Church"]]]])
        case "GET liveStreams": return (200, ["items": streams.contains(query["id"] ?? "") ? [stream(query["id"]!)] : []])
        case "POST liveStreams":
            let id = "stream-\(streams.count + 1)"
            streams.insert(id)
            return (200, stream(id))
        case "GET liveBroadcasts":
            if let id = query["id"] { return (200, ["items": broadcasts[id] == nil ? [] : [item(id)]]) }
            let active = query["broadcastStatus"] == "active"
            return (200, ["items": broadcasts.keys.sorted().filter { active ? broadcasts[$0]!.status == "live" : ["ready", "created"].contains(broadcasts[$0]!.status) }.map(item)])
        case "POST liveBroadcasts":
            let id = "broadcast-\(broadcasts.count + 1)"
            broadcasts[id] = Entry(title: (sent["snippet"] as! [String: Any])["title"] as! String, status: "created", body: sent)
            return (200, item(id))
        case "PUT videos": return (200, [:] as [String: Any])
        case "POST liveBroadcasts/bind":
            broadcasts[query["id"]!]!.stream = query["streamId"]
            broadcasts[query["id"]!]!.status = "ready"
            return (200, item(query["id"]!))
        case "POST liveBroadcasts/transition":
            broadcasts[query["id"]!]!.status = query["broadcastStatus"]!
            return (200, item(query["id"]!))
        case "DELETE liveBroadcasts":
            broadcasts[query["id"]!] = nil
            return (204, nil)
        case "GET videos": return (200, ["items": [["id": query["id"]!, "liveStreamingDetails": ["concurrentViewers": "12"]]]])
        case "GET chat/messages", "GET liveChat/messages":
            return (200, ["items": messages.map { ["snippet": ["displayMessage": $0, "publishedAt": "2026-12-13T15:00:00Z"], "authorDetails": ["displayName": "Ada"]] }])
        case "POST liveChat/messages":
            messages.append(((sent["snippet"] as! [String: Any])["textMessageDetails"] as! [String: Any])["messageText"] as! String)
            return (200, [:] as [String: Any])
        default: return (404, ["error": ["code": 404, "message": "unknown " + path]])
        }
    }

    static func stream(_ id: String) -> [String: Any] {
        ["id": id, "cdn": ["ingestionInfo": ["streamName": "local-check", "ingestionAddress": server, "rtmpsIngestionAddress": server]]]
    }
}

@main
struct YouTubeChecks {
    @MainActor
    static func main() async throws {
        if CommandLine.arguments.contains("--output-guardian") { while true { try await Task.sleep(for: .seconds(60)) } }
        setvbuf(stdout, nil, _IONBF, 0)
        _ = NSApplication.shared
        FakeGoogle.server = CommandLine.arguments[1]
        let store = ScreensSession.store
        let live = YouTubeLive.shared
        let defaults = UserDefaults(suiteName: "screens-youtube-checks")!
        defaults.removePersistentDomain(forName: "screens-youtube-checks")
        let account = YouTubeAccount(clientID: "123-abc.apps.googleusercontent.com", session: FakeGoogle.session, defaults: defaults)
        live.api = YouTubeAPI(account: account, session: FakeGoogle.session)

        func fails(_ words: String, _ name: String, _ args: JSONRecord = [:]) async {
            do { _ = try await store.performAsync(name, args); preconditionFailure("\(name) should fail: \(words)") }
            catch { precondition(error.localizedDescription.contains(words), "\(name): \(error.localizedDescription)") }
        }
        func wait(_ seconds: Double, _ what: String, _ ready: () -> Bool) async throws {
            let end = Date().addingTimeInterval(seconds)
            while !ready() {
                guard Date() < end else { preconditionFailure("Waited for: \(what). \(live.phase) \(BroadcastCoordinator.shared.state) \(live.note)") }
                try await Task.sleep(for: .milliseconds(100))
            }
        }

        // Signing in
        try store.perform("set_broadcast_settings", ["destination": "youtube"])
        await fails("Sign in to YouTube", "start_stream")
        let request = try YouTubeAccount.Request(clientID: account.clientID)
        precondition(request.callback == "com.googleusercontent.apps.123-abc:/oauth2redirect" && !request.url.absoluteString.contains(request.verifier))
        do { try await account.finish(request, answer: URL(string: request.callback + "?code=x&state=wrong")!); preconditionFailure() } catch {}
        precondition(!account.signedIn)
        try await account.finish(request, answer: URL(string: request.callback + "?code=x&state=" + request.state)!)
        precondition(account.signedIn && account.channel?.title == "First Church")
        precondition(YouTubeAccount(clientID: account.clientID, defaults: defaults).signedIn, "The sign-in lasts.")
        print("Verified signing in once, and refusing an answer that isn't for this sign-in.")

        // Details
        await fails("made for kids", "start_stream")
        precondition(!FakeGoogle.log.contains("POST liveBroadcasts"), "Nothing is made until the details are right.")
        try store.perform("set_stream_details", ["title": "Sunday {date}", "privacy": "unlisted", "made_for_kids": false])
        let setup = try store.perform("save_stream_setup", ["name": "Sunday Service", "title": "Setup {date}", "privacy": "unlisted", "made_for_kids": false])["setup_id"] as! String
        try store.perform("set_stream_details", ["setup_id": setup])
        precondition(live.details.title == "Setup {date}" && !live.details.filled().title.contains("{"))
        FakeGoogle.refusal = ("POST liveBroadcasts", "liveStreamingNotEnabled")
        await fails("Live streaming isn't turned on", "start_stream")
        FakeGoogle.refusal = nil
        precondition(live.phase == .idle && !BroadcastCoordinator.shared.streaming)
        FakeGoogle.refusal = ("POST liveBroadcasts/bind", "quotaExceeded")
        await fails("used up", "start_stream")
        FakeGoogle.refusal = nil
        try await wait(5, "the unused broadcast is removed") { FakeGoogle.broadcasts.isEmpty }
        print("Verified the details, saved setups and clean refusals.")

        // A whole stream
        try store.perform("set_broadcast_settings", ["output_id": "main", "destination": "youtube", "resolution": "720p", "reconnect": true])
        FakeGoogle.refusal = ("PUT videos", "invalidCategoryId")
        _ = try await store.performAsync("start_stream")
        FakeGoogle.refusal = nil
        precondition(live.phase == .starting && live.note.contains("category"))
        let id = live.running!.broadcast.id
        let sent = FakeGoogle.broadcasts[id]!.body
        let content = sent["contentDetails"] as! [String: Any]
        precondition(content["enableAutoStart"] as? Bool == true && content["enableAutoStop"] as? Bool == false)
        precondition((sent["status"] as! [String: Any])["selfDeclaredMadeForKids"] as? Bool == false && !FakeGoogle.broadcasts[id]!.title.contains("{date}"))
        try await wait(15, "the picture arrives") { BroadcastCoordinator.shared.state == .onAir }
        FakeGoogle.broadcasts[id]!.status = "live"
        try await wait(15, "YouTube goes live") { live.phase == .live && live.viewers == 12 }
        _ = try await store.performAsync("send_stream_chat_message", ["text": " Welcome! "])
        let chat = try await store.performAsync("get_stream_chat")["messages"] as! [JSONRecord]
        precondition(chat.first?["text"] as? String == "Welcome!")
        await fails("200", "send_stream_chat_message", ["text": String(repeating: "a", count: 201)])
        let status = try store.perform("get_youtube_status")
        let sending = try store.perform("get_broadcast_status")
        precondition(!String(describing: status).contains("local-check") && !String(describing: sending).contains("local-check"), "The key stays private.")
        precondition(BroadcastCoordinator.shared.key.isEmpty, "The YouTube key isn't saved.")
        FakeGoogle.refusal = ("GET liveBroadcasts", "backendError")
        try store.perform("stop_stream")
        try await wait(5, "ending fails") { live.phase == .idle }
        precondition(live.unfinished != nil && live.note.contains("may still show"), "A stream that couldn't be ended is remembered.")
        precondition(YouTubeLive(account: account, defaults: ScreensPreferences.current).unfinished != nil, "And after Screens restarts.")
        FakeGoogle.refusal = nil
        _ = try await store.performAsync("finish_youtube_broadcast")
        precondition(FakeGoogle.broadcasts[id]!.status == "complete" && live.running == nil)
        print("Verified a stream from start to end, its chat, and ending one later when the internet was out.")

        // Scheduled on YouTube, and waiting for someone to press Go live
        FakeGoogle.broadcasts["planned"] = .init(title: "Christmas Eve", status: "ready", stream: nil, body: [:])
        let found = try await store.performAsync("list_youtube_broadcasts")["broadcasts"] as! [JSONRecord]
        precondition(found.map { $0["id"] as? String } == ["planned"])
        try store.perform("set_stream_sheet", ["sheet": "start"])
        try await Task.sleep(for: .milliseconds(300))
        try store.perform("set_stream_sheet", ["broadcast_id": "planned"])
        _ = try await store.performAsync("start_stream")
        precondition(live.running?.broadcast.id == "planned" && live.running?.madeHere == false && live.sheet == .none)
        precondition(FakeGoogle.streams.count == 1, "The same stream key is used every time.")
        try await wait(45, "Screens takes it live") { live.phase == .live }
        try store.perform("stop_stream")
        try await wait(5, "it ends") { live.phase == .idle && live.running == nil }
        precondition(FakeGoogle.broadcasts["planned"]!.status == "complete")
        print("Verified a broadcast scheduled on YouTube.")

        // Google ends the sign-in
        FakeGoogle.tokens += 1
        FakeGoogle.endedSignIn = true
        await fails("sign-in has ended", "list_youtube_broadcasts")
        precondition(!account.signedIn && account.expired)
        FakeGoogle.endedSignIn = false
        _ = try await store.performAsync("sign_out_youtube")
        precondition(account.channel == nil && FakeGoogle.log.last == "POST revoke")
        defaults.removePersistentDomain(forName: "screens-youtube-checks")
        print("Verified an ended sign-in and signing out.")
        exit(0)
    }
}
