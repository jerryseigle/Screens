import Foundation

/// The requests Screens makes to YouTube. Google counts each one against a daily allowance shared by everyone using
/// Screens, so nothing here runs more often than a person needs it to.
@MainActor
struct YouTubeAPI {
    let account: YouTubeAccount
    var address = URL(string: "https://www.googleapis.com/youtube/v3")!
    var session = URLSession(configuration: .ephemeral)

    /// One live stream on YouTube, made by Screens or on YouTube itself.
    struct Broadcast: Identifiable, Codable, Equatable {
        var id: String
        var title: String
        var starts: Date?
        /// Where it is in its life: created, ready, testing, live, complete.
        var status: String
        var privacy: String
        var madeForKids: Bool
        var chatID: String?
        /// The stream key it listens to.
        var streamID: String?
        var description: String?

        var isLive: Bool { ["live", "liveStarting"].contains(status) }
        var watch: URL { URL(string: "https://www.youtube.com/watch?v=\(id)")! }
        var manage: URL { URL(string: "https://studio.youtube.com/video/\(id)/livestreaming")! }

        var record: JSONRecord {
            var record: JSONRecord = ["id": id, "title": title, "status": status, "privacy": privacy, "made_for_kids": madeForKids, "watch_url": watch.absoluteString, "description": description ?? ""]
            record["starts"] = starts.map { ISO8601DateFormatter().string(from: $0) }
            return record
        }
    }

    /// Where the picture and sound are sent. The key is a secret and stays in memory.
    struct Ingest: Equatable {
        var id: String
        var server: String
        var key: String
    }

    struct Message: Equatable {
        var author: String
        var text: String
        var sent: String
        var record: JSONRecord { ["author": author, "text": text, "sent": sent] }
    }

    // MARK: What YouTube sends back

    private struct List<Item: Decodable>: Decodable { var items: [Item]? }
    private struct ChannelItem: Decodable {
        struct Snippet: Decodable { var title: String }
        var id: String
        var snippet: Snippet
    }
    private struct BroadcastItem: Decodable {
        struct Snippet: Decodable { var title: String; var description: String?; var scheduledStartTime: String?; var liveChatId: String? }
        struct Status: Decodable { var lifeCycleStatus: String; var privacyStatus: String?; var madeForKids: Bool?; var selfDeclaredMadeForKids: Bool? }
        struct Details: Decodable { var boundStreamId: String? }
        var id: String
        var snippet: Snippet
        var status: Status
        var contentDetails: Details?

        var broadcast: Broadcast {
            Broadcast(id: id, title: snippet.title, starts: snippet.scheduledStartTime.flatMap { try? Date($0, strategy: .iso8601) },
                      status: status.lifeCycleStatus, privacy: status.privacyStatus ?? "public",
                      madeForKids: status.madeForKids ?? status.selfDeclaredMadeForKids ?? false, chatID: snippet.liveChatId, streamID: contentDetails?.boundStreamId, description: snippet.description)
        }
    }
    private struct StreamItem: Decodable {
        struct CDN: Decodable { struct Ingestion: Decodable { var streamName: String; var ingestionAddress: String?; var rtmpsIngestionAddress: String? }; var ingestionInfo: Ingestion? }
        var id: String
        var cdn: CDN?

        var ingest: Ingest? {
            guard let info = cdn?.ingestionInfo, let server = info.rtmpsIngestionAddress ?? info.ingestionAddress else { return nil }
            return Ingest(id: id, server: server, key: info.streamName)
        }
    }
    private struct VideoItem: Decodable {
        struct Live: Decodable { var concurrentViewers: String?; var actualEndTime: String? }
        var liveStreamingDetails: Live?
    }
    private struct MessageItem: Decodable {
        struct Snippet: Decodable { var displayMessage: String?; var publishedAt: String? }
        struct Author: Decodable { var displayName: String }
        var snippet: Snippet
        var authorDetails: Author?
    }
    private struct Empty: Decodable {}
    private struct Failure: Decodable {
        struct Reason: Decodable { var reason: String? }
        struct Body: Decodable { var code: Int; var message: String?; var errors: [Reason]? }
        var error: Body
    }

    /// A request YouTube refused, with its own word for why.
    struct Refused: LocalizedError {
        var reason: String
        var code: Int
        var detail: String

        var errorDescription: String? {
            switch reason {
            case "liveStreamingNotEnabled":
                "Live streaming isn't turned on for this channel. Turn it on at youtube.com/features. YouTube can take up to 24 hours the first time."
            case "insufficientLivePermissions", "livePermissionBlocked":
                "YouTube isn't letting this channel stream right now. Open YouTube Studio to see why."
            case "quotaExceeded", "dailyLimitExceeded":
                "Screens has used up what YouTube allows in a day. To stream now, add YouTube with its stream key in Settings › Streaming. The key is in YouTube Studio."
            case "userRequestsExceedRateLimit", "rateLimitExceeded", "userBroadcastsExceedLimit", "concurrentBroadcastsExceedLimit":
                "YouTube asked Screens to slow down. Wait a minute and try again."
            case "invalidTitle", "titleRequired": "YouTube didn't accept the title. Change it and try again."
            case "invalidDescription": "YouTube didn't accept the description. Change it and try again."
            case "madeForKidsModificationNotAllowed": "YouTube didn't accept the made for kids answer."
            case "liveChatDisabled", "liveChatEnded", "liveChatNotFound": "Chat is off for this stream."
            case "liveBroadcastNotFound": "That broadcast is no longer on YouTube."
            case "authError", "forbidden": "YouTube didn't accept the sign-in. Sign in again in Settings › Streaming."
            default: detail.isEmpty ? "YouTube couldn't do that. Try again." : "YouTube said: \(detail)"
            }
        }
    }

    // MARK: Requests

    private func send<T: Decodable>(_ method: String, _ path: String, _ query: [String: String], body: JSONRecord? = nil, upload: Data? = nil, at base: URL? = nil, as type: T.Type) async throws -> T {
        var parts = URLComponents(url: (base ?? address).appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: parts.url!)
        request.httpMethod = method
        request.timeoutInterval = 20
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        if let upload {
            request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
            request.httpBody = upload
            request.timeoutInterval = 40
        }
        for attempt in 0...1 {
            request.setValue("Bearer " + (try await account.accessToken(fresh: attempt > 0)), forHTTPHeaderField: "Authorization")
            let (data, response): (Data, URLResponse)
            do { (data, response) = try await session.data(for: request) }
            catch is CancellationError { throw CancellationError() }
            catch { throw StudioError("Screens couldn't reach YouTube. Check the internet connection and try again.") }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401, attempt == 0 { continue }
            guard (200..<300).contains(code) else {
                let failure = (try? JSONDecoder().decode(Failure.self, from: data))?.error
                throw Refused(reason: failure?.errors?.first?.reason ?? "", code: code, detail: Self.plain(failure?.message ?? ""))
            }
            if data.isEmpty, let empty = Empty() as? T { return empty }
            do { return try JSONDecoder().decode(T.self, from: data) }
            catch { throw StudioError("YouTube sent an answer Screens doesn't understand. Update Screens, or use a server and stream key.") }
        }
        throw StudioError("YouTube didn't accept the sign-in. Sign in again in Settings › Streaming.")
    }

    /// YouTube's explanations can carry HTML.
    private static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression).replacingOccurrences(of: "&#39;", with: "'")
    }

    func channel() async throws -> YouTubeAccount.Channel? {
        let item = try await send("GET", "channels", ["part": "snippet", "mine": "true"], as: List<ChannelItem>.self).items?.first
        return item.map { YouTubeAccount.Channel(id: $0.id, title: $0.snippet.title) }
    }

    func broadcast(_ id: String) async throws -> Broadcast? {
        try await send("GET", "liveBroadcasts", ["part": "snippet,status,contentDetails", "id": id], as: List<BroadcastItem>.self).items?.first?.broadcast
    }

    /// Broadcasts already on YouTube: live ones first, then the ones scheduled, soonest first.
    func waiting() async throws -> [Broadcast] {
        var found: [Broadcast] = []
        for status in ["active", "upcoming"] {
            let items = try await send("GET", "liveBroadcasts", ["part": "snippet,status,contentDetails", "broadcastStatus": status, "broadcastType": "all", "maxResults": "25"],
                                       as: List<BroadcastItem>.self).items ?? []
            found += items.map(\.broadcast).sorted { ($0.starts ?? .distantFuture) < ($1.starts ?? .distantFuture) }
        }
        return found.filter { !["complete", "revoked"].contains($0.status) }
    }

    /// Makes the broadcast, for now or for a day to come. Usually YouTube goes live by itself when the picture arrives and
    /// doesn't stop by itself, so an internet connection that drops for a few minutes never ends a service early.
    func makeBroadcast(_ details: StreamDetails, starts: Date? = nil) async throws -> Broadcast {
        let body: JSONRecord = [
            "snippet": ["title": details.title, "description": details.description, "scheduledStartTime": (starts ?? Date().addingTimeInterval(30)).formatted(.iso8601)],
            "status": ["privacyStatus": details.privacy.rawValue, "selfDeclaredMadeForKids": details.madeForKids ?? false],
            "contentDetails": ["enableAutoStart": details.goLiveAutomatically, "enableAutoStop": details.endAutomatically, "enableDvr": details.dvr, "latencyPreference": details.latency.rawValue,
                               "recordFromStart": true, "enableEmbed": true, "monitorStream": ["enableMonitorStream": false]]
        ]
        return try await send("POST", "liveBroadcasts", ["part": "snippet,status,contentDetails"], body: body, as: BroadcastItem.self).broadcast
    }

    /// Changes a broadcast that hasn't started. What isn't given here, such as its delay, stays as it is.
    func change(_ id: String, _ details: StreamDetails, starts: Date) async throws -> Broadcast {
        let body: JSONRecord = [
            "id": id, "snippet": ["title": details.title, "description": details.description, "scheduledStartTime": starts.formatted(.iso8601)],
            "status": ["privacyStatus": details.privacy.rawValue, "selfDeclaredMadeForKids": details.madeForKids ?? false]
        ]
        return try await send("PUT", "liveBroadcasts", ["part": "snippet,status"], body: body, as: BroadcastItem.self).broadcast
    }

    /// The picture viewers see before they press play. YouTube takes one only from a channel with a verified phone number.
    func setPicture(_ file: URL, of id: String) async throws {
        let data = try Data(contentsOf: file)
        let path = address.path.hasPrefix("/youtube/") ? address.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("upload/youtube/v3") : address
        _ = try await send("POST", "thumbnails/set", ["videoId": id, "uploadType": "media"], upload: data, at: path, as: Empty.self)
    }

    func setCategory(_ details: StreamDetails, of id: String) async throws {
        let body: JSONRecord = ["id": id, "snippet": ["title": details.title, "description": details.description, "categoryId": details.categoryID]]
        _ = try await send("PUT", "videos", ["part": "snippet"], body: body, as: Empty.self)
    }

    /// The stream key Screens made for itself on this channel, if it is still there.
    func ingest(_ id: String) async throws -> Ingest? {
        try await send("GET", "liveStreams", ["part": "cdn", "id": id], as: List<StreamItem>.self).items?.first?.ingest
    }

    func makeIngest() async throws -> Ingest {
        let body: JSONRecord = ["snippet": ["title": "Screens"], "cdn": ["ingestionType": "rtmp", "resolution": "variable", "frameRate": "variable"],
                                "contentDetails": ["isReusable": true]]
        guard let made = try await send("POST", "liveStreams", ["part": "snippet,cdn,contentDetails"], body: body, as: StreamItem.self).ingest else {
            throw StudioError("YouTube didn't say where to send the stream. Try again.")
        }
        return made
    }

    func bind(_ broadcast: String, to stream: String) async throws {
        _ = try await send("POST", "liveBroadcasts/bind", ["part": "id", "id": broadcast, "streamId": stream], as: Empty.self)
    }

    func move(_ id: String, to status: String) async throws {
        do { _ = try await send("POST", "liveBroadcasts/transition", ["part": "id", "id": id, "broadcastStatus": status], as: Empty.self) }
        catch let refused as Refused where refused.reason == "redundantTransition" {}
    }

    func delete(_ id: String) async throws {
        _ = try await send("DELETE", "liveBroadcasts", ["id": id], as: Empty.self)
    }

    /// How many are watching, or nil while YouTube hides it.
    func viewers(_ id: String) async throws -> (count: Int?, ended: Bool) {
        let live = try await send("GET", "videos", ["part": "liveStreamingDetails", "id": id], as: List<VideoItem>.self).items?.first?.liveStreamingDetails
        return (live?.concurrentViewers.flatMap(Int.init), live?.actualEndTime != nil)
    }

    func messages(_ chatID: String) async throws -> [Message] {
        try await send("GET", "liveChat/messages", ["part": "snippet,authorDetails", "liveChatId": chatID, "maxResults": "200"], as: List<MessageItem>.self).items?
            .compactMap { item in item.snippet.displayMessage.map { Message(author: item.authorDetails?.displayName ?? "", text: $0, sent: item.snippet.publishedAt ?? "") } } ?? []
    }

    func say(_ text: String, in chatID: String) async throws {
        let body: JSONRecord = ["snippet": ["liveChatId": chatID, "type": "textMessageEvent", "textMessageDetails": ["messageText": text]]]
        _ = try await send("POST", "liveChat/messages", ["part": "snippet"], body: body, as: Empty.self)
    }
}
