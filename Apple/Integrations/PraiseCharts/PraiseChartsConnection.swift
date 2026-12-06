import CryptoKit
import Foundation
import Network
import Security
#if os(macOS)
import AppKit
#endif

/// Secrets in the login keychain, never in the saved library: API keys and sign-in tokens.
enum Keychain {
    private static let service = "com.churchsimply.screens"

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
            // A secret saved before the app was renamed moves across the first time it is read.
            guard let previous = BundleMigration.previousSecret(account) else { return nil }
            set(account, previous)
            return previous
        }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ account: String, _ value: String?) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }

    static func has(_ account: String) -> Bool { !(get(account) ?? "").isEmpty }
}

/// PraiseCharts: search the church's PraiseCharts library and catalog, make slides from a song's lyrics, and add
/// the chords from a Chords & Lyrics chart the church owns. Signs in with OAuth 1.0a: the app's PraiseCharts
/// developer key and secret, then the church approves Screens once in the browser.
@MainActor
final class PraiseChartsConnection: ObservableObject {
    static let shared = PraiseChartsConnection()
    static let api = "https://www.praisecharts.com/api"
    static let downloads = "https://api.praisecharts.com/v1.0"

    @Published private(set) var account: String?
    @Published private(set) var issue: String?

    struct Song {
        let id: Int
        let title: String
        let artists: String
        let key: String?
        let keys: [String]
        let ccli: String?
        let copyright: String?
        let lyrics: String
        let chartSKU: String?
        let owned: Bool
        var record: JSONRecord {
            var result: JSONRecord = ["song_id": id, "title": title, "artists": artists, "keys": keys, "has_lyrics": !lyrics.isEmpty,
                                      "has_chords": chartSKU != nil, "owned": owned]
            result["key"] = key; result["ccli"] = ccli; result["copyright"] = copyright
            return result
        }
    }

    var signedIn: Bool { Keychain.has("praisecharts-key") && Keychain.has("praisecharts-token") }

    func register(in store: StudioStore) {
        store.registerNativeTool(name: "get_praisecharts_status", description: "Read whether PraiseCharts is set up and signed in, and the account it is signed in as.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                                    CommandField("has_developer_key", "boolean", "Screens' PraiseCharts developer key and secret are saved on this Mac."),
                                    CommandField("signed_in", "boolean", "The church has approved Screens on praisecharts.com."),
                                    CommandField("account", "string", "The PraiseCharts account.", required: false),
                                    CommandField("issue", "string", "Why PraiseCharts is not working.", required: false)
                                 ]), readOnly: true) { [self] _ in
            var result: JSONRecord = ["has_developer_key": Keychain.has("praisecharts-key"), "signed_in": signedIn]
            result["account"] = account
            result["issue"] = issue
            return result
        }
        store.registerNativeTool(name: "set_praisecharts_developer_key", description: "Save the PraiseCharts developer (consumer) key and secret in the keychain. PraiseCharts issues these to developers; the church never needs them.",
                                 inputs: CommandField.structure([CommandField("key", "string", "Consumer key, or empty to remove."), CommandField("secret", "string", "Consumer secret.")]),
                                 outputSchema: PresentationCommands.ack) { args in
            Keychain.set("praisecharts-key", args["key"] as? String)
            Keychain.set("praisecharts-secret", args["secret"] as? String)
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "sign_in_to_praisecharts", description: "Open praisecharts.com in the browser so the church approves Screens. Screens waits for the approval and keeps the sign-in in the keychain.",
                                      inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("account", "string", "Signed-in account.")])) { [self] _ in
            ["account": try await signIn()]
        }
        store.registerNativeTool(name: "sign_out_of_praisecharts", description: "Forget the PraiseCharts sign-in on this Mac.", inputs: CommandField.structure([]), outputSchema: PresentationCommands.ack) { [self] _ in
            Keychain.set("praisecharts-token", nil)
            Keychain.set("praisecharts-token-secret", nil)
            account = nil
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "search_praisecharts", description: "Search PraiseCharts for songs by title or words. Songs in the church's PraiseCharts library come first and can bring their chord charts.",
                                      inputs: CommandField.structure([CommandField("query", "string", "Title, artist or words."),
                                                                      CommandField("limit", "integer", "How many. Defaults to 20.", required: false, min: 1, max: 50)]),
                                      outputSchema: CommandField.structure([CommandField("songs", "array", "Songs.", items: ["type": "object"])]), readOnly: true) { [self] args in
            ["songs": try await search(args["query"] as? String ?? "", limit: (args["limit"] as? NSNumber)?.intValue ?? 20).map(\.record)]
        }
        store.registerNativeAsyncTool(name: "import_praisecharts_song", description: "Make a song's slides from its PraiseCharts lyrics, with its credits. When the church owns the Chords & Lyrics chart, each slide gets its chords in the chosen key.",
                                      inputs: CommandField.structure([CommandField("song_id", "integer", "Song from search_praisecharts."),
                                                                      CommandField("key", "string", "Key for the chords. Defaults to the original key.", required: false),
                                                                      CommandField("destination", "string", "service or library. Defaults to service.", required: false, choices: ["service", "library"])]),
                                      outputSchema: CommandField.structure([CommandField("title", "string", "Song."), CommandField("with_chords", "boolean", "Chords were added."),
                                                                            CommandField("item_id", "string", "Presentation in the service.", required: false)])) { [self, weak store] args in
            guard let store else { throw StudioError("Open Screens first.") }
            let id = (args["song_id"] as? NSNumber)?.intValue ?? 0
            guard let song = try await search(String(id), limit: 5, product: true).first(where: { $0.id == id }) else { throw StudioError("PraiseCharts has no song \(id).") }
            var chords = false
            var imported: ImportedPresentation
            if song.owned, song.chartSKU != nil, let chart = try? await chordPro(song, key: args["key"] as? String) {
                imported = SongFormats.chordPro(chart, title: song.title)
                imported.key = (args["key"] as? String) ?? song.key
                chords = true
            } else {
                guard !song.lyrics.isEmpty else { throw StudioError("PraiseCharts has no lyrics for \(song.title).") }
                imported = SongFormats.chordPro(song.lyrics, title: song.title)
            }
            imported.title = song.title
            imported.authors = song.artists.isEmpty ? [] : [song.artists]
            imported.copyright = song.copyright
            imported.ccli = song.ccli
            imported.source = "PraiseCharts"
            let result = try ImportCommands.add(imported, to: args["destination"] as? String ?? "service", section: nil, store: store)
            var record: JSONRecord = ["title": song.title, "with_chords": chords]
            record["item_id"] = result["item_id"]
            return record
        }
    }

    // MARK: Requests

    private static func encode(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    /// The OAuth 1.0a Authorization header, signed with HMAC-SHA1 over the method, address and every parameter.
    private func authorization(_ method: String, _ url: String, query: [(String, String)], extra: [String: String] = [:], secret: String? = nil) throws -> String {
        guard let key = Keychain.get("praisecharts-key"), let consumerSecret = Keychain.get("praisecharts-secret"), !key.isEmpty else {
            throw StudioError("PraiseCharts is not set up: save Screens' PraiseCharts developer key and secret with set_praisecharts_developer_key.")
        }
        var oauth: [String: String] = ["oauth_consumer_key": key, "oauth_nonce": UUID().uuidString.replacingOccurrences(of: "-", with: ""),
                                       "oauth_signature_method": "HMAC-SHA1", "oauth_timestamp": String(Int(Date().timeIntervalSince1970)), "oauth_version": "1.0"]
        if extra["oauth_callback"] == nil, let token = Keychain.get("praisecharts-token"), !token.isEmpty { oauth["oauth_token"] = token }
        for (name, value) in extra { oauth[name] = value }
        let pairs: [(String, String)] = query + oauth.map { ($0.key, $0.value) }
        let encoded: [(String, String)] = pairs.map { (Self.encode($0.0), Self.encode($0.1)) }
        let parameters = encoded.sorted { (a: (String, String), b: (String, String)) -> Bool in a.0 == b.0 ? a.1 < b.1 : a.0 < b.0 }
        let joined: String = parameters.map { $0.0 + "=" + $0.1 }.joined(separator: "&")
        let base = [method.uppercased(), Self.encode(url), Self.encode(joined)].joined(separator: "&")
        let signingKey = Self.encode(consumerSecret) + "&" + Self.encode(secret ?? Keychain.get("praisecharts-token-secret") ?? "")
        let signature = Data(HMAC<Insecure.SHA1>.authenticationCode(for: Data(base.utf8), using: SymmetricKey(data: Data(signingKey.utf8)))).base64EncodedString()
        oauth["oauth_signature"] = signature
        return "OAuth " + oauth.sorted { $0.key < $1.key }.map { Self.encode($0.key) + "=\"" + Self.encode($0.value) + "\"" }.joined(separator: ", ")
    }

    private func send(_ method: String, _ url: String, query: [(String, String)] = [], extra: [String: String] = [:], secret: String? = nil) async throws -> (Data, Int, String) {
        var components = URLComponents(string: url)!
        if !query.isEmpty { components.percentEncodedQuery = query.map { Self.encode($0.0) + "=" + Self.encode($0.1) }.joined(separator: "&") }
        var request = URLRequest(url: components.url!, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue(try authorization(method, url, query: query, extra: extra, secret: secret), forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        return (data, http?.statusCode ?? 0, http?.value(forHTTPHeaderField: "Content-Type") ?? "")
    }

    private func json(_ url: String, query: [(String, String)]) async throws -> JSONRecord {
        let (data, status, _) = try await send("GET", url, query: query)
        if status == 401 { throw StudioError("PraiseCharts asks to sign in again. Use sign_in_to_praisecharts.") }
        guard (200..<300).contains(status), let record = try JSONSerialization.jsonObject(with: data) as? JSONRecord else { throw StudioError("PraiseCharts answered \(status).") }
        return record
    }

    // MARK: Signing in

    private func signIn() async throws -> String {
        let listener = try NWListener(using: .tcp, on: .any)
        var finish: (() -> Void)?
        let callback = AsyncStream<[String: String]> { continuation in
            finish = { continuation.finish() }
            listener.newConnectionHandler = { connection in
                connection.start(queue: .main)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                    let line = String(decoding: data ?? Data(), as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
                    let target = line.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                    var values: [String: String] = [:]
                    for item in URLComponents(string: "http://localhost" + target)?.queryItems ?? [] { values[item.name] = item.value ?? "" }
                    let page = "<html><body style='font-family:-apple-system;text-align:center;padding:60px'><h2>Screens is connected to PraiseCharts.</h2><p>You can close this window.</p></body></html>"
                    connection.send(content: Data(("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n" + page).utf8),
                                    completion: .contentProcessed { _ in connection.cancel() })
                    if values["oauth_token"] != nil { continuation.yield(values) }
                }
            }
            listener.start(queue: .main)
        }
        defer { listener.cancel() }
        for _ in 0..<50 where listener.port == nil { try await Task.sleep(for: .milliseconds(100)) }
        guard let port = listener.port?.rawValue else { throw StudioError("Screens could not wait for the PraiseCharts approval.") }
        Keychain.set("praisecharts-token", nil)
        Keychain.set("praisecharts-token-secret", nil)
        let (requestData, requestStatus, _) = try await send("POST", Self.api + "/oauth/request_token", extra: ["oauth_callback": "http://127.0.0.1:\(port)/praisecharts"])
        let requested = Self.form(requestData)
        guard (200..<300).contains(requestStatus), let token = requested["oauth_token"], let tokenSecret = requested["oauth_token_secret"] else {
            throw StudioError("PraiseCharts did not accept Screens' developer key (\(requestStatus)).")
        }
        #if os(macOS)
        NSWorkspace.shared.open(URL(string: Self.api + "/oauth/authorize?oauth_token=" + Self.encode(token))!)
        #endif
        var approval: [String: String]?
        let deadline = Date().addingTimeInterval(300)
        let stop = finish
        Task { try? await Task.sleep(for: .seconds(300)); stop?() }
        for await values in callback where values["oauth_token"] == token { approval = values; break }
        guard Date() < deadline, let verifier = approval?["oauth_verifier"] else { throw StudioError("PraiseCharts was not approved.") }
        Keychain.set("praisecharts-token", token)
        let (accessData, accessStatus, _) = try await send("POST", Self.api + "/oauth/access_token", extra: ["oauth_verifier": verifier], secret: tokenSecret)
        let access = Self.form(accessData)
        guard (200..<300).contains(accessStatus), let final = access["oauth_token"], let finalSecret = access["oauth_token_secret"] else {
            Keychain.set("praisecharts-token", nil)
            throw StudioError("PraiseCharts did not finish signing in (\(accessStatus)).")
        }
        Keychain.set("praisecharts-token", final)
        Keychain.set("praisecharts-token-secret", finalSecret)
        let me = try await json(Self.api + "/v1.0/me", query: [])
        account = [me["name"] as? String, me["organization"] as? String].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        return account ?? "PraiseCharts"
    }

    private static func form(_ data: Data) -> [String: String] {
        var result: [String: String] = [:]
        for pair in String(decoding: data, as: UTF8.self).split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
            if parts.count == 2 { result[parts[0]] = parts[1] }
        }
        return result
    }

    // MARK: Songs

    private func song(_ item: JSONRecord, owned: Bool) -> Song? {
        guard let id = (item["id"] as? NSNumber)?.intValue ?? Int("\(item["id"] ?? "")") else { return nil }
        let details = item["details"] as? JSONRecord ?? [:]
        let products = item["products"] as? [JSONRecord] ?? []
        let chart = products.first { $0["code"] as? String == "W" } ?? products.first { $0["has_chordpro"] as? Bool == true }
        let permissions = chart?["permissions"] as? JSONRecord ?? [:]
        let owns = owned || permissions["owns_file"] as? Bool == true || permissions["in_library"] as? Bool == true || permissions["can_download"] as? Bool == true
        let artists = ((details["artists"] as? JSONRecord)?["names"] as? String) ?? ""
        let ccli = ((details["external_ids"] as? JSONRecord)?["ccli_number"]).map { "\($0)" }.flatMap { $0 == "<null>" || $0.isEmpty ? nil : $0 }
        return Song(id: id, title: details["title"] as? String ?? "Untitled", artists: artists,
                    key: (details["original_key"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                    keys: (details["keys"] as? String ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
                    ccli: ccli, copyright: details["copyright_line"] as? String, lyrics: details["lyrics"] as? String ?? "",
                    chartSKU: chart?["sku"] as? String, owned: owns)
    }

    private func search(_ text: String, limit: Int, product: Bool = false) async throws -> [Song] {
        if product, let number = Int(text) {
            let result = try await json(Self.api + "/v1.0/catalog/search", query: [("product_codes[]", String(number)), ("limit", "1")])
            return ((result["arrangements"] as? JSONRecord)?["items"] as? [JSONRecord] ?? []).compactMap { song($0, owned: false) }
        }
        let result = try await json(Self.api + "/v1.0/library/search", query: [("q", text), ("limit", String(limit)), ("product_types[]", "sheet_music")])
        let owned = ((result["in_library"] as? JSONRecord)?["items"] as? [JSONRecord] ?? []).compactMap { song($0, owned: true) }
        let other = ((result["other_results"] as? JSONRecord)?["items"] as? [JSONRecord] ?? []).compactMap { song($0, owned: false) }
        return owned + other.filter { candidate in !owned.contains { $0.id == candidate.id } }
    }

    private func chordPro(_ song: Song, key: String?) async throws -> String {
        guard let sku = song.chartSKU else { throw StudioError("\(song.title) has no Chords & Lyrics chart.") }
        var query = [("skus[]", sku), ("chordpro_option", "chordpro")]
        if let key = key ?? song.key { query.append(("keys[]", key)) }
        let (data, status, type) = try await send("GET", Self.downloads + "/download", query: query)
        guard (200..<300).contains(status) else { throw StudioError("PraiseCharts did not send the chord chart (\(status)).") }
        if type.contains("zip") || data.starts(with: [0x50, 0x4B]) {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("praisecharts-\(UUID().uuidString).zip")
            try data.write(to: file)
            let folder = try FileFormats.unpack(file)
            let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
            while let item = walker?.nextObject() as? URL {
                if ["cho", "chordpro", "pro", "txt"].contains(item.pathExtension.lowercased()), let text = try? String(contentsOf: item, encoding: .utf8) { return text }
            }
            throw StudioError("The chord chart download had no ChordPro file.")
        }
        return String(decoding: data, as: UTF8.self)
    }
}
