import Foundation
import Combine

struct PlanningChoice: Codable, Identifiable {
    var id: String
    var name: String
    var dates: String?

    init(_ record: PlanningRecord) {
        id = record.id
        name = record.name
        dates = record.attributes.dates
    }

    var fields: JSONRecord {
        var result: JSONRecord = ["id": id, "name": name]
        if let dates { result["dates"] = dates }
        return result
    }
}

struct PlanningPreview: Codable {
    struct Row: Codable, Identifiable {
        var id: String
        var title: String
        var section: String
    }
    var preview_id: String
    var title: String
    var items: [Row]
}

struct ScheduledService: Identifiable {
    let id: String
    let title: String
    let day: String?
    let source: String
    var typeID: String?
    var planID: String?
}

/// The operator's Planning Center connection. The browser sign-in is kept in the Keychain between launches
/// (PlanningCenterSavedSignIn); credentials never enter the tool registry.
@MainActor
final class PlanningCenterConnection: ObservableObject {
    static let shared = PlanningCenterConnection()
    private let defaults: UserDefaults
    private let clientKey = "screens.planning.publicClientID"
    let bundledClientID: String
    @Published private(set) var publicClientID: String
    enum SignInPhase: String { case idle, requested, signingIn, cancelled, failed }
    @Published private(set) var browserSignIn = SignInPhase.idle
    private var browserRequestID: UUID?
    @Published private(set) var editingSetup = false
    @Published private(set) var draftClientID = ""
    @Published private(set) var showingToken = false
    @Published private(set) var tokenReady = false
    @Published private(set) var connectingToken = false
    @Published var setupWorking = false
    @Published var setupIssue: String?

    var canSignIn: Bool { !connected && !restoringSignIn && !publicClientID.isEmpty && !editingSetup && !setupWorking && !connectingToken }
    var canSaveSetup: Bool { canSetClientID && !draftClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var canConnectToken: Bool { !connected && showingToken && tokenReady && !connectingToken && !setupWorking }
    private var pendingTokenClient: PlanningCenterClient?

    enum AccountPage: String { case applications, personalTokens = "personal_tokens"
        var url: URL {
            switch self {
            case .applications: URL(string: "https://api.planningcenteronline.com/oauth/applications")!
            case .personalTokens: URL(string: "https://api.planningcenteronline.com/personal_access_tokens")!
            }
        }
    }
    struct LinkRequest: Identifiable { let id = UUID(); let page: AccountPage }
    @Published private(set) var accountLink: LinkRequest?
    func takeAccountLink() -> URL? {
        defer { accountLink = nil }
        return accountLink?.page.url
    }

    // Only the native secure form supplies a credential. The command can submit it but cannot read it.
    func stageToken(_ value: PlanningCenterClient?) {
        pendingTokenClient = value
        tokenReady = value != nil
    }

    init(defaults: UserDefaults = .standard,
         bundledClientID: String = Bundle.main.object(forInfoDictionaryKey: "ScreensPlanningCenterClientID") as? String ?? "") {
        self.defaults = defaults
        self.bundledClientID = bundledClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        publicClientID = self.bundledClientID.isEmpty ? (defaults.string(forKey: clientKey) ?? "") : self.bundledClientID
    }

    func beginBrowserSignIn() -> UUID? {
        guard browserSignIn == .requested, let id = browserRequestID else { return nil }
        browserSignIn = .signingIn
        return id
    }

    func finishBrowserSignIn(_ id: UUID, cancelled: Bool) {
        guard browserRequestID == id else { return }
        browserRequestID = nil
        browserSignIn = cancelled ? .cancelled : .failed
    }
    enum BrowserPage: String { case connection, serviceTypes = "service_types", plans, preview }

    struct Browser {
        var page = BrowserPage.connection
        var serviceTypes: [PlanningChoice] = []
        var selectedType: PlanningChoice?
        var plans: [PlanningChoice] = []
        var cursor: String?
        var seenCursors: Set<String> = []
        var preview: PlanningPreview?
        /// The plan the preview shows.
        var planID: String?
    }
    @Published private(set) var browser = Browser()
    @Published private(set) var browserLoading = false
    @Published var browserIssue: String?
    private var browserRevision = UUID()

    @Published private(set) var connected = false
    /// Screens is reconnecting the sign-in saved on this Mac.
    @Published private(set) var restoringSignIn = false
    @Published private(set) var calendar: [ScheduledService] = []
    private(set) var scheduleLoaded = false
    private var client: PlanningCenterClient?
    private var generation = UUID()
    private var types: [String: PlanningRecord] = [:]
    private var plans: [String: [String: PlanningRecord]] = [:]
    private struct Preview {
        var id: String
        var source: ServicePlan
        var previousImport: ServicePlan?
        var draft: ServicePlan
    }
    private var previews: [Preview] = []

    func connect(_ newClient: PlanningCenterClient, using store: StudioStore, browserRequest: UUID? = nil) async throws -> JSONRecord {
        if let browserRequest, browserRequest != browserRequestID { throw CancellationError() }
        disconnect(resetBrowser: browserRequest == nil)
        client = newClient
        let attempt = generation
        do {
            let result = try await store.performAsync("list_planning_service_types")
            try check(attempt)
            connected = true
            editingSetup = false
            showingToken = false
            stageToken(nil)
            browserRequestID = nil
            browserSignIn = .idle
            return result
        } catch {
            if attempt == generation { disconnect(resetBrowser: browserRequest == nil) }
            throw error
        }
    }

    /// Reconnects the sign-in saved on this Mac when Screens opens. Without the internet it stays saved and is tried
    /// again next launch; only Planning Center refusing it forgets it.
    private func restoreSavedSignIn(using store: StudioStore) {
        guard !connected, let client = PlanningCenterAuthorization.savedClient(clientID: publicClientID) else { return }
        restoringSignIn = true
        Task { [weak self, weak store] in
            guard let self, let store else { return }
            defer { restoringSignIn = false }
            do { _ = try await connect(client, using: store) }
            catch { if !PlanningCenterSavedSignIn.exists { setupIssue = error.localizedDescription } }
        }
    }

    private func disconnect(resetBrowser: Bool = true) {
        generation = UUID()
        browserRevision = UUID()
        browserLoading = false
        browserIssue = nil
        browser = Browser()
        client = nil
        types.removeAll()
        plans.removeAll()
        previews.removeAll()
        calendar = []
        scheduleLoaded = false
        connected = false
        if resetBrowser {
            browserRequestID = nil
            browserSignIn = .idle
        }
    }

    /// Planning Center Live for a plan: where the church's live controller is in the plan, with every item, for stage
    /// screens. Nil until the account is connected.
    func liveRecord(serviceType: String, plan: String) async throws -> JSONRecord? {
        guard let client else { return nil }
        return try await client.record(path: "/services/v2/service_types/\(serviceType)/plans/\(plan)/live", include: "current_item_time,items")
    }

    private func authorized() throws -> (PlanningCenterClient, UUID) {
        guard let client else { throw StudioError("Connect your Planning Center account in Connections first.") }
        return (client, generation)
    }

    private func check(_ id: UUID) throws {
        try Task.checkCancellation()
        guard id == generation else { throw StudioError("The Planning Center connection changed. Connect and try again.") }
    }

    func serviceChoices(_ local: [ServicePlan]) -> [ScheduledService] {
        let localIDs = Set(local.map(\.id))
        let localChoices = local.map { ScheduledService(id: $0.id, title: $0.title, day: $0.scheduledDate, source: $0.providerName) }
        return (localChoices + calendar.filter { !localIDs.contains($0.id) }).sorted {
            if $0.day != $1.day { return ($0.day ?? "") < ($1.day ?? "") }
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    private func updateCalendar() {
        calendar = plans.flatMap { key, records in records.values.map { record in
            let name = [record.attributes.title ?? types[key]?.name ?? record.name, record.attributes.dates ?? ""]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            return ScheduledService(id: PlanningCenterDraft.id(serviceType: key, plan: record.id), title: name,
                                    day: record.attributes.sortDate.map { String($0.prefix(10)) },
                                    source: "Planning Center", typeID: key, planID: record.id)
        }}
    }

    func registerCommands(in store: StudioStore) {
        registerSongDetails(in: store)
        registerSetup(in: store)
        restoreSavedSignIn(using: store)
        let empty = CommandField.structure([])
        let typeID = CommandField("service_type_id", "string", "ID from list_planning_service_types.")
        let planID = CommandField("plan_id", "string", "ID from list_planning_plans for this service type.")
        let choice = CommandField.structure([CommandField("id", "string", "Planning Center ID."),
                                            CommandField("name", "string", "Display title."),
                                            CommandField("dates", "string", "Scheduled service dates.", required: false)])
        let connectionInfo = CommandField.structure([
            CommandField("connected", "boolean", "Signed in. The browser sign-in stays saved on this Mac until disconnect_planning_center."),
            CommandField("restoring_sign_in", "boolean", "Screens is reconnecting the sign-in saved on this Mac."),
            CommandField("saved_sign_in", "boolean", "A browser sign-in is saved on this Mac."),
            CommandField("public_client_id", "string", "Public OAuth application ID. Empty until configured."),
            CommandField("can_edit_client_id", "boolean", "The public ID can be set when this build has no bundled ID and the account is disconnected."),
            CommandField("browser_sign_in", "string", "Browser sign-in activity. Check connected for the final connection state.",
                         choices: ["idle", "requested", "signingIn", "cancelled", "failed"])
        ])
        store.registerNativeTool(name: "get_planning_connection", description: "Read Planning Center session status and public sign-in setup. Credentials stay with the operator.",
                                 inputs: empty, outputSchema: connectionInfo, readOnly: true) { [self] _ in
            ["connected": connected, "restoring_sign_in": restoringSignIn, "saved_sign_in": PlanningCenterSavedSignIn.exists,
             "public_client_id": publicClientID,
             "can_edit_client_id": canSetClientID, "browser_sign_in": browserSignIn.rawValue]
        }
        store.registerNativeTool(name: "set_planning_public_client_id", description: "Configure the public Planning Center application ID used by browser sign-in.",
                                 inputs: CommandField.structure([CommandField("public_client_id", "string", "The registered public application ID. Never supply a client secret.")]),
                                 outputSchema: PresentationCommands.ack) { [self] args in
            guard canSetClientID else { throw StudioError("The public client ID cannot be changed while signing in, while connected, or in a build with a bundled ID.") }
            let id = (args["public_client_id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty else { throw StudioError("Enter a public Planning Center application ID.") }
            defaults.set(id, forKey: clientKey)
            publicClientID = id
            editingSetup = false
            draftClientID = id
            return ["ok": true]
        }
        store.registerNativeTool(name: "request_planning_sign_in", description: "Open Connections and request native browser sign-in. The operator completes authorization. Poll get_planning_connection for progress.",
                                 inputs: empty, outputSchema: PresentationCommands.ack) { [self, weak store] _ in
            guard !connected, !connectingToken else { throw StudioError("A Planning Center connection is active.") }
            guard !publicClientID.isEmpty else { throw StudioError("Set the public Planning Center client ID before requesting browser sign-in.") }
            if browserSignIn != .requested && browserSignIn != .signingIn {
                guard let store else { throw StudioError("The service workspace has closed.") }
                try store.perform("open_workspace_view", ["view": "connections"])
                browserRequestID = UUID()
                browserSignIn = .requested
            }
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "list_planning_service_types", description: "List available service types from the operator's connected Planning Center organization.",
                                      inputs: empty, outputSchema: CommandField.structure([CommandField("service_types", "array", "Service types.", items: choice)]), readOnly: true) { [self] _ in
            let (connection, session) = try authorized()
            let records = try await connection.serviceTypes()
            try check(session)
            types = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
            return ["service_types": records.map { PlanningChoice($0).fields }]
        }
        store.registerNativeAsyncTool(name: "list_planning_plans", description: "List plans for a service type. Use next_cursor to request another page.",
                                      inputs: CommandField.structure([typeID, CommandField("cursor", "string", "next_cursor from the previous page.", required: false)]),
                                      outputSchema: CommandField.structure([CommandField("plans", "array", "Plans in date order.", items: choice),
                                        CommandField("next_cursor", "string", "Cursor for more plans.", required: false)]), readOnly: true) { [self] args in
            let (connection, session) = try authorized()
            let type = args["service_type_id"] as? String ?? ""
            guard types[type] != nil else { throw StudioError("List service types before choosing a plan.") }
            var next: URL?
            if let cursor = args["cursor"] as? String {
                guard let url = URL(string: cursor) else { throw StudioError("Use the cursor from the returned plan list.") }
                next = url
            }
            let page = try await connection.plans(serviceType: type, next: next)
            try check(session)
            for record in page.data { plans[type, default: [:]][record.id] = record }
            updateCalendar()
            var result: JSONRecord = ["plans": page.data.map { PlanningChoice($0).fields }]
            if let url = page.links?.next { result["next_cursor"] = url.absoluteString }
            return result
        }
        store.registerNativeAsyncTool(name: "refresh_planning_schedule", description: "Read the latest page of up to 50 plans for each connected service type into the calendar. Older pages can be added using list_planning_plans. Saved plans stay available offline.", inputs: empty, outputSchema: CommandField.structure([CommandField("count","integer","Number of remote plans in the calendar.")]), readOnly: true) { [self] _ in
            let (client, generation) = try authorized()
            let serviceTypes = try await client.serviceTypes()
            var refreshed: [String:[String:PlanningRecord]] = [:]
            for serviceType in serviceTypes {
                try check(generation)
                let records = try await client.plans(serviceType: serviceType.id).data
                refreshed[serviceType.id] = Dictionary(records.map { ($0.id,$0) }, uniquingKeysWith: { _, latest in latest })
            }
            try check(generation)
            types = Dictionary(serviceTypes.map { ($0.id,$0) }, uniquingKeysWith: { _, latest in latest })
            plans = refreshed
            updateCalendar()
            scheduleLoaded = true
            return ["count":calendar.count]
        }
        let scheduledID = CommandField("service_id","string","ID from list_scheduled_services.")
        store.registerNativeTool(name: "list_scheduled_services", description: "List the same date-ordered local and connected plans as the service arrows. Use refresh_planning_schedule to fetch remote plans.",
                                 inputs: empty, outputSchema: PresentationCommands.wrap("services", ["type":"array", "items":CommandField.structure([
                                    scheduledID, CommandField("title","string","Service name."), CommandField("source","string","Planning provider."),
                                    CommandField("available_offline","boolean","Plan is saved locally."), CommandField("scheduled_date","string","Local service date.",required:false)
                                 ])]), readOnly:true) { [self, weak store] _ in
            guard let store else { throw StudioError("The service workspace has closed.") }
            return ["services":serviceChoices(store.scheduledServices).map { entry -> JSONRecord in
                var row: JSONRecord = ["service_id":entry.id,"title":entry.title,"source":entry.source,"available_offline":entry.planID == nil]
                if let day = entry.day { row["scheduled_date"] = day }
                return row
            }]
        }
        store.registerNativeAsyncTool(name: "open_scheduled_service", description: "Open the chosen local service or fetch its Planning Center order into a new editable library copy. Existing local edits and live outputs are preserved.",
                                      inputs: CommandField.structure([scheduledID]), outputSchema: PresentationCommands.ack) { [self, weak store] args in
            guard let store else { throw StudioError("The service workspace has closed.") }
            let id = args["service_id"] as? String ?? ""
            if store.scheduledServices.contains(where: { $0.id == id }) { return try store.perform("open_library_service", ["service_id":id]) }
            guard let entry = calendar.first(where: { $0.id == id }), let plan = entry.planID, let type = entry.typeID else {
                throw StudioError("Refresh the service calendar and try again.")
            }
            let current = store.service
            let preview = try await store.performAsync("preview_planning_plan", ["service_type_id":type, "plan_id":plan])
            try Task.checkCancellation()
            guard store.service == current, let previewID = preview["preview_id"] else { throw StudioError("The selected service changed while the plan was loading. Select it again.") }
            return try store.perform("import_planning_plan", ["preview_id":previewID])
        }
        let row = CommandField.structure([CommandField("id", "string", "Draft presentation ID."),
            CommandField("title", "string", "Item title."), CommandField("section", "string", "Order-of-service section.")])
        registerBrowser(in: store, choice: choice, previewRow: row)
        store.registerNativeAsyncTool(name: "preview_planning_plan", description: "Fetch the plan's ordered items and prepare a draft preview. Matching locally edited slides stay attached. Previewing leaves the service and outputs untouched.",
                                      inputs: CommandField.structure([typeID, planID]), outputSchema: CommandField.structure([
                                        CommandField("preview_id", "string", "ID for accepting this preview."),
                                        CommandField("title", "string", "Draft service title."), CommandField("items", "array", "Draft service order.", items: row)
                                      ]), readOnly: true) { [self, weak store] args in
            let (connection, session) = try authorized()
            let type = args["service_type_id"] as? String ?? "", planID = args["plan_id"] as? String ?? ""
            guard let serviceType = types[type], let plan = plans[type]?[planID] else { throw StudioError("List the service type's plans before requesting a preview.") }
            let records = try await connection.planItems(serviceType: type, plan: planID)
            try check(session)
            guard let store else { throw StudioError("The service workspace has closed.") }
            let libraryPlanID = PlanningCenterDraft.id(serviceType: type, plan: plan.id)
            let matching = store.scheduledServices.first { $0.id == libraryPlanID }
            let draft = try PlanningCenterDraft.make(serviceType: serviceType, plan: plan, records: records, matching: matching ?? store.service)
            let preview = Preview(id: UUID().uuidString, source: store.service, previousImport: matching, draft: draft)
            previews.append(preview)
            if previews.count > 4, let expired = previews.firstIndex(where: { $0.id != browser.preview?.preview_id }) { previews.remove(at: expired) }
            return ["preview_id": preview.id, "title": draft.title,
                    "items": draft.items.map { ["id": $0.id, "title": $0.title, "section": $0.section] }]
        }
        store.registerNativeTool(name: "import_planning_plan", description: "Add the previewed plan to the service library or update a previous import of the same plan. Select it for editing and preserve live displays.",
                                 inputs: CommandField.structure([CommandField("preview_id", "string", "ID from preview_planning_plan.")]),
                                 outputSchema: PresentationCommands.ack) { [self, weak store] args in
            guard let store, let entry = previews.first(where: { $0.id == args["preview_id"] as? String }) else {
                throw StudioError("Get a new Planning Center preview before importing.")
            }
            guard store.service == entry.source, store.scheduledServices.first(where: { $0.id == entry.draft.id }) == entry.previousImport else {
                throw StudioError("The service changed. Preview the Planning Center plan again to use the latest edits.")
            }
            try store.perform("import_service", ["document": try StudioJSON.dictionary(entry.draft)])
            previews.removeAll { $0.id == entry.id }
            if browser.preview?.preview_id == entry.id {
                browserRevision = UUID()
                browserLoading = false
                browserIssue = nil
                browser = Browser()
            }
            return ["ok": true]
        }
        store.registerNativeTool(name: "disconnect_planning_center", description: "Sign out of Planning Center on this Mac: forget the saved sign-in, end it at Planning Center, and drop pending previews.",
                                 inputs: empty, outputSchema: PresentationCommands.ack) { [self] _ in
            disconnect()
            stageToken(nil)
            PlanningCenterSavedSignIn.forget(revoking: true)
            return ["ok": true]
        }
    }

    /// Fills songs imported from a plan with their words, chords, key and song order. A song already in the library
    /// is copied from there; otherwise its slides are built from Planning Center's lyrics and chord chart. Either way
    /// the plan's song order becomes the arrangement that plays: the order changed for this plan when there is one,
    /// or else the arrangement's own.
    private func registerSongDetails(in store: StudioStore) {
        let unmatchedField = CommandField("unmatched", "array", "Songs with sections in Planning Center's order that match no section of the song, by title with the labels left out, so the order can be checked.", items: ["type": "object"])
        store.registerNativeAsyncTool(name: "fill_planning_songs", description: "Fill the songs of a service imported from Planning Center with their words, chord charts, the plan's key and song order. A song already in the Screens library is copied from there; otherwise slides are made from Planning Center's lyrics and chord chart. The plan's song order becomes an arrangement that is chosen to play: the order changed for this plan when there is one, otherwise the arrangement's saved order. Sections are matched by meaning, so V1, Verse 1 and Verse match, and Chorus x2 plays twice; labels that match no section are listed in unmatched. Songs already filled are left alone unless refresh is set.",
                                      inputs: CommandField.structure([CommandField("refresh", "boolean", "Replace songs that were filled before.", required: false)]),
                                      outputSchema: CommandField.structure([CommandField("filled", "array", "Songs filled.", items: ["type": "string"]),
                                                                            CommandField("skipped", "array", "Songs left as they were, and why.", items: ["type": "object"]),
                                                                            unmatchedField])) { [self] args in
            let (client, _) = try authorized()
            let (serviceType, plan) = try planningService(store)
            var filled: [String] = [], skipped: [JSONRecord] = [], unmatched: [JSONRecord] = []
            for item in store.service.items where item.kind == .song && item.id.hasPrefix("pc-") {
                guard args["refresh"] as? Bool == true || item.slides.count <= 1 else { continue }
                do {
                    let song = try await planningSong(item, client: client, serviceType: serviceType, plan: plan)
                    var replacement: ServiceItem
                    if let saved = store.savedPresentations.first(where: { $0.item.title.localizedCaseInsensitiveCompare(item.title) == .orderedSame && $0.item.slides.count > 1 && $0.item.usedMediaIDs.isEmpty }) {
                        replacement = saved.item.independentCopy()
                    } else {
                        let chart = song.arrangement["chord_chart"] as? String ?? ""
                        let lyrics = song.arrangement["lyrics"] as? String ?? ""
                        var imported = SongTextImport.chordPro(chart.contains("[") ? chart : lyrics, title: item.title)
                        imported.key = (song.arrangement["chord_chart_key"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                        if let author = song.song["author"] as? String, !author.isEmpty { imported.authors = [author] }
                        imported.copyright = song.song["copyright"] as? String
                        imported.ccli = (song.song["ccli_number"] as? NSNumber)?.stringValue ?? song.song["ccli_number"] as? String
                        imported.source = "Planning Center"
                        guard !imported.slides.isEmpty else { skipped.append(["title": item.title, "reason": "Planning Center has no lyrics for it."]); continue }
                        replacement = try StudioJSON.decode(ServiceItem.self, from: imported.item(section: item.section))
                    }
                    replacement.id = item.id
                    replacement.title = item.title
                    replacement.section = item.section
                    if let playingKey = song.playingKey { replacement.playingKey = playingKey }
                    if !song.labels.isEmpty {
                        let result = replacement.applyPlanningSequence(song.labels, name: song.arrangementName)
                        if !result.unmatched.isEmpty { unmatched.append(["title": item.title, "labels": result.unmatched]) }
                    }
                    var fields = try StudioJSON.dictionary(replacement)
                    fields["id"] = item.id
                    try store.perform("replace_presentation", ["item": fields])
                    filled.append(item.title)
                } catch {
                    skipped.append(["title": item.title, "reason": error.localizedDescription])
                }
            }
            return ["filled": filled, "skipped": skipped, "unmatched": unmatched]
        }
        store.registerNativeAsyncTool(name: "arrange_planning_songs", description: "Make Planning Center's song order the arrangement that plays for songs already in a service imported from Planning Center, without changing their slides: the order changed for this plan when there is one, otherwise the arrangement's saved order. Each becomes an arrangement named after Planning Center's arrangement (with \"for this service\" when the plan changed it), replacing one of the same name, and is chosen with save_arrangement, so it can be undone. Sections are matched by meaning, so V1, Verse 1 and Verse match, and Chorus x2 plays twice; labels that match no section are listed in unmatched. The Arrange Planning Center songs button runs this.",
                                      inputs: CommandField.structure([CommandField("item_id", "string", "One song of the service. Omit for every song from Planning Center.", required: false)]),
                                      outputSchema: CommandField.structure([CommandField("arranged", "array", "Songs given Planning Center's order.", items: ["type": "string"]),
                                                                            CommandField("skipped", "array", "Songs left as they were, and why.", items: ["type": "object"]),
                                                                            unmatchedField])) { [self] args in
            let (client, _) = try authorized()
            let (serviceType, plan) = try planningService(store)
            let only = args["item_id"] as? String
            let songs = store.service.items.filter { $0.kind == .song && $0.id.hasPrefix("pc-") && (only == nil || $0.id == only) }
            if let only, songs.isEmpty { throw StudioError("Choose a song of this service that came from Planning Center (\(only) did not).") }
            var arranged: [String] = [], skipped: [JSONRecord] = [], unmatched: [JSONRecord] = []
            for item in songs {
                guard !(item.sections ?? []).isEmpty else { skipped.append(["title": item.title, "reason": "It has no sections yet. Fill it first with fill_planning_songs."]); continue }
                do {
                    let song = try await planningSong(item, client: client, serviceType: serviceType, plan: plan)
                    guard !song.labels.isEmpty else { skipped.append(["title": item.title, "reason": "Planning Center has no song order for it."]); continue }
                    var planned = item
                    let result = planned.applyPlanningSequence(song.labels, name: song.arrangementName)
                    if !result.unmatched.isEmpty { unmatched.append(["title": item.title, "labels": result.unmatched]) }
                    guard result.applied, let chosen = planned.chosenArrangement else {
                        skipped.append(["title": item.title, "reason": "None of Planning Center's sections match the song's sections."]); continue
                    }
                    var save: JSONRecord = ["item_id": item.id, "name": chosen.name, "sections": chosen.sectionIDs, "choose": true]
                    if item.arrangements?.contains(where: { $0.id == chosen.id }) == true { save["arrangement_id"] = chosen.id }
                    _ = try store.perform("save_arrangement", save)
                    arranged.append(item.title)
                } catch {
                    skipped.append(["title": item.title, "reason": error.localizedDescription])
                }
            }
            return ["arranged": arranged, "skipped": skipped, "unmatched": unmatched]
        }
    }

    /// The Planning Center service type and plan of the open service.
    private func planningService(_ store: StudioStore) throws -> (String, String) {
        let service = store.service
        guard service.id.hasPrefix("planning-center/") else { throw StudioError("Open a service imported from Planning Center first.") }
        let parts = service.id.split(separator: "/")
        guard parts.count == 3 else { throw StudioError("This service did not come from Planning Center.") }
        return (String(parts[1]), String(parts[2]))
    }

    /// What Planning Center says about one song of the plan: its song and arrangement records, the key it is played
    /// in, and the song order to play.
    private struct PlanningSong {
        var song: JSONRecord
        var arrangement: JSONRecord
        var playingKey: String?
        var labels: [String]
        var arrangementName: String
    }

    private func planningSong(_ item: ServiceItem, client: PlanningCenterClient, serviceType: String, plan: String) async throws -> PlanningSong {
        let record = item.id.split(separator: "-").last.map(String.init) ?? ""
        let json = try await client.record(path: "/services/v2/service_types/\(serviceType)/plans/\(plan)/items/\(record)", include: "song,arrangement,key")
        let included = json["included"] as? [JSONRecord] ?? []
        let attributes = (json["data"] as? JSONRecord)?["attributes"] as? JSONRecord ?? [:]
        let arrangement = included.first { $0["type"] as? String == "Arrangement" }?["attributes"] as? JSONRecord ?? [:]
        let song = included.first { $0["type"] as? String == "Song" }?["attributes"] as? JSONRecord ?? [:]
        let (labels, customized) = PlanningCenterSequence.labels(item: attributes, arrangement: arrangement)
        let base = (arrangement["name"] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } ?? "Planning Center"
        return PlanningSong(song: song, arrangement: arrangement,
                            playingKey: (attributes["key_name"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                            labels: labels, arrangementName: customized ? "\(base) for this service" : base)
    }

    private func registerSetup(in store: StudioStore) {
        let editFields = [
            CommandField("editing_public_id", "boolean", "Show or close public application ID setup.", required: false),
            CommandField("public_id_draft", "string", "Public application ID being edited.", required: false),
            CommandField("show_personal_token", "boolean", "Expand or collapse the private token form.", required: false)
        ]
        store.registerNativeTool(name: "get_planning_setup_form", description: "Read the public sign-in form state and whether the operator has supplied a personal token for this session.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure(editFields + [
                                    CommandField("token_ready", "boolean", "Operator-entered token fields are ready to submit."),
                                    CommandField("can_sign_in", "boolean", "The browser sign-in button is available."),
                                    CommandField("can_save_setup", "boolean", "The public ID in the setup form is ready to save."),
                                    CommandField("can_connect_token", "boolean", "The private token can be submitted."),
                                    CommandField("working", "boolean", "The Connections progress indicator is active."),
                                    CommandField("callback_url", "string", "Public callback URL shown for configuring the application."),
                                    CommandField("issue", "string", "Feedback shown on the connection setup form.", required: false),
                                    CommandField("connecting_token", "boolean", "An operator-entered token is being verified.")
                                 ]), readOnly: true) { [self] _ in
            var result: JSONRecord = ["editing_public_id": publicClientID.isEmpty || editingSetup, "public_id_draft": draftClientID,
                                      "show_personal_token": showingToken, "token_ready": tokenReady, "connecting_token": connectingToken,
                                      "can_sign_in": canSignIn, "can_save_setup": canSaveSetup, "can_connect_token": canConnectToken,
                                      "working": setupWorking || connectingToken || browserLoading || restoringSignIn, "callback_url": PlanningCenterAuthorization.callback]
            result["issue"] = setupIssue ?? browserIssue
            return result
        }
        store.registerNativeTool(name: "set_planning_setup_form", description: "Change the public fields and disclosures in the Planning Center connection form. Use set_planning_public_client_id to save setup.",
                                 inputs: CommandField.structure(editFields), outputSchema: PresentationCommands.ack) { [self] args in
            guard !connected, !connectingToken else { throw StudioError("The connection form is unavailable.") }
            if args["editing_public_id"] != nil || args["public_id_draft"] != nil {
                guard canSetClientID else { throw StudioError("This public ID cannot be edited.") }
                if let editing = args["editing_public_id"] as? Bool {
                    if editing && !editingSetup { draftClientID = publicClientID }
                    editingSetup = editing
                }
                if let draft = args["public_id_draft"] as? String { draftClientID = draft }
            }
            if let expanded = args["show_personal_token"] as? Bool { showingToken = expanded }
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "connect_planning_personal_token", description: "Connect using credentials the operator has entered into the private token form. Use get_planning_setup_form to check readiness.",
                                      inputs: CommandField.structure([]), outputSchema: PresentationCommands.ack) { [self, weak store] _ in
            guard let store, !connected, !connectingToken, browserSignIn != .requested, browserSignIn != .signingIn,
                  showingToken, let client = pendingTokenClient else { throw StudioError("Open the personal token form and enter the credentials in Screens first.") }
            connectingToken = true
            defer { connectingToken = false }
            _ = try await connect(client, using: store)
            // A personal token replaces the saved browser sign-in, so it doesn't come back next launch.
            PlanningCenterSavedSignIn.forget()
            return ["ok": true]
        }
        store.registerNativeTool(name: "open_planning_account_page", description: "Open the official Planning Center applications or personal tokens page in the operator's browser.",
                                 inputs: CommandField.structure([CommandField("page", "string", "Account page to open.", choices: ["applications", "personal_tokens"])]),
                                 outputSchema: PresentationCommands.ack) { [self, weak store] args in
            guard let store, let name = args["page"] as? String, let page = AccountPage(rawValue: name) else { throw StudioError("Choose a Planning Center account page.") }
            try store.perform("open_workspace_view", ["view": "connections"])
            accountLink = LinkRequest(page: page)
            return ["ok": true]
        }
    }

    private func registerBrowser(in store: StudioStore, choice: JSONRecord, previewRow: JSONRecord) {
        let pages = ["connection", "service_types", "plans", "preview"]
        let page = CommandField("page", "string", "Panel in the Planning Center workspace.", choices: pages)
        let type = CommandField("service_type_id", "string", "ID from the displayed service types.", required: false)
        let plan = CommandField("plan_id", "string", "Plan ID from the displayed list.", required: false)
        let selectedPreview = CommandField.structure([
            CommandField("preview_id", "string", "Use with import_planning_plan."),
            CommandField("title", "string", "Draft service title."), CommandField("items", "array", "Draft service order.", items: previewRow)
        ])
        store.registerNativeTool(name: "get_planning_browser", description: "Read the operator's current Planning Center page, plan choices and selected import preview.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                                    page, type, CommandField("service_types", "array", "Service types on this account.", items: choice),
                                    CommandField("plans", "array", "Current list of plans.", items: choice),
                                    CommandField("has_more", "boolean", "Another page of plans is available."),
                                    CommandField("loading", "boolean", "The import browser is loading its next page."),
                                    CommandField("issue", "string", "Message displayed in the import browser.", required: false),
                                    CommandField("preview", schema: selectedPreview, required: false)
                                 ]), readOnly: true) { [self] _ in
            var result: JSONRecord = ["page": browser.page.rawValue, "service_types": browser.serviceTypes.map(\.fields),
                                      "plans": browser.plans.map(\.fields), "has_more": browser.cursor != nil, "loading": browserLoading]
            result["issue"] = browserIssue
            if let id = browser.selectedType?.id { result["service_type_id"] = id }
            if let preview = browser.preview { result["preview"] = try StudioJSON.dictionary(preview) }
            return result
        }
        store.registerNativeAsyncTool(name: "set_planning_browser", description: "Navigate the operator's Planning Center import pages. Open the connections workspace to show them. Choose plans with a service type ID, preview with a plan ID, or more_plans to append the next page.",
                                      inputs: CommandField.structure([CommandField("page", "string", "Destination page or pagination action.", choices: pages + ["more_plans"]), type, plan]),
                                      outputSchema: PresentationCommands.ack) { [self, weak store] args in
            guard let store else { throw StudioError("The service workspace has closed.") }
            let revision = UUID()
            browserRevision = revision
            browserIssue = nil
            browserLoading = true
            defer { if revision == browserRevision { browserLoading = false } }
            do {
                try await navigateBrowser(args, in: store, revision: revision)
            } catch {
                if revision == browserRevision && !Task.isCancelled { browserIssue = error.localizedDescription }
                throw error
            }
            return ["ok": true]
        }
    }

    private func navigateBrowser(_ args: JSONRecord, in store: StudioStore, revision: UUID) async throws {
        let destination = args["page"] as? String
        if destination != "connection", !connected { throw StudioError("Connect your Planning Center account first.") }
        var next = browser
        switch destination {
        case "connection":
            next = Browser()
        case "service_types":
            let result = try await store.performAsync("list_planning_service_types")
            next = Browser(page: .serviceTypes, serviceTypes: try StudioJSON.decode([PlanningChoice].self, from: result["service_types"] ?? []))
        case "plans", "more_plans":
            let typeID = args["service_type_id"] as? String ?? browser.selectedType?.id ?? ""
            guard let record = types[typeID] else { throw StudioError("Choose a listed service type first.") }
            let isMore = destination == "more_plans"
            var inputs: JSONRecord = ["service_type_id": typeID]
            if isMore {
                guard browser.page == .plans, browser.selectedType?.id == typeID, let cursor = browser.cursor else {
                    throw StudioError("There are no more plans on this page.")
                }
                inputs["cursor"] = cursor
                next.seenCursors.insert(cursor)
            } else if browser.page == .preview && browser.selectedType?.id == typeID {
                next.page = .plans
                next.preview = nil
                break
            } else {
                next.plans = []
                next.seenCursors = []
            }
            let result = try await store.performAsync("list_planning_plans", inputs)
            let rows = try StudioJSON.decode([PlanningChoice].self, from: result["plans"] ?? [])
            var seen = Set(next.plans.map(\.id))
            next.plans += rows.filter { seen.insert($0.id).inserted }
            next.selectedType = PlanningChoice(record)
            next.cursor = (result["next_cursor"] as? String).flatMap { next.seenCursors.contains($0) ? nil : $0 }
            next.preview = nil
            next.page = .plans
        case "preview":
            guard let type = browser.selectedType?.id, let plan = args["plan_id"] as? String else { throw StudioError("Choose a service type and plan first.") }
            let result = try await store.performAsync("preview_planning_plan", ["service_type_id": type, "plan_id": plan])
            next.preview = try StudioJSON.decode(PlanningPreview.self, from: result)
            next.planID = plan
            next.page = .preview
        default: throw StudioError("Choose a Planning Center page.")
        }
        try Task.checkCancellation()
        guard browserRevision == revision else { throw StudioError("The Planning Center page changed while loading.") }
        browser = next
    }

    private var canSetClientID: Bool {
        bundledClientID.isEmpty && !connected && !connectingToken && browserSignIn != .requested && browserSignIn != .signingIn
    }
}
