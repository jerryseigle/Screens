import Foundation

/// One workspace open in the cloud, for a chatbot setting it up while no computer is on. It is a library like the one on
/// a computer, answered by the same `AssistantSession` and split into records by the same `WorkspaceRecords`, so an edit
/// made here is the edit a Mac would have made.
///
/// Screens Cloud keeps the records and passes in what others change. This hands back what to save.
@MainActor
final class CloudStudio {
    private let store: StudioStore
    private let assistant: AssistantSession
    private let noScreens = NoScreens()
    /// The records as this library writes them, to tell what an edit changed.
    private var records: WorkspaceRecords.Records = [:]

    init(name: String, records: WorkspaceRecords.Records) throws {
        store = StudioStore(storageURL: nil)
        store.elsewhereRunner = noScreens
        let base = WorkspaceRecords.empty(named: name, from: store.session)
        try store.applyExternalChange(newLibrary: true) { $0 = records.isEmpty ? base : try WorkspaceRecords.apply(records, to: base) }
        assistant = AssistantSession(store: store, greeted: true)
        ChangesCommands.register(in: store)
        ScriptureLibrary.registerCommands(in: store)
        SongTextImport.register(in: store)
        ActionCatalog.register(in: store, onComputer: false)
        self.records = records
    }

    /// What a workspace nobody has opened yet starts with. A Mac that opens one sends the same.
    func firstChanges() throws -> [JSONRecord] {
        guard records.isEmpty else {
            // How this version of Screens writes what is there. It is saved only when something is edited.
            records = try WorkspaceRecords.make(from: store.session)
            return []
        }
        return try takeChanges()
    }

    private func takeChanges() throws -> [JSONRecord] {
        let fresh = try WorkspaceRecords.make(from: store.session)
        var changes: [JSONRecord] = fresh.filter { records[$0.key] != $0.value }.map { ["key": $0.key, "data": $0.value] }
        changes += records.keys.filter { fresh[$0] == nil && WorkspaceRecords.deletable($0) }.map { ["key": $0, "deleted": true] }
        records = fresh
        return changes
    }

    var tools: [JSONRecord] { store.tools }

    /// Takes in what computers and other people changed. Nil is a record that was removed.
    func take(_ changes: [String: String?]) throws {
        var wanted = try WorkspaceRecords.make(from: store.session)
        for (key, text) in changes { wanted[key] = text }
        guard wanted != records else { return }
        try store.applyExternalChange { $0 = try WorkspaceRecords.apply(wanted, to: $0) }
        records = try WorkspaceRecords.make(from: store.session)
    }

    /// The Bibles a request reads, by ID, so their words can be brought first.
    func bibles(for request: String) -> [String] {
        guard let message = try? JSONSerialization.jsonObject(with: Data(request.utf8)) as? JSONRecord, let params = message["params"] as? JSONRecord else { return [] }
        let arguments = params["arguments"] as? JSONRecord ?? [:]
        let steps = [(params["name"], arguments)] + (arguments["commands"] as? [JSONRecord] ?? []).map { ($0["command"], $0["arguments"] as? JSONRecord ?? [:]) }
        let reading: Set<String> = ["get_scripture_passage", "list_bible_books", "search_scripture", "add_scripture_passage"]
        return Set(steps.filter { reading.contains($0.0 as? String ?? "") }.compactMap { step in
            (step.1["translation"] as? String).flatMap { BibleLibrary.shared.translation($0)?.id } ?? BibleLibrary.shared.inUse(store.showSetup.bible.translation)?.id
        }).filter { !Bibles.isOpen($0) }
    }

    /// Answers one request, with the records it changed and the media it brought.
    func answer(_ request: String, room: Int) throws -> JSONRecord {
        let name = ((try? JSONSerialization.jsonObject(with: Data(request.utf8)) as? JSONRecord)?["params"] as? JSONRecord)?["name"] as? String ?? ""
        guard store.hasCommand(name) else { return ["unknown": true] }
        let before = store.session, history = store.changeHistory, undone = store.undoneChanges, undoSteps = store.changeHistory.count, newestStep = store.changeHistory.first
        var answer = try now { [assistant] in await assistant.response(to: Data(request.utf8)) }.map { String(decoding: $0, as: UTF8.self) } ?? ""
        let after = store.session
        guard after != before else { return ["answer": answer] }
        var media: [JSONRecord] = []
        do {
            let displays = Set(before.outputs.map(\.id)).intersection(after.outputs.map(\.id))
            if Self.live(after, on: displays) != Self.live(before, on: displays) {
                store.updateLive { $0.takeLive(from: before) }
                throw NoScreens.problem
            }
            if try Self.computerOnly(after) != Self.computerOnly(before) {
                throw StudioError("That belongs to one computer's own equipment. Set it for that computer with set_up_computer, giving the computer_id, this command and its arguments. "
                                  + (ComputerSetups.known.isEmpty ? "No computer has signed in to this organization yet." : "The computers are " + ComputerSetups.known.map { "\($0.name) (\($0.id))" }.joined(separator: ", ") + "."))
            }
            // Files go to storage, and the library here keeps only what it knows about them.
            if request.contains("\"data\"") { media = try takeMedia(room: room) }
            let old = records
            let changes = try takeChanges()
            var result: JSONRecord = ["answer": answer, "changes": changes, "media": media]
            let steps = store.changeHistory
            if steps.count < undoSteps {
                result["undone"] = undoSteps - steps.count
            } else if !changes.isEmpty {
                var step: JSONRecord = ["before": Dictionary(uniqueKeysWithValues: changes.compactMap { $0["key"] as? String }.map { ($0, old[$0] ?? NSNull() as Any) })]
                if let newest = steps.first, newest != newestStep { step.merge(Self.describe(newest)) { $1 } }
                result["step"] = step
            }
            return result
        } catch {
            store.updateLive { $0 = before }
            // What was refused never happened, so it is no step to undo.
            store.restoreHistory(history.reversed(), undone: undone.reversed())
            answer = try Self.refusal(of: request, error.localizedDescription)
            return ["answer": answer]
        }
    }

    // MARK: Undo

    private static func describe(_ step: DraftCheckpoint) -> JSONRecord {
        var record: JSONRecord = ["undo": true, "service": step.changesService, "themes": step.changesThemes, "show": step.changesShow]
        record["summary"] = step.summary
        record["source"] = step.source
        record["date"] = step.date?.timeIntervalSinceReferenceDate
        return record
    }

    /// Puts back the Undo list from before the cloud closed this workspace. Each step, newest first, has the records it
    /// changed as they were before it, so walking back through them gives the library each step returns to.
    func restoreHistory(_ steps: [JSONRecord]) throws {
        var session = store.session, records = records, history: [DraftCheckpoint] = []
        for step in steps {
            for (key, value) in step["before"] as? JSONRecord ?? [:] { records[key] = value as? String }
            session = try WorkspaceRecords.apply(records, to: session)
            session.repairSelection()
            guard step["undo"] as? Bool == true else { continue }
            var checkpoint = DraftCheckpoint(session, serviceChanged: step["service"] as? Bool == true, themesChanged: step["themes"] as? Bool == true,
                                             showChanged: step["show"] as? Bool == true)
            checkpoint.summary = step["summary"] as? String
            checkpoint.source = step["source"] as? String
            checkpoint.date = (step["date"] as? NSNumber).map { Date(timeIntervalSinceReferenceDate: $0.doubleValue) }
            history.append(checkpoint)
        }
        store.restoreHistory(history.reversed())
    }

    /// Runs work that never really waits, because everything here is on hand.
    private func now<T>(_ work: @escaping @MainActor () async -> T) throws -> T {
        var result: T?
        Task.immediate { @MainActor in result = await work() }
        guard let result else { throw StudioError("That takes a computer with Screens open.") }
        return result
    }

    private func takeMedia(room: Int) throws -> [JSONRecord] {
        let fresh = try WorkspaceRecords.mediaAssets(in: store.session).filter { !$0.data.isEmpty }
        guard !fresh.isEmpty else { return [] }
        guard fresh.reduce(0, { $0 + $1.data.count }) <= room else {
            throw StudioError("Your cloud storage is full. Delete media you don't need, or get more storage on the website.")
        }
        var problem: Error?
        store.updateLive { session in
            do {
                try session.changeMediaCopies { media in
                    guard !(media["data"] as? String ?? "").isEmpty else { return false }
                    media["data"] = ""
                    media["cloudMissing"] = true
                    return true
                }
            } catch { problem = error }
        }
        if let problem { throw problem }
        return fresh.filter(\.syncsToCloud).map { ["id": $0.id, "name": $0.name, "mime_type": $0.mimeType, "data": $0.data.base64EncodedString()] }
    }

    /// What is on the displays. Adding or removing one is setup.
    private static func live(_ session: StudioSession, on displays: Set<String>) -> ElsewhereShow {
        var show = session.elsewhereShow(advances: [], withMedia: false)
        show.outputs = show.outputs.filter { displays.contains($0.id) }.sorted { $0.id < $1.id }
        // Choosing a Look sets the displays up; it shows nothing by itself.
        show.activeLookID = nil
        return show
    }

    /// The settings each computer has of its own, which set_up_computer changes by computer. Its music is among them, and does go with it.
    private static func computerOnly(_ session: StudioSession) throws -> String {
        var show = session.showSetup
        show.audio.tracks = []
        return try WorkspaceRecords.canonical(WorkspaceRecords.object(show).filter { WorkspaceRecords.computerShowFields.contains($0.key) && $0.key != "computers" })
    }

    private static func refusal(of request: String, _ words: String) throws -> String {
        let message = try JSONSerialization.jsonObject(with: Data(request.utf8)) as? JSONRecord ?? [:]
        var result: JSONRecord = ["isError": true, "content": [["type": "text", "text": words]]]
        if ((message["params"] as? JSONRecord)?["_meta"] as? JSONRecord)?["io.modelcontextprotocol/protocolVersion"] != nil { result["resultType"] = "complete" }
        let answer: JSONRecord = ["jsonrpc": "2.0", "id": message["id"] ?? NSNull(), "result": result]
        return String(decoding: try JSONSerialization.data(withJSONObject: answer), as: UTF8.self)
    }
}

/// Stands where another Mac would be: the commands that run a service come here, and there is nothing to run it on.
@MainActor
final class NoScreens: ElsewhereRunner {
    nonisolated static let problem = StudioError("No computer is on, so nothing can go on a screen. Everything can still be set up. Open Screens on a computer to run the service.")
    /// They only set up what the workspace keeps.
    private static let setup: Set<String> = ["apply_look_preset", "update_audio_input"]

    func handles(_ name: String, _ args: JSONRecord) -> Bool { ElsewhereCommands.names.contains(name) && !Self.setup.contains(name) }
    func send(_ name: String, _ args: JSONRecord) throws { throw Self.problem }
    func run(_ name: String, _ args: JSONRecord) async throws -> JSONRecord { throw Self.problem }
}
