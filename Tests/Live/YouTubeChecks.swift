import AppKit
@testable import Screens

/// Streaming to YouTube from signing in to ending, against a stand-in for Google that keeps its broadcasts in memory.
/// The picture goes to the RTMP address given as the first argument, and a second place to the one after it. Nothing here
/// makes a sound.
final class FakeGoogle: URLProtocol {
    struct Entry { var title: String; var status: String; var stream: String?; var body: [String: Any]; var starts = "2099-12-20T15:00:00Z" }
    nonisolated(unsafe) static var broadcasts: [String: Entry] = [:]
    nonisolated(unsafe) static var streams: Set<String> = []
    nonisolated(unsafe) static var log: [String] = []
    nonisolated(unsafe) static var pictures: [String] = []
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
        return ["id": id, "snippet": ["title": entry.title, "description": "About", "scheduledStartTime": entry.starts, "liveChatId": "chat-" + id],
                "status": ["lifeCycleStatus": entry.status, "privacyStatus": "unlisted", "selfDeclaredMadeForKids": false], "contentDetails": details]
    }

    static func respond(_ request: URLRequest) -> (Int, Any?) {
        let url = request.url!
        let path = url.lastPathComponent == "bind" || url.lastPathComponent == "transition" || url.lastPathComponent == "messages" || url.lastPathComponent == "set"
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
            broadcasts[id] = Entry(title: (sent["snippet"] as! [String: Any])["title"] as! String, status: "created", body: sent, starts: (sent["snippet"] as! [String: Any])["scheduledStartTime"] as! String)
            return (200, item(id))
        case "PUT liveBroadcasts":
            let snippet = sent["snippet"] as! [String: Any], id = sent["id"] as! String
            precondition(query["part"] == "snippet,status" && sent["contentDetails"] == nil, "What isn't changed is left alone.")
            broadcasts[id]!.title = snippet["title"] as! String
            broadcasts[id]!.starts = snippet["scheduledStartTime"] as! String
            return (200, item(id))
        case "POST thumbnails/set":
            precondition(url.path == "/upload/youtube/v3/thumbnails/set" && data.prefix(2) == Data([0xFF, 0xD8]), "A JPEG goes to the upload address.")
            pictures.append(query["videoId"]!)
            return (200, ["items": [] as [Any]])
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

/// Twitch's sign-in page and its channel requests.
final class FakeTwitch: URLProtocol {
    nonisolated(unsafe) static var asked = 0
    nonisolated(unsafe) static var refreshes: [String] = []
    nonisolated(unsafe) static var title = ""

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeTwitch.self]
        return URLSession(configuration: configuration)
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let form = String(decoding: FakeGoogle.body(request), as: UTF8.self)
        precondition(!form.contains("client_secret"))
        let (code, answer): (Int, [String: Any])
        switch request.url!.lastPathComponent {
        case "device": (code, answer) = (200, ["device_code": "d", "expires_in": 60, "interval": 1, "user_code": "ABCD", "verification_uri": "https://www.twitch.tv/activate?device-code=ABCD"])
        case "token" where form.contains("refresh_token="):
            Self.refreshes.append(form)
            (code, answer) = (200, ["access_token": "t2", "expires_in": 14000, "refresh_token": "r2"])
        case "token":
            Self.asked += 1
            (code, answer) = Self.asked < 2 ? (400, ["message": "authorization_pending"]) : (200, ["access_token": "t1", "expires_in": 30, "refresh_token": "r1"])
        case "users": (code, answer) = (200, ["data": [["id": "7", "login": "firstchurch", "display_name": "FirstChurch"]]])
        case "key": (code, answer) = (200, ["data": [["stream_key": "twitch-secret"]]])
        case "channels": Self.title = form; (code, answer) = (204, [:])
        default: (code, answer) = (200, [:])
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: answer))
        client?.urlProtocolDidFinishLoading(self)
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

        let destinations = StreamDestinations.shared, coordinator = BroadcastCoordinator.shared
        // Where it goes
        precondition(Set(StreamService.all.map(\.id)).count == StreamService.all.count)
        for service in StreamService.all {
            if !service.server.isEmpty { _ = try StreamDestinations.checked(server: service.server) }
            precondition(service.keyPage.isEmpty || service.keyURL != nil, service.id)
        }
        await fails("Add somewhere", "start_stream")
        await fails("rtmp", "add_stream_destination", ["service": "custom", "server": "https://church.example", "key": "k"])
        await fails("stream key", "add_stream_destination", ["service": "facebook"])
        try store.perform("set_stream_destination_form", ["service": "facebook"])
        precondition(destinations.form?.server.hasPrefix("rtmps://") == true)
        let second = CommandLine.arguments[2]
        try store.perform("add_stream_destination", ["service": "facebook", "name": "Our Facebook", "server": second, "key": " local-check "])
        precondition(destinations.form == nil && destinations.all.count == 1)
        let facebook = destinations.all[0].id
        await fails("new server", "update_stream_destination", ["destination_id": facebook, "server": "rtmps://elsewhere.invalid/live"])
        try store.perform("add_stream_destination", ["service": "instagram"])
        let instagram = destinations.all[1].id
        await fails("for this stream", "start_stream")
        precondition(StreamStart.needsSheet)
        try store.perform("update_stream_destination", ["destination_id": instagram, "enabled": false])
        let listed = String(describing: try store.perform("list_stream_destinations"))
        precondition(!listed.contains("local-check"), "A key is never shown.")
        precondition(!StreamStart.needsSheet, "With only a key, the stream starts in one click.")
        print("Verified the services, adding destinations and their keys.")

        // Signing in
        destinations.addSignedIn(.youTube)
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
        precondition(live.usual.madeForKids == false && live.usual.title != "Sunday {date}", "Only the kids answer is kept for every week.")
        try store.perform("set_usual_stream_details", ["title": "Our Service {date}", "privacy": "unlisted"])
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
        try store.perform("set_broadcast_settings", ["output_id": "main", "audio_source": "none", "resolution": "720p", "reconnect": true])
        FakeGoogle.refusal = ("PUT videos", "invalidCategoryId")
        _ = try await store.performAsync("start_stream")
        FakeGoogle.refusal = nil
        precondition(live.phase == .starting && live.note.contains("category"))
        precondition(live.details.title == "Our Service {date}", "The usual title is back for next time.")
        let id = live.running!.broadcast.id
        let sent = FakeGoogle.broadcasts[id]!.body
        let content = sent["contentDetails"] as! [String: Any]
        precondition(content["enableAutoStart"] as? Bool == true && content["enableAutoStop"] as? Bool == false)
        precondition((sent["status"] as! [String: Any])["selfDeclaredMadeForKids"] as? Bool == false && !FakeGoogle.broadcasts[id]!.title.contains("{date}"))
        try await wait(15, "the picture arrives") { coordinator.state == .onAir && coordinator.connection(facebook)?.isSending == true }
        await fails("End the stream", "update_stream_destination", ["destination_id": destinations.signedIn(.youTube)!.id, "enabled": false])
        try store.perform("update_stream_destination", ["destination_id": facebook, "enabled": false])
        precondition(coordinator.streaming && coordinator.connection(facebook) == nil, "One place leaves and the others go on.")
        FakeGoogle.broadcasts[id]!.status = "live"
        try await wait(15, "YouTube goes live") { live.phase == .live && live.viewers == 12 }
        _ = try await store.performAsync("send_stream_chat_message", ["text": " Welcome! "])
        let chat = try await store.performAsync("get_stream_chat")["messages"] as! [JSONRecord]
        precondition(chat.first?["text"] as? String == "Welcome!")
        await fails("200", "send_stream_chat_message", ["text": String(repeating: "a", count: 201)])
        let status = try store.perform("get_youtube_status")
        let sending = try store.perform("get_broadcast_status")
        precondition(!String(describing: status).contains("local-check") && !String(describing: sending).contains("local-check"), "The key stays private.")
        precondition(!destinations.signedIn(.youTube)!.hasKey, "The YouTube key isn't saved.")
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
        await fails("hasn't passed", "schedule_youtube_broadcast", ["starts": "2020-01-01T10:00:00Z"])
        let picture = FileManager.default.temporaryDirectory.appendingPathComponent("stream-check.png")
        let drawing = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1600, pixelsHigh: 900, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        try drawing.representation(using: .png, properties: [:])!.write(to: picture)
        _ = try await store.performAsync("schedule_youtube_broadcast", ["starts": "2099-12-24T18:00:00Z", "title": "Christmas Eve {date}", "picture_path": picture.path, "go_live_automatically": false])
        precondition(ScreensPreferences.current.stringArray(forKey: "broadcast.youtube.waits_for_someone")?.count == 1)
        let christmas = live.waiting.first { $0.title.hasPrefix("Christmas Eve") }!
        precondition(christmas.title.contains("2099") && christmas.streamID == nil, "The date is the day it happens, and no key is tied to it yet.")
        precondition(FakeGoogle.pictures == [christmas.id] && live.details == live.usual && live.starts == nil)
        _ = try await store.performAsync("update_youtube_broadcast", ["broadcast_id": christmas.id, "title": "Christmas at First Church"])
        precondition(FakeGoogle.broadcasts[christmas.id]!.title == "Christmas at First Church" && FakeGoogle.broadcasts[christmas.id]!.starts.hasPrefix("2099-12-24T18:00"))
        precondition(live.due == nil)
        try store.perform("set_stream_sheet", ["sheet": "delete", "broadcast_id": christmas.id])
        _ = try await store.performAsync("delete_youtube_broadcast", ["broadcast_id": christmas.id])
        precondition(FakeGoogle.broadcasts[christmas.id] == nil && live.sheet == .none)
        try FileManager.default.removeItem(at: picture)
        try? FileManager.default.removeItem(at: StreamPictures.folder)
        print("Verified scheduling, changing and deleting a broadcast, with its picture.")

        FakeGoogle.broadcasts["planned"] = .init(title: "Sunday", status: "ready", stream: nil, body: [:], starts: Date().addingTimeInterval(1200).formatted(.iso8601))
        try store.perform("set_stream_sheet", ["sheet": "start"])
        try await wait(5, "the one for now is picked") { live.chosenBroadcastID == "planned" }
        try store.perform("set_stream_sheet", ["sheet": "none"])
        let found = try await store.performAsync("list_youtube_broadcasts")["broadcasts"] as! [JSONRecord]
        precondition(found.map { $0["id"] as? String } == ["planned"])
        try store.perform("set_stream_details", ["go_live_automatically": false])
        _ = try await store.performAsync("start_stream")
        precondition(live.running?.broadcast.id == "planned" && live.running?.madeHere == false && live.sheet == .none)
        precondition(FakeGoogle.streams.count == 1, "The same stream key is used every time.")
        try await wait(45, "it waits for someone") { live.phase == .ready }
        precondition(FakeGoogle.broadcasts["planned"]!.status == "ready")
        _ = try await store.performAsync("go_live_on_youtube")
        precondition(live.phase == .live && FakeGoogle.broadcasts["planned"]!.status == "live")
        try store.perform("stop_stream")
        try await wait(5, "it ends") { live.phase == .idle && live.running == nil }
        precondition(FakeGoogle.broadcasts["planned"]!.status == "complete")
        print("Verified a broadcast scheduled on YouTube, picked by itself and taken live by hand.")

        // Twitch
        let twitch = TwitchAccount(clientID: "abc", session: FakeTwitch.session, defaults: defaults)
        var page: URL?
        twitch.open = { page = $0 }
        let approved = try await twitch.signIn()
        precondition(approved && page?.host == "www.twitch.tv" && twitch.channel?.name == "FirstChurch")
        var stop = StreamDestinations.Destination(serviceID: "twitch", name: "Twitch")
        stop.signedIn = true
        let target = try await twitch.target(for: stop)
        precondition(target.key == "twitch-secret" && target.server.hasPrefix("rtmps://") && target.maxKbps == 6000)
        precondition(FakeTwitch.refreshes.count == 1 && FakeTwitch.refreshes[0].contains("r1") && Keychain.get("twitch-refresh-token") == "r2", "Each sign-in token works once, so the new one is kept.")
        try await twitch.setTitle("Sunday")
        precondition(FakeTwitch.title.contains("Sunday"))
        await twitch.signOut()
        precondition(!twitch.signedIn && !Keychain.has("twitch-refresh-token"))
        print("Verified signing in to Twitch, its key and its title.")

        // Google ends the sign-in
        FakeGoogle.tokens += 1
        FakeGoogle.endedSignIn = true
        await fails("sign-in has ended", "list_youtube_broadcasts")
        precondition(!account.signedIn && account.expired)
        FakeGoogle.endedSignIn = false
        _ = try await store.performAsync("sign_out_youtube")
        precondition(account.channel == nil && FakeGoogle.log.last == "POST revoke" && destinations.signedIn(.youTube) == nil)
        defaults.removePersistentDomain(forName: "screens-youtube-checks")
        print("Verified an ended sign-in and signing out.")
        exit(0)
    }
}
