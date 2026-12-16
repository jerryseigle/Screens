import Foundation

/// Everywhere the stream can go, kept from week to week in Settings › Streaming. Each is either a service Screens is
/// signed in to, or a server address and a stream key. The ones that are on all get the same picture and sound, and keys
/// stay in this computer's Keychain.
@MainActor
final class StreamDestinations: ObservableObject {
    static let shared = StreamDestinations(defaults: ScreensPreferences.current)

    struct Destination: Identifiable, Codable, Equatable {
        var id = UUID().uuidString
        var serviceID: String
        var name: String
        var server = ""
        /// Screens gets the address and key itself from the account that is signed in.
        var signedIn = false
        /// Its key only works for one stream, so it is asked for before each one and forgotten afterward.
        var newKeyEachTime = false
        var enabled = true

        var service: StreamService { .named(serviceID) }
        var keyAccount: String { "stream-key-" + id }
        var hasKey: Bool { Keychain.has(keyAccount) }
    }

    /// The Add destination sheet in Settings: choosing a service, then its name and server. The key is typed straight
    /// into the command that saves it and is never kept here.
    struct Form: Equatable {
        var search = ""
        var serviceID: String?
        /// The destination being changed, or nil for a new one.
        var destinationID: String?
        var name = ""
        var server = ""
        var newKeyEachTime = false
    }

    @Published private(set) var all: [Destination] = []
    @Published private(set) var form: Form?
    @Published private(set) var issue = ""
    private let defaults: UserDefaults
    private weak var broadcast: BroadcastCoordinator?
    private static let storeKey = "broadcast.destinations.v1"

    init(defaults: UserDefaults) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storeKey) {
            all = (try? JSONDecoder().decode([Destination].self, from: data)) ?? []
        } else { bringForward() }
    }

    var chosen: [Destination] { all.filter(\.enabled) }
    /// The destination that is the signed-in channel on a service, if it was added.
    func signedIn(_ service: StreamService.SignIn) -> Destination? { all.first { $0.signedIn && $0.service.signIn == service } }
    /// Destinations that are on and still need a key before a stream can start.
    var needingKey: [Destination] { chosen.filter { !$0.signedIn && !$0.hasKey } }

    /// How much upload the chosen destinations need, with room to spare, in megabits a second.
    func uploadNeeded(kbps: Int) -> Double {
        chosen.reduce(0) { $0 + Double(min(kbps, $1.service.maxKbps ?? kbps) + 160) } * 1.25 / 1000
    }

    // MARK: Saving

    private func save() {
        if let data = try? JSONEncoder().encode(all) { defaults.set(data, forKey: Self.storeKey) }
    }

    /// Earlier versions kept one main server, one YouTube sign-in and a list of extra servers apart.
    private func bringForward() {
        struct Main: Decodable { var server: String?; var service: String? }
        struct Extra: Decodable { var id: String; var name: String; var server: String; var enabled: Bool }
        let main = defaults.data(forKey: "broadcast.settings.v1").flatMap { try? JSONDecoder().decode(Main.self, from: $0) }
        let toServer = main?.service == StreamService.customID || main?.service == nil
        if defaults.data(forKey: YouTubeAccount.channelKey) != nil {
            all.append(Destination(serviceID: "youtube", name: "YouTube", signedIn: true, enabled: !toServer || (main?.server ?? "").isEmpty))
        }
        if let server = main?.server, !server.isEmpty {
            let destination = Destination(serviceID: Self.service(at: server), name: StreamService.named(Self.service(at: server)).name, server: server, enabled: toServer)
            let key = Keychain.get("stream-key-main")
            Keychain.set(destination.keyAccount, key)
            if destination.hasKey || key == nil { Keychain.set("stream-key-main", nil) }
            all.append(destination)
        }
        let extras = defaults.data(forKey: "studio.broadcast.extra_destinations").flatMap { try? JSONDecoder().decode([Extra].self, from: $0) } ?? []
        all += extras.map { Destination(id: $0.id, serviceID: Self.service(at: $0.server), name: $0.name, server: $0.server, enabled: $0.enabled) }
        save()
    }

    /// The service an address belongs to.
    private static func service(at server: String) -> String {
        guard let host = URLComponents(string: server)?.host?.lowercased() else { return StreamService.customID }
        func domain(_ host: String) -> String { host.split(separator: ".").suffix(2).joined(separator: ".") }
        return StreamService.all.first { URLComponents(string: $0.server)?.host.map(domain) == domain(host) }?.id ?? StreamService.customID
    }

    static func checked(server: String) throws -> String {
        let trimmed = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URLComponents(string: trimmed), ["rtmp", "rtmps"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false,
              url.user == nil, url.password == nil, url.fragment == nil
        else { throw StudioError("Use a server address that starts with rtmp:// or rtmps://, with the stream key in its own field.") }
        return trimmed
    }

    // MARK: Changes

    /// Adds the signed-in channel, or turns it on if it is already there.
    func addSignedIn(_ service: StreamService.SignIn) {
        if let index = all.firstIndex(where: { $0.signedIn && $0.service.signIn == service }) { all[index].enabled = true }
        else { all.append(Destination(serviceID: service.rawValue, name: StreamService.named(service.rawValue).name, signedIn: true)) }
        form = nil
        save()
    }

    func removeSignedIn(_ service: StreamService.SignIn) {
        all.removeAll { $0.signedIn && $0.service.signIn == service }
        save()
    }

    private func index(_ args: JSONRecord) throws -> Int {
        guard let index = all.firstIndex(where: { $0.id == args["destination_id"] as? String }) else { throw StudioError("Choose a destination from list_stream_destinations.") }
        return index
    }

    private func name(_ text: String?, or usual: String) -> String {
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? usual : String(trimmed.prefix(60))
    }

    private func key(in args: JSONRecord) -> String? {
        (args["key"] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    private func add(_ args: JSONRecord) throws -> Destination {
        let service = StreamService.named(args["service"] as? String ?? StreamService.customID)
        let server = try Self.checked(server: (args["server"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? service.server)
        var destination = Destination(serviceID: service.id, name: name(args["name"] as? String, or: service.name), server: server)
        destination.newKeyEachTime = args["new_key_each_time"] as? Bool ?? service.newKeyEachTime
        let key = key(in: args)
        guard key != nil || destination.newKeyEachTime else { throw StudioError("Paste the stream key from \(service.id == StreamService.customID ? "the service" : service.name).") }
        Keychain.set(destination.keyAccount, key)
        all.append(destination)
        save()
        return destination
    }

    private func update(_ args: JSONRecord) throws {
        let index = try index(args)
        var next = all[index]
        let running = broadcast?.streaming == true
        if let text = args["name"] as? String { next.name = name(text, or: next.service.name) }
        if let server = args["server"] as? String {
            guard !next.signedIn else { throw StudioError("\(next.service.name) chooses the server while Screens is signed in to it.") }
            guard !running else { throw StudioError("End the stream before changing a server.") }
            next.server = try Self.checked(server: server)
        }
        if let each = args["new_key_each_time"] as? Bool { next.newKeyEachTime = each }
        let newKey = key(in: args)
        if newKey != nil {
            guard !next.signedIn else { throw StudioError("\(next.service.name) gives Screens the key while it is signed in.") }
        } else if next.server != all[index].server {
            // A key belongs to its server, so it never goes to a different one.
            guard next.newKeyEachTime else { throw StudioError("Paste the stream key for the new server too.") }
            Keychain.set(next.keyAccount, nil)
        }
        if let enabled = args["enabled"] as? Bool, enabled != next.enabled {
            if running, next.signedIn { throw StudioError("End the stream before turning \(next.service.name) on or off.") }
            if running, enabled, newKey == nil, !next.hasKey { throw StudioError("Paste \(next.name)'s stream key first.") }
            next.enabled = enabled
        }
        if let newKey { Keychain.set(next.keyAccount, newKey) }
        let turned = next.enabled != all[index].enabled
        all[index] = next
        save()
        if running, turned { next.enabled ? broadcast?.join(target(next)) : broadcast?.leave(next.id) }
    }

    private func remove(_ args: JSONRecord) throws {
        let destination = all[try index(args)]
        guard !destination.signedIn else { throw StudioError("Sign out of \(destination.service.name) to remove it (sign_out_\(destination.serviceID)).") }
        broadcast?.leave(destination.id)
        Keychain.set(destination.keyAccount, nil)
        all.removeAll { $0.id == destination.id }
        if form?.destinationID == destination.id { form = nil }
        save()
    }

    // MARK: Streaming

    func target(_ destination: Destination) -> StreamConnection.Target {
        .init(destinationID: destination.id, server: destination.server, key: Keychain.get(destination.keyAccount) ?? "", maxKbps: destination.service.maxKbps)
    }

    /// Every chosen destination that has its own key. The signed-in ones get theirs as the stream starts.
    func keyTargets() throws -> [StreamConnection.Target] {
        guard !chosen.isEmpty else { throw StudioError(all.isEmpty ? "Add somewhere to stream to in Settings › Streaming." : "Turn on at least one place to stream to.") }
        if let missing = needingKey.first { throw StudioError("Paste \(missing.name)'s stream key\(missing.newKeyEachTime ? " for this stream" : ""), or turn it off.") }
        return chosen.filter { !$0.signedIn }.map(target)
    }

    /// Keys that only work once are forgotten when the stream ends.
    func streamEnded() {
        for destination in all where destination.newKeyEachTime { Keychain.set(destination.keyAccount, nil) }
        objectWillChange.send()
    }

    /// How a destination is doing, as the pill beside it says.
    func status(_ destination: Destination) -> BroadcastState { broadcast?.connection(destination.id)?.state ?? .offline }

    func detail(_ destination: Destination) -> String {
        if let issue = broadcast?.connection(destination.id)?.issue, !issue.isEmpty { return issue }
        switch (destination.signedIn, destination.service.signIn) {
        case (true, .youTube):
            return YouTubeAccount.shared.expired ? "Sign in again" : YouTubeAccount.shared.channel?.title ?? "Not signed in"
        case (true, .twitch):
            return TwitchAccount.shared.expired ? "Sign in again" : TwitchAccount.shared.channel?.name ?? "Not signed in"
        default:
            if destination.hasKey { return destination.newKeyEachTime ? "Key ready for this stream" : "Stream key saved" }
            return destination.newKeyEachTime ? "Needs a key for each stream" : "Needs a stream key"
        }
    }

    private func record(_ destination: Destination) -> JSONRecord {
        let connection = broadcast?.connection(destination.id)
        return ["id": destination.id, "service": destination.serviceID, "name": destination.name, "server": destination.server, "signed_in": destination.signedIn,
                "enabled": destination.enabled, "new_key_each_time": destination.newKeyEachTime, "has_key": destination.hasKey, "detail": detail(destination),
                "state": status(destination).rawValue, "send_kbps": connection?.kbps ?? 0, "reconnect_attempts": connection?.attempts ?? 0]
    }

    var records: [JSONRecord] { all.map(record) }

    // MARK: Commands

    static let recordFields = [
        CommandField("id", "string", "Destination ID."), CommandField("service", "string", "Its service, from list_stream_services."), CommandField("name", "string", "Its name."),
        CommandField("server", "string", "Its server address, or empty when the signed-in service chooses it."), CommandField("signed_in", "boolean", "Screens is signed in to it and needs no key."),
        CommandField("enabled", "boolean", "The stream goes here."), CommandField("new_key_each_time", "boolean", "Its key is asked for before each stream and forgotten afterward."),
        CommandField("has_key", "boolean", "A stream key is saved."), CommandField("detail", "string", "The line under its name: the channel, whether it needs a key, or what is wrong."),
        CommandField("state", "string", "How its connection is.", choices: BroadcastState.allCases.map(\.rawValue)), CommandField("send_kbps", "integer", "What it is being sent now.", min: 0),
        CommandField("reconnect_attempts", "integer", "How many times it has reconnected in this stream.", min: 0)
    ]

    func register(in store: StudioStore, broadcast: BroadcastCoordinator) {
        self.broadcast = broadcast
        let list = CommandField.structure([
            CommandField("destinations", "array", "Each place, with how it is doing.", items: CommandField.structure(Self.recordFields)),
            CommandField("upload_needed_mbps", "number", "The upload speed the ones that are on need, with room to spare.", min: 0),
            CommandField("form", "object", "The Add destination sheet while it is open: search, service, destination_id, name, server, new_key_each_time.", required: false),
            CommandField("issue", "string", "Why the sheet's Add or Save was refused, or empty.")
        ])
        func snapshot() -> JSONRecord {
            var result: JSONRecord = ["destinations": records, "upload_needed_mbps": uploadNeeded(kbps: broadcast.settings.kbps), "issue": issue]
            if let form {
                result["form"] = ["search": form.search, "service": form.serviceID ?? "", "destination_id": form.destinationID ?? "", "name": form.name, "server": form.server,
                                  "new_key_each_time": form.newKeyEachTime] as JSONRecord
            }
            return result
        }
        /// The sheet stays open with the reason when its button is refused, and closes when it works.
        func fromForm(_ action: () throws -> Void) throws -> JSONRecord {
            do { try action() } catch { issue = error.localizedDescription; throw error }
            issue = ""
            form = nil
            return snapshot()
        }
        let id = CommandField("destination_id", "string", "Destination from list_stream_destinations.")
        let services = StreamService.all.map(\.id)
        let details = [
            CommandField("name", "string", "What to call it, such as Church Facebook. Empty uses the service's name.", required: false),
            CommandField("server", "string", "RTMP or RTMPS server address, without the key. The service's usual one when left out.", required: false),
            CommandField("key", "string", "Its stream key. Write only: it is kept in this computer's Keychain.", required: false),
            CommandField("new_key_each_time", "boolean", "The service gives a new key for every stream, so ask for it before each one.", required: false)
        ]
        store.registerNativeTool(name: "list_stream_services", description: "List every service Screens can stream to, as Add destination in Settings › Streaming shows them, with each one's server, stream key page and whether Screens can sign in to it.",
                                 inputs: CommandField.structure([CommandField("query", "string", "Words to find in the names.", required: false)]), outputSchema: CommandField.structure([
                                     CommandField("services", "array", "In the order the sheet shows them.", items: CommandField.structure([
                                         CommandField("id", "string", "Service ID."), CommandField("name", "string", "Its name."), CommandField("group", "string", "Where the sheet lists it."),
                                         CommandField("server", "string", "Its usual server, or empty when it gives each person their own."), CommandField("key_page", "string", "The web page with the stream key, or empty."),
                                         CommandField("new_key_each_time", "boolean", "It gives a new key for every stream."), CommandField("sign_in", "boolean", "Screens can sign in to it and needs no key."),
                                         CommandField("max_kbps", "integer", "The most video it takes, or 0 when it doesn't say.", min: 0), CommandField("note", "string", "Something to know before choosing it, or empty.")
                                     ]))
                                 ]), readOnly: true) { args in
            ["services": StreamService.search(args["query"] as? String ?? "").map { service in
                ["id": service.id, "name": service.name, "group": service.group.title, "server": service.server, "key_page": service.keyPage, "new_key_each_time": service.newKeyEachTime,
                 "sign_in": Self.canSignIn(service), "max_kbps": service.maxKbps ?? 0, "note": service.note] as JSONRecord
            }]
        }
        store.registerNativeTool(name: "list_stream_destinations", description: "List where the stream goes, as Settings › Streaming and the Live page show it: each destination, whether it is on, and how its connection is doing.",
                                 inputs: CommandField.structure([]), outputSchema: list, readOnly: true) { _ in snapshot() }
        store.registerNativeTool(name: "add_stream_destination", description: "Add a place to stream to with its stream key, such as Facebook or any RTMP server. sign_in_youtube and sign_in_twitch add a channel with no key at all.",
                                 inputs: CommandField.structure([CommandField("service", "string", "The service, or custom for any other RTMP server.", choices: services)] + details), outputSchema: list) { [self] args in
            try fromForm {
                let added = try add(args)
                if broadcast.streaming, added.hasKey { broadcast.join(target(added)) }
            }
        }
        store.registerNativeTool(name: "update_stream_destination", description: "Change a destination's name, server or key, or turn it on or off. One with a key can be turned on or off while the stream runs.",
                                 inputs: CommandField.structure([id] + details + [CommandField("enabled", "boolean", "Stream to it.", required: false)]), outputSchema: list) { [self] args in
            guard let form, form.destinationID == args["destination_id"] as? String else { try update(args); return snapshot() }
            return try fromForm { try update(args) }
        }
        store.registerNativeTool(name: "remove_stream_destination", description: "Forget a destination and its stream key, and stop streaming to it. A channel that is signed in goes with sign_out_youtube or sign_out_twitch.",
                                 inputs: CommandField.structure([id]), outputSchema: list) { [self] args in
            try remove(args)
            return snapshot()
        }
        store.registerNativeTool(name: "set_stream_destination_form", description: "Open, fill in or close the Add destination sheet in Settings › Streaming. Choose a service to see its name, server and key; an empty service goes back to the list. The stream key itself goes to add_stream_destination or update_stream_destination.",
                                 inputs: CommandField.structure([
                                     CommandField("open", "boolean", "Show the sheet, or close it without saving.", required: false), CommandField("search", "string", "Words that narrow the services.", required: false),
                                     CommandField("service", "string", "The service chosen, or empty for the list.", required: false, choices: services + [""]),
                                     CommandField("destination_id", "string", "Open the sheet to change this destination instead of adding one.", required: false),
                                     CommandField("name", "string", "The name typed.", required: false), CommandField("server", "string", "The server typed.", required: false),
                                     CommandField("new_key_each_time", "boolean", "The switch for a key that changes.", required: false)
                                 ]), outputSchema: list) { [self] args in
            if args["open"] as? Bool == false { form = nil; issue = ""; return snapshot() }
            var next = form ?? Form()
            if form == nil { issue = "" }
            if args["destination_id"] != nil {
                let destination = all[try index(args)]
                guard !destination.signedIn else { throw StudioError("There is nothing to change: Screens is signed in to \(destination.service.name).") }
                next = Form(serviceID: destination.serviceID, destinationID: destination.id, name: destination.name, server: destination.server, newKeyEachTime: destination.newKeyEachTime)
            }
            if let search = args["search"] as? String { next.search = search }
            if let id = args["service"] as? String {
                let service = StreamService.named(id)
                next = id.isEmpty ? Form(search: next.search) : Form(search: next.search, serviceID: id, name: service.id == StreamService.customID ? "" : service.name, server: service.server, newKeyEachTime: service.newKeyEachTime)
                issue = ""
            }
            if let name = args["name"] as? String { next.name = name }
            if let server = args["server"] as? String { next.server = server }
            if let each = args["new_key_each_time"] as? Bool { next.newKeyEachTime = each }
            form = next
            return snapshot()
        }
        store.registerNativeTool(name: "open_stream_key_page", description: "Open the service's own page that shows the stream key, in the browser, as Get your stream key does.",
                                 inputs: CommandField.structure([CommandField("service", "string", "The service.", choices: services)]), outputSchema: PresentationCommands.ack) { args in
            let service = StreamService.named(args["service"] as? String ?? "")
            guard let url = service.keyURL else { throw StudioError("Sign in to \(service.name) in your browser and look for its stream key or encoder settings.") }
            YouTubeChatPage.openInBrowser(url)
            return ["ok": true]
        }
    }

    /// This copy of Screens can sign in to the service.
    static func canSignIn(_ service: StreamService) -> Bool {
        switch service.signIn {
        case .youTube: YouTubeAccount.shared.available
        case .twitch: TwitchAccount.shared.available
        case nil: false
        }
    }
}
