import Foundation

/// A named library: its own services, presentations, themes, Looks, show setup, music and displays. It is kept on this
/// computer only, or in the cloud where every signed-in computer can open it.
struct Workspace: Identifiable, Codable, Equatable {
    /// This computer's own library. It can't be renamed, deleted or kept in the cloud.
    static let thisMacID = "this_mac"
    static let thisMac = Workspace(id: thisMacID, name: "This Mac")

    var id: String
    var name: String
    /// The church whose cloud keeps it. Nil for one kept only on this computer.
    var church: String?
    /// The space its media takes in the cloud, and when anyone last changed it.
    var byteCount: Int64 = 0
    var changedAt: Date?
    /// Edits made here that hadn't reached the cloud when it was last open. They go out the next time it opens.
    var unsent = 0

    var isCloud: Bool { church != nil }
}

/// The workspaces this computer knows and the one that is open. The open one is the library file itself; each of the
/// others is kept whole in its own file beside it, so switching never loses anything, with or without the internet.
@MainActor
final class Workspaces: ObservableObject {
    static let shared = Workspaces()

    private struct Saved: Codable {
        var openID = Workspace.thisMacID
        var workspaces: [Workspace] = []
        /// Set while a workspace is being put into the library. If Screens stops partway, the next launch finishes the
        /// switch, so one workspace's contents are never taken for another's.
        var openingID: String?
    }

    @Published private var saved = Saved()
    /// The workspace being opened now.
    @Published private(set) var opening: String?
    private weak var store: StudioStore?
    private var account: CloudAccount { .shared }
    private var sync: WorkspaceSync { .shared }

    /// Each library file has its own workspaces, so opening another library never mixes two sets.
    static var folder: URL { folder(for: StudioStore.defaultStorageURL) }
    static func folder(for library: URL) -> URL {
        library.deletingLastPathComponent().appendingPathComponent(library.deletingPathExtension().lastPathComponent + " Workspaces", isDirectory: true)
    }
    static func file(_ id: String, _ part: String) -> URL { folder.appendingPathComponent("\(id).\(part).json") }
    private static var listFile: URL { folder.appendingPathComponent("workspaces.json") }

    // MARK: What there is

    var openID: String { saved.openID }
    var open: Workspace { find(saved.openID) ?? .thisMac }

    /// This Mac first, then the rest by name. Cloud workspaces show only while this Mac is signed in to their
    /// organization; their copies stay out of sight otherwise, except the open one.
    var all: [Workspace] {
        [.thisMac] + saved.workspaces.filter { $0.church == nil || $0.church == account.church || $0.id == openID }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func find(_ id: String) -> Workspace? { id == Workspace.thisMacID ? .thisMac : saved.workspaces.first { $0.id == id } }

    /// Its contents are on this computer, so it opens without the internet.
    func isHere(_ workspace: Workspace) -> Bool {
        workspace.id == Workspace.thisMacID || workspace.id == openID || FileManager.default.fileExists(atPath: Self.file(workspace.id, "library").path)
    }

    /// Whether another workspace kept on this computer mentions a media file, so its downloaded copy has to stay.
    func keptWorkspacesUse(_ mediaID: String) -> Bool {
        ([.thisMac] + saved.workspaces).contains { workspace in
            workspace.id != openID && (try? Data(contentsOf: Self.file(workspace.id, "library"), options: .mappedIfSafe))?.range(of: Data(mediaID.utf8)) != nil
        }
    }

    private func require(_ id: String) throws -> Workspace {
        guard let workspace = all.first(where: { $0.id == id }) else { throw StudioError("Choose a workspace from list_workspaces.") }
        return workspace
    }

    private func edit(_ id: String, _ change: (inout Workspace) -> Void) {
        guard let index = saved.workspaces.firstIndex(where: { $0.id == id }) else { return }
        change(&saved.workspaces[index])
    }

    private func save() throws {
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(saved).write(to: Self.listFile, options: .atomic)
    }

    func start(store: StudioStore) {
        self.store = store
        if let data = try? Data(contentsOf: Self.listFile), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            self.saved = saved
        }
        if let unfinished = saved.openingID {
            do { try show(unfinished) } catch { account.report(error, title: "Couldn't open the workspace") }
        }
    }

    // MARK: Opening

    /// Opens another workspace. Edits to the open one go out first, and what is live on each display stays live.
    func open(_ id: String) async throws {
        guard let store else { return }
        let target = try require(id)
        guard id != openID else { return }
        guard opening == nil else { throw StudioError("Another workspace is opening. Wait for it to finish.") }
        opening = id
        defer { opening = nil }
        if target.isCloud, !isHere(target) { try await download(target) }
        await sync.finish()
        // Nothing waits from here on, so no edit can land between keeping one workspace and showing the other.
        let current = store.session.persisted()
        try write(current, openID)
        if open.isCloud, let records = try? WorkspaceRecords.make(from: current) {
            let unsent = sync.unsentCount(in: records)
            edit(openID) { $0.unsent = unsent }
        }
        sync.close()
        do { try show(id) } catch {
            sync.open(open)
            throw error
        }
        sync.open(open)
    }

    /// Puts a workspace's saved contents into the library.
    private func show(_ id: String) throws {
        guard let store else { return }
        let contents = Self.file(id, "library")
        let next: StudioSession
        if let data = try? Data(contentsOf: contents) {
            next = try JSONDecoder().decode(StudioSession.self, from: data)
        } else if id == Workspace.thisMacID {
            next = Self.empty(named: "Sunday Service", from: store.session)
        } else {
            throw StudioError("This Mac's copy of the workspace is missing.")
        }
        saved.openingID = id
        try save()
        do { try store.applyExternalChange(newLibrary: true) { Self.replace(&$0, with: next) } } catch {
            saved.openingID = nil
            try? save()
            throw error
        }
        saved.openID = id
        saved.openingID = nil
        try save()
        try? FileManager.default.removeItem(at: contents)
    }

    private func write(_ session: StudioSession, _ id: String) throws {
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(session.persisted()).write(to: Self.file(id, "library"), options: .atomic)
    }

    /// Takes another workspace's contents. Displays keep what they are showing, and everything that belongs to this
    /// computer, such as its sound devices, inputs and folders, stays as it is.
    static func replace(_ session: inout StudioSession, with next: StudioSession) {
        let here = session.showSetup
        var show = next.showSetup
        let tracks = show.audio.tracks
        show.audio = here.audio
        show.audio.tracks = tracks
        show.inputs = here.inputs
        show.control = here.control
        show.proPresenter = here.proPresenter
        show.band = here.band
        show.backups = here.backups
        show.library = here.library
        show.mediaFolders = here.mediaFolders
        show.outputSettings.merge(here.outputSettings) { _, here in here }
        let outputs = session.outputs
        var result = next
        result.show = show
        result.showLive = session.showLive
        result.servicePlayback = session.servicePlayback
        result.outputs = next.outputs.map { output in
            var output = output
            if let live = outputs.first(where: { $0.id == output.id }) {
                output.live = live.live
                output.channels = live.channels
                output.announcementPlayback = live.announcementPlayback
            }
            return output
        }
        session = result
    }

    /// A workspace with one blank service, and this computer's displays, Looks and themes to start from.
    static func empty(named title: String, from session: StudioSession) -> StudioSession {
        var empty = session.persisted()
        empty.service = ServicePlan(scheduledDate: nil, title: title, items: [])
        empty.archivedServices = nil
        empty.savedPresentations = nil
        empty.showSetup.audio.tracks = []
        empty.showSetup.musicPlaylists = []
        empty.repairSelection()
        return empty
    }

    /// Fetches all of a cloud workspace and keeps it here, ready to open.
    private func download(_ workspace: Workspace) async throws {
        guard let store else { return }
        let (records, cache) = try await sync.download(workspace.id)
        let base = Self.empty(named: workspace.name, from: store.session)
        let contents = records.isEmpty ? base : try WorkspaceRecords.apply(records, to: base)
        try write(contents, workspace.id)
        try sync.save(cache, for: workspace.id)
    }

    // MARK: Making and changing

    /// Makes an empty workspace and opens it: one blank service, with this computer's displays, Looks and themes to start from.
    func create(name: String, inCloud: Bool) async throws -> Workspace {
        guard let store else { throw CloudError.unreachable }
        return try await make(name: name, inCloud: inCloud, contents: Self.empty(named: name.trimmingCharacters(in: .whitespacesAndNewlines), from: store.session))
    }

    /// Makes a copy of any workspace, with all its services, presentations, themes, Looks, show setup and music, and
    /// opens it. The original stays as it is. A cloud workspace that isn't on this computer downloads first.
    func duplicate(_ id: String, name: String, inCloud: Bool) async throws -> Workspace {
        guard let store else { throw CloudError.unreachable }
        let source = try require(id)
        let contents: StudioSession
        if id == openID {
            contents = store.session.persisted()
        } else {
            if source.isCloud, !isHere(source) { try await download(source) }
            if let data = try? Data(contentsOf: Self.file(id, "library")) {
                contents = try JSONDecoder().decode(StudioSession.self, from: data)
            } else if id == Workspace.thisMacID {
                contents = Self.empty(named: "Sunday Service", from: store.session)
            } else {
                throw StudioError("This Mac's copy of \(source.name) is missing. Open it once, then duplicate it.")
            }
        }
        return try await make(name: name, inCloud: inCloud, contents: contents)
    }

    private func make(name: String, inCloud: Bool, contents: StudioSession) async throws -> Workspace {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        try StudioValidation.name(name, "Workspace name")
        try requireFree(name)
        let workspace = inCloud ? try await createInCloud(name) : Workspace(id: UUID().uuidString.lowercased(), name: name)
        try write(contents, workspace.id)
        if inCloud { try sync.save(.init(), for: workspace.id) }
        saved.workspaces.append(workspace)
        try save()
        try await open(workspace.id)
        return workspace
    }

    /// A name for a copy that no workspace has yet: "Sunday copy", then "Sunday copy 2".
    func copyName(of id: String) -> String {
        let base = (find(id)?.name ?? "Workspace") + " copy"
        var name = base, number = 2
        while all.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) { name = "\(base) \(number)"; number += 1 }
        return name
    }

    private func createInCloud(_ name: String) async throws -> Workspace {
        guard let church = account.church else { throw StudioError("Sign in to Screens Cloud first, or keep the workspace on this Mac.") }
        let result = try await account.call("POST", "workspaces", body: ["name": name]) as? JSONRecord
        guard let id = result?["id"] as? String else { throw CloudError.unreachable }
        return Workspace(id: id, name: name, church: church, changedAt: Date())
    }

    private func requireFree(_ name: String, except id: String? = nil) throws {
        guard !all.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            throw StudioError("There's already a workspace named \(name). Use another name.")
        }
    }

    /// Puts a workspace kept on this computer in the cloud, for every signed-in computer. It opens here if it isn't open.
    func keepInCloud(_ id: String) async throws {
        let workspace = try require(id)
        guard id != Workspace.thisMacID else { throw StudioError("This Mac stays on this computer. Make a new workspace in the cloud as a copy of it instead.") }
        guard !workspace.isCloud else { return }
        guard account.isSignedIn else { throw CloudError.signedOut }
        try await open(id)
        let cloud = try await createInCloud(workspace.name)
        guard openID == id else { throw StudioError("Another workspace was opened. Try again.") }
        saved.workspaces.removeAll { $0.id == id }
        saved.workspaces.append(cloud)
        saved.openID = cloud.id
        try save()
        removeFiles(id)
        try sync.save(.init(), for: cloud.id)
        sync.open(cloud)
    }

    func rename(_ id: String, _ name: String) async throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        try StudioValidation.name(name, "Workspace name")
        let workspace = try require(id)
        guard id != Workspace.thisMacID else { throw StudioError("This Mac keeps its name.") }
        try requireFree(name, except: id)
        if workspace.isCloud { _ = try await account.call("PATCH", "workspaces/\(id)", body: ["name": name]) }
        edit(id) { $0.name = name }
        try save()
    }

    /// Removes a cloud workspace's copy from this computer. It stays in the cloud and downloads again when opened.
    func removeFromThisMac(_ id: String, discardingUnsent: Bool) async throws {
        let workspace = try require(id)
        guard workspace.isCloud else { throw StudioError("This workspace is only on this Mac. Delete it with delete_workspace.") }
        if id == openID { try await open(Workspace.thisMacID) }
        let unsent = find(id)?.unsent ?? 0
        guard discardingUnsent || unsent == 0 else { throw StudioError("\(workspace.name) has \(unsent) changes that aren't in the cloud yet. Open it while online to send them first.") }
        removeFiles(id)
        edit(id) { $0.unsent = 0 }
        try save()
    }

    /// Deletes a workspace: for everyone when it is in the cloud, or from this computer when it is only here.
    func delete(_ id: String) async throws {
        let workspace = try require(id)
        guard id != Workspace.thisMacID else { throw StudioError("This Mac can't be deleted.") }
        if workspace.isCloud {
            guard account.isOwner else { throw StudioError("Only an owner can delete a workspace for everyone. You can remove it from this Mac.") }
            guard account.isSignedIn else { throw CloudError.signedOut }
        }
        if id == openID { try await open(Workspace.thisMacID) }
        if workspace.isCloud { _ = try await account.call("DELETE", "workspaces/\(id)") }
        saved.workspaces.removeAll { $0.id == id }
        try save()
        removeFiles(id)
    }

    private func removeFiles(_ id: String) {
        for part in ["library", "sync", "media"] { try? FileManager.default.removeItem(at: Self.file(id, part)) }
    }

    // MARK: Keeping up with the cloud

    /// Reads the church's workspaces. One deleted elsewhere leaves the list, unless it is open here or holds edits
    /// nobody else has. Then it stays, on this computer only.
    func refresh() async throws {
        guard let church = account.church else { return }
        let rows = try await account.call("GET", "workspaces") as? [JSONRecord] ?? []
        guard account.church == church else { return }
        var known: Set<String> = []
        for row in rows {
            guard let id = row["id"] as? String, let name = row["name"] as? String else { continue }
            known.insert(id)
            if find(id) == nil { saved.workspaces.append(Workspace(id: id, name: name, church: church)) }
            edit(id) {
                $0.name = name
                $0.byteCount = (row["byte_count"] as? NSNumber)?.int64Value ?? 0
                $0.changedAt = ISO8601DateFormatter.withFractions.date(from: row["changed_at"] as? String ?? "")
            }
        }
        for gone in saved.workspaces where gone.church == church && !known.contains(gone.id) && gone.id != opening {
            if gone.id == openID || gone.unsent > 0 {
                edit(gone.id) { $0.church = nil; $0.unsent = 0 }
                for part in ["sync", "media"] { try? FileManager.default.removeItem(at: Self.file(gone.id, part)) }
                if gone.id == openID { sync.open(open) }
                account.report(StudioError("Someone deleted it from the cloud. This Mac keeps its own copy, which no longer syncs."), title: "\(gone.name) was deleted")
            } else {
                saved.workspaces.removeAll { $0.id == gone.id }
                removeFiles(gone.id)
            }
        }
        try save()
    }

    /// After signing in: a workspace of another church closes, then this church's workspaces appear.
    func signedIn() async throws {
        if open.isCloud, open.church != account.church { try await open(Workspace.thisMacID) }
        try await refresh()
        sync.open(open)
    }

    /// Before signing out: the last edits go out and This Mac opens.
    func leaveCloud() async throws {
        if open.isCloud { try await open(Workspace.thisMacID) }
    }

    func record(_ workspace: Workspace) -> JSONRecord {
        var record: JSONRecord = ["workspace_id": workspace.id, "name": workspace.name, "open": workspace.id == openID, "in_cloud": workspace.isCloud,
                                  "on_this_computer": isHere(workspace), "unsent_changes": workspace.id == openID ? sync.pendingCount : workspace.unsent]
        if workspace.isCloud {
            record["byte_count"] = workspace.byteCount
            record["changed_at"] = workspace.changedAt.map { ISO8601DateFormatter().string(from: $0) }
        }
        return record
    }
}
