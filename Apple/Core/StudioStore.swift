import Foundation
import Combine

private struct ServiceCheckpoint: Equatable {
    let service: ServicePlan
    let archivedServices: [ServicePlan]?
    let savedPresentations: [LibraryPresentation]?
    let selectedItemID: String?
    let selectedSlideID: String?

    init(_ session: StudioSession) {
        service = session.service
        archivedServices = session.archivedServices
        savedPresentations = session.savedPresentations
        selectedItemID = session.selectedItemID
        selectedSlideID = session.selectedSlideID
    }
}

private struct ThemeCheckpoint: Equatable {
    let layouts: [PresentationTheme]?
    let galleries: [PresentationThemeGallery]?
    let galleryID: String?
    let layoutID: String?
    let elementID: String?

    init(_ session: StudioSession) {
        layouts = session.presentationThemeLibrary
        galleries = session.themeGalleryLibrary
        galleryID = session.selectedThemeGalleryID
        layoutID = session.selectedThemeID
        elementID = session.selectedThemeElementID
    }
}

/// Only the library that was edited participates in undo. A theme edit must never rewind
/// which service the operator has since opened or the content sent to an output.
struct DraftCheckpoint: Equatable {
    private let service: ServiceCheckpoint?
    private let themes: ThemeCheckpoint?
    /// Timers, macros, messages and the other show settings, when the edit changed them.
    private let show: ShowSetup?
    /// A short description of the edit, for the Changes list.
    var summary: String?
    var source: String?
    var date: Date?

    init(_ session: StudioSession, serviceChanged: Bool, themesChanged: Bool, showChanged: Bool = false) {
        service = serviceChanged ? ServiceCheckpoint(session) : nil
        themes = themesChanged ? ThemeCheckpoint(session) : nil
        show = showChanged ? session.showSetup : nil
    }

    var changesService: Bool { service != nil }
    var changesThemes: Bool { themes != nil }
    var changesShow: Bool { show != nil }

    func blockedReason(in session: StudioSession) -> String? {
        guard let themes else { return nil }
        let restoredIDs = Set((themes.layouts ?? PresentationTheme.starters).map(\.id))
        if let used = session.availablePresentationThemes.first(where: { !restoredIDs.contains($0.id) && session.usesPresentationTheme($0.id) }) {
            return "“\(used.name)” is assigned to a display or saved Look. Choose another theme there before removing it."
        }
        return nil
    }

    func restore(in session: inout StudioSession) throws -> DraftCheckpoint {
        if let reason = blockedReason(in: session) { throw StudioError(reason) }
        var inverse = DraftCheckpoint(session, serviceChanged: service != nil, themesChanged: themes != nil, showChanged: show != nil)
        inverse.summary = summary
        inverse.source = source
        inverse.date = date
        if let show { session.show = show }
        if let service {
            session.service = service.service
            session.archivedServices = service.archivedServices
            session.savedPresentations = service.savedPresentations
            session.selectedItemID = service.selectedItemID
            session.selectedSlideID = service.selectedSlideID
            session.repairSelection()
        }
        if let themes {
            session.presentationThemeLibrary = themes.layouts
            session.themeGalleryLibrary = themes.galleries
            session.selectedThemeGalleryID = themes.galleryID
            session.selectedThemeID = themes.layoutID
            session.selectedThemeElementID = themes.elementID
        }
        return inverse
    }
}

struct CommandState {
    var session: StudioSession
    var undo: [DraftCheckpoint] = []
    var redo: [DraftCheckpoint] = []

    var canUndo: Bool { undo.last.map { $0.blockedReason(in: session) == nil } ?? false }
    var canRedo: Bool { redo.last.map { $0.blockedReason(in: session) == nil } ?? false }
}

/// Keeps native actions and MCP calls on the same serial executor.
@MainActor
final class StudioStore: ObservableObject {
    @Published private var state: CommandState {
        willSet {
            if state.session.outputs != newValue.session.outputs || state.session.presentationThemeLibrary != newValue.session.presentationThemeLibrary {
                ownOutputs = newValue.session.outputs.map(newValue.session.effectiveOutput)
            }
        }
        didSet {
            if state.session.outputs != oldValue.session.outputs || state.session.service != oldValue.session.service {
                slideTimers.synchronize(with: state.session.slideTimerPlans()) { [weak self] key in
                    self?.advanceTimedSlide(key)
                }
            }
            // Edits made here show at once in what the other Mac has live.
            if let elsewhere { showElsewhere(elsewhere.show, preparing: elsewhere.preparing) }
        }
    }
    private let slideTimers = SlideTimers()
    /// When each timed slide will advance on its own, on the Mac being run.
    var slideAdvanceDeadlines: [(outputIDs: [String], slideID: String, date: Date)] {
        elsewhere?.show.advances.map { ($0.outputIDs, $0.slideID, $0.date) } ?? ownSlideAdvanceDeadlines
    }
    var ownSlideAdvanceDeadlines: [(outputIDs: [String], slideID: String, date: Date)] {
        let plans = state.session.slideTimerPlans()
        return slideTimers.deadlines.compactMap { key, date in
            guard let plan = plans[key], state.session.service.items.indices.contains(plan.itemIndex),
                  state.session.service.items[plan.itemIndex].slides.indices.contains(plan.nextIndex) else { return nil }
            let ids = plan.outputs.compactMap { state.session.outputs.indices.contains($0) ? state.session.outputs[$0].id : nil }
            return (ids, state.session.service.items[plan.itemIndex].slides[plan.nextIndex].id, date)
        }
    }

    private func advanceTimedSlide(_ key: SlideTimerKey) {
        // Recheck ownership at the deadline. A cleared or manually replaced output cannot be revived.
        guard let plan = state.session.slideTimerPlans()[key] else { return }
        var next = state
        next.session.advanceTimer(key, plan: plan)
        state = next
    }
    // Broadcast and screen draws read the same styled snapshots for every frame of a take.
    /// This Mac's displays, whichever Mac the operator is running. Physical screens, broadcasts and automation use these.
    private(set) var ownOutputs: [StudioOutput]
    /// The displays the operator sees and runs: this Mac's, or another Mac's while running it.
    /// Displays in this workspace that belong to a Mac other than the chosen one are left out.
    var outputs: [StudioOutput] {
        let all = elsewhere?.outputs ?? ownOutputs
        guard !hiddenOutputIDs.isEmpty else { return all }
        return all.filter { !hiddenOutputIDs.contains($0.id) }.map { output in
            guard output.id == standInOutputID else { return output }
            var preview = output
            preview.name = "Preview"
            return preview
        }
    }
    @Published private var hiddenOutputIDs: Set<String> = []
    /// The display that stands in as a preview on a Mac that has none of its own.
    private(set) var standInOutputID: String?

    func show(hiding hidden: Set<String>, standIn: String?) {
        standInOutputID = standIn
        if hidden != hiddenOutputIDs { hiddenOutputIDs = hidden }
    }

    // MARK: Running another Mac

    /// Another Mac's live state, while the operator runs it from here. This Mac's own displays carry on as they are.
    private struct Elsewhere {
        var show: ElsewhereShow
        /// That Mac is off, so this is a preview of its displays.
        var preparing: Bool
        var session: StudioSession
        var outputs: [StudioOutput]
    }
    @Published private var elsewhere: Elsewhere?
    weak var elsewhereRunner: ElsewhereRunner?

    func showElsewhere(_ show: ElsewhereShow?, preparing: Bool = false) {
        guard let show else { elsewhere = nil; return }
        var session = show.shown(in: state.session)
        if preparing { session.activeLookPresetID = state.session.activeLookPresetID }
        elsewhere = Elsewhere(show: show, preparing: preparing, session: session, outputs: session.outputs.map(session.effectiveOutput))
    }

    /// The library with the live state the operator sees: this Mac's, or the other Mac's while running it.
    var shownSession: StudioSession { elsewhere?.session ?? state.session }

    var showsElsewhere: Bool { elsewhere != nil }

    // Views that draw a physical screen, NDI, SDI or the broadcast always read this Mac. The operator's previews read
    // the Mac being run.
    func outputs(here: Bool) -> [StudioOutput] { here ? ownOutputs : outputs }
    func session(here: Bool) -> StudioSession { here ? state.session : shownSession }
    func showLive(here: Bool) -> ShowLive { session(here: here).live }
    func advances(here: Bool) -> [(outputIDs: [String], slideID: String, date: Date)] { here ? ownSlideAdvanceDeadlines : slideAdvanceDeadlines }

    /// Counts edits to what syncs, so a command for another Mac can wait until the edits it depends on have gone out.
    private(set) var editsMade = 0

    /// The Mac a command goes to, when that isn't this one.
    private func runner(for name: String, _ args: JSONRecord) -> ElsewhereRunner? {
        guard !ThisMac.only, let elsewhereRunner, elsewhereRunner.handles(name, args) else { return nil }
        return elsewhereRunner
    }
    /// The Mac a new display belongs to, in a workspace shared with other Macs.
    var newDisplayComputer: (() -> String?)?
    let recoveryMessage: String?
    private let storageURL: URL?
    private let writeBlocked: Bool
    private enum NativeHandler {
        case immediate((JSONRecord) throws -> JSONRecord)
        case asynchronous((JSONRecord) async throws -> JSONRecord)
    }
    private struct NativeTool {
        var metadata: JSONRecord
        var inputs: JSONRecord
        var handler: NativeHandler
    }
    private var nativeTools: [String: NativeTool] = [:]

    /// A library file the operator opened instead of the standard one.
    static let sessionPathKey = "studio.library.session_path"

    static var defaultStorageURL: URL {
        if let custom = UserDefaults.standard.string(forKey: sessionPathKey), !custom.isEmpty { return URL(fileURLWithPath: custom) }
        return BundleMigration.libraryFolder(in: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
            .appendingPathComponent("session-v1.json")
    }

    convenience init() { self.init(storageURL: Self.defaultStorageURL) }

    /// A nil URL creates an isolated session for previews and tests.
    init(storageURL: URL?) {
        self.storageURL = storageURL
        var session = StudioSession.sample
        var recovery: String?
        var blocked = false
        if let url = storageURL, FileManager.default.fileExists(atPath: url.path) {
            do {
                let loaded = try JSONDecoder().decode(StudioSession.self, from: Data(contentsOf: url))
                try loaded.service.validate()
                try loaded.validateServiceLibrary()
                try loaded.validateDisplayLooks()
                try loaded.validatePresentationThemes()
                var ids = Set<String>()
                guard !loaded.outputs.isEmpty, loaded.outputs.allSatisfy({
                    !$0.id.isEmpty && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && ids.insert($0.id).inserted
                }) else { throw StudioError("The saved display setup is invalid.") }
                session = loaded.persisted()
                session.repairSelection()
            } catch {
                // Preserve the unreadable file before allowing an edit to replace the autosave.
                let backup = url.deletingLastPathComponent().appendingPathComponent("recovery-\(UUID().uuidString).json")
                do {
                    try FileManager.default.copyItem(at: url, to: backup)
                    recovery = "The saved service could not be opened. A recovery copy is in \(backup.path)."
                } catch {
                    blocked = true
                    recovery = "Screens could not read or back up the saved service at \(url.path)."
                }
            }
        }
        recoveryMessage = recovery
        writeBlocked = blocked
        ownOutputs = session.outputs.map(session.effectiveOutput)
        state = CommandState(session: session)
    }

    func markPlayingAudio(_ clip: String?, outputID: String) throws {
        try markPlayingAudio(clip, outputIDs: [outputID])
    }

    func markPlayingAudio(_ clip: String?, outputIDs: [String]) throws {
        var next = state
        let indices = try outputIDs.map(next.session.outputIndex)
        for index in indices {
            var channels = next.session.outputs[index].channels ?? OutputChannels()
            channels.audio = clip
            next.session.outputs[index].channels = channels
        }
        state = next
    }

    var service: ServicePlan { state.session.service }
    var presentationThemes: [PresentationTheme] { state.session.availablePresentationThemes }
    /// The galleries of slide themes the operator browses. Stage layouts have their own designer, so they are left out.
    var presentationThemeGalleries: [PresentationThemeGallery] { state.session.availableThemeGalleries.filter { $0.id != ShowGalleries.stage.id } }
    var selectedThemeGalleryID: String? { state.session.selectedThemeGalleryID }
    var editedThemeGalleryID: String? { state.session.editedThemeGalleryID }
    var recentPresentationThemes: [PresentationTheme] { state.session.recentPresentationThemes }
    var appliesThemeMediaActions: Bool { state.session.appliesThemeMediaActions ?? true }
    var copiedObjectStyle: SlideObject? { state.session.copiedObjectStyle }
    func usesPresentationTheme(_ id: String) -> Bool { state.session.usesPresentationTheme(id) }
    func assignedPresentationTheme(in galleryID: String) -> PresentationTheme? { state.session.assignedPresentationTheme(in: galleryID) }
    func presentationThemes(in galleryID: String) -> [PresentationTheme] { state.session.presentationThemes(in: galleryID) }
    var selectedPresentationTheme: PresentationTheme? { state.session.selectedPresentationTheme }
    var selectedThemeElement: SlideObject? { state.session.selectedThemeElement }
    var themeEditorPreview: Bool { state.session.themeEditorPreview ?? false }
    var scheduledServices: [ServicePlan] { state.session.scheduledServices }
    var savedPresentations: [LibraryPresentation] { state.session.savedPresentations ?? [] }
    var lookPresets: [DisplayLookPreset] { state.session.savedLooks ?? [] }
    var activeLookPresetID: String? { shownSession.activeLookPresetID }
    var servicePlaybackSlideID: String? { shownSession.currentServicePlaybackSlideID }
    var servicePlaybackTakeID: String? { shownSession.servicePlayback?.takeID }
    func nextTimedSlideID(outputID: String, channel: LiveChannel = .slide, here: Bool = false) -> String? {
        guard let plan = session(here: here).timedSlidePlan(outputID: outputID, channel: channel) else { return nil }
        return service.items[plan.itemIndex].slides[plan.nextIndex].id
    }
    /// The displays the operator sees that follow the service.
    var serviceFollowerIDs: [String] { state.session.serviceFollowerIDs.filter { !hiddenOutputIDs.contains($0) } }
    func lookPreview(outputID: String, slideID: String) throws -> StudioOutput {
        try shownSession.lookPreview(outputID: outputID, slideID: slideID)
    }
    var outputChanges: AnyPublisher<[StudioOutput], Never> {
        $state.map { $0.session.outputs.map($0.session.effectiveOutput) }.eraseToAnyPublisher()
    }
    var rawOutputChanges: AnyPublisher<[StudioOutput], Never> {
        $state.map(\.session.outputs).eraseToAnyPublisher()
    }
    var selectedItem: ServiceItem? { service.items.first { $0.id == state.session.selectedItemID } }
    var selectedSlide: StudioSlide? { selectedItem?.slides.first { $0.id == state.session.selectedSlideID } }
    var selectedOutput: StudioOutput? { outputs.first { $0.id == state.session.selectedOutputID } }
    func media(for slide: StudioSlide) -> MediaAsset? {
        guard let id = slide.backgroundMediaID else { return nil }
        return service.media.first { $0.id == id }
    }
    var canUndo: Bool { state.canUndo }
    var canRedo: Bool { state.canRedo }
    var tools: [[String: Any]] {
        PresentationCommands.all.map(\.tool) + nativeTools.keys.sorted().compactMap { nativeTools[$0]?.metadata }
    }

    func hasCommand(_ name: String) -> Bool {
        PresentationCommands.named[name] != nil || nativeTools[name] != nil
    }

    /// Runs a command for a native control: at once when it answers at once, or in the background when it waits,
    /// such as a macro with steps. A failure is reported either way.
    func dispatch(_ name: String, _ args: JSONRecord, failed: @escaping (Error) -> Void) {
        if let native = nativeTools[name], case .asynchronous = native.handler {
            Task { [weak self] in
                guard let self else { return }
                do { _ = try await self.performAsync(name, args) } catch { failed(error) }
            }
            return
        }
        do { try perform(name, args) } catch { failed(error) }
    }

    /// Who is making the current change: "operator" at the Mac, "assistant" through the chatbot connection,
    /// or the name of the automation, MIDI or network input that triggered it. The Changes list shows it.
    var commandSource = "operator"

    /// Runs commands on behalf of a source, then restores the previous one.
    func performAsync(_ name: String, _ args: JSONRecord = [:], source: String) async throws -> JSONRecord {
        let previous = commandSource
        commandSource = source
        defer { commandSource = previous }
        return try await performAsync(name, args)
    }

    /// This Mac's whole session, for features that read settings and live state without changing them. Views that mark what
    /// is live read shownSession.
    var session: StudioSession { state.session }
    var showSetup: ShowSetup { state.session.showSetup }
    var showLive: ShowLive { shownSession.live }
    var ownShowLive: ShowLive { state.session.live }
    var sessionChanges: AnyPublisher<StudioSession, Never> { $state.map(\.session).eraseToAnyPublisher() }
    /// Recent edits, newest first, for the Changes list.
    var changeHistory: [DraftCheckpoint] { state.undo.reversed() }
    var undoneChanges: [DraftCheckpoint] { state.redo.reversed() }
    /// Every Undo step ever added, so a batch knows how many it added even after old steps fall off the list.
    private var checkpointsMade = 0

    /// The run of small edits the newest Undo step belongs to, such as pressing an arrow key several times.
    private var editRun: (key: String, step: Int, date: Date)?

    /// Runs a small edit that joins the one before it when they come close together, so Undo takes back the whole run.
    @discardableResult
    func perform(_ name: String, _ args: JSONRecord, inRun key: String) throws -> JSONRecord {
        let before = checkpointsMade
        let joins = editRun.map { $0.key == key && $0.step == before && Date().timeIntervalSince($0.date) < 1 } == true && state.redo.isEmpty
        let result = try perform(name, args)
        guard checkpointsMade == before + 1 else { return result }
        if joins, state.undo.count >= 2 {
            // The step before it already restores everything from the start of the run.
            state.undo.removeLast()
            checkpointsMade -= 1
        }
        editRun = (key, checkpointsMade, Date())
        return result
    }

    /// A mark to give `forgetSteps(since:)`.
    var undoMark: Int { checkpointsMade }

    /// Drops the newest Undo steps when together they changed nothing: a text box added and taken away unused.
    func forgetSteps(since mark: Int, expecting count: Int) {
        guard checkpointsMade - mark == count, state.undo.count >= count, state.redo.isEmpty else { return }
        state.undo.removeLast(count)
        checkpointsMade = mark
    }

    /// Several commands as one step on the Undo list. When `atomic` is set and one fails, the edits made by the
    /// earlier ones are taken back too. Actions that leave the Mac, such as a MIDI note, cannot be recalled.
    func performBatch(_ calls: [(name: String, args: JSONRecord)], atomic: Bool) async throws -> [JSONRecord] {
        let before = state
        // Count the steps the batch adds rather than comparing list lengths: the Undo list keeps 64 steps, so
        // once it is full each new step pushes an old one out and the length stays the same.
        let firstCheckpoint = checkpointsMade
        var results: [JSONRecord] = []
        do {
            for call in calls { results.append(try await performAsync(call.name, call.args)) }
        } catch {
            let added = min(checkpointsMade - firstCheckpoint, state.undo.count)
            if atomic, added > 0 || state.session.service != before.session.service {
                collapseUndo(since: before, added: added)
                if added > 0 { _ = try? perform("undo") }
                state.redo = before.redo
            }
            throw StudioError("Step \(results.count + 1) (\(calls[results.count].name)) failed: \(error.localizedDescription)"
                              + (atomic ? " Earlier edits in this batch were taken back." : ""))
        }
        collapseUndo(since: before, added: min(checkpointsMade - firstCheckpoint, state.undo.count))
        return results
    }

    /// Replaces the `added` newest checkpoints with one that restores everything they touched.
    private func collapseUndo(since before: CommandState, added: Int) {
        guard added > 1 else { return }
        let recent = state.undo.suffix(added)
        var merged = DraftCheckpoint(before.session, serviceChanged: recent.contains { $0.changesService },
                                     themesChanged: recent.contains { $0.changesThemes }, showChanged: recent.contains { $0.changesShow })
        merged.summary = "\(added) changes in one step: " + recent.compactMap(\.summary).joined(separator: "; ")
        merged.source = recent.last?.source
        merged.date = Date()
        var next = state
        next.undo.removeLast(added)
        next.undo.append(merged)
        state = next
    }

    /// Replaces the saved library with a version received from another computer in the same cloud workspace. What
    /// is live on each display stays as it is: cues are snapshots, so a changed slide reaches the audience only at
    /// the next cue. Undo steps for the parts that changed are dropped, because undoing would rewind the other
    /// computer's work. All of them are dropped with `newLibrary`, when another workspace takes the library's place.
    func applyExternalChange(newLibrary: Bool = false, _ change: (inout StudioSession) throws -> Void) throws {
        var next = state
        try change(&next.session)
        let session = next.session
        try session.service.validate()
        try session.validateServiceLibrary()
        try session.validateDisplayLooks()
        try session.validatePresentationThemes()
        try session.showSetup.validate()
        var ids = Set<String>()
        guard !session.outputs.isEmpty, session.outputs.allSatisfy({ !$0.id.isEmpty && ids.insert($0.id).inserted }) else {
            throw StudioError("The display setup from the other computer is invalid.")
        }
        next.session.repairSelection()
        guard next.session != state.session else { return }
        let serviceChanged = next.session.service != state.session.service || next.session.archivedServices != state.session.archivedServices
            || next.session.savedPresentations != state.session.savedPresentations
        let themesChanged = next.session.presentationThemeLibrary != state.session.presentationThemeLibrary
            || next.session.themeGalleryLibrary != state.session.themeGalleryLibrary
        let showChanged = next.session.show != state.session.show
        if newLibrary { next.undo = []; next.redo = [] }
        next.undo.removeAll { ($0.changesService && serviceChanged) || ($0.changesThemes && themesChanged) || ($0.changesShow && showChanged) }
        next.redo.removeAll { ($0.changesService && serviceChanged) || ($0.changesThemes && themesChanged) || ($0.changesShow && showChanged) }
        if let url = storageURL {
            guard !writeBlocked else { throw StudioError(recoveryMessage ?? "The saved service is unavailable.") }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next.session.persisted()).write(to: url, options: .atomic)
        }
        state = next
    }

    /// Puts back the Undo list of a library that was closed, oldest first, for a workspace set up in the cloud, which is
    /// opened again for each piece of work.
    func restoreHistory(_ checkpoints: [DraftCheckpoint], undone: [DraftCheckpoint]? = nil) {
        state.undo = checkpoints
        if let undone { state.redo = undone }
    }

    /// Lets automation change live state, such as a timer reaching zero, without a command call.
    func updateLive(_ change: (inout StudioSession) -> Void) {
        var next = state
        change(&next.session)
        if next.session != state.session { state = next }
    }

    /// Platform coordinators register handlers for actions such as opening a physical audience window.
    func registerNativeTool(name: String, description: String, inputs: JSONRecord,
                            outputSchema: JSONRecord = ["type": "object"], readOnly: Bool = false,
                            handler: @escaping (JSONRecord) throws -> JSONRecord) {
        register(name: name, description: description, inputs: inputs, result: outputSchema, readOnly: readOnly, handler: .immediate(handler))
    }

    func registerNativeAsyncTool(name: String, description: String, inputs: JSONRecord,
                                 outputSchema: JSONRecord = ["type": "object"], readOnly: Bool = false,
                                 handler: @escaping (JSONRecord) async throws -> JSONRecord) {
        register(name: name, description: description, inputs: inputs, result: outputSchema, readOnly: readOnly, handler: .asynchronous(handler))
    }

    private func register(name: String, description: String, inputs: JSONRecord, result: JSONRecord, readOnly: Bool, handler: NativeHandler) {
        precondition(PresentationCommands.named[name] == nil && nativeTools[name] == nil, "Duplicate tool registration: \(name)")
        let metadata: JSONRecord = ["name": name, "description": description, "inputSchema": inputs,
                                    "outputSchema": result, "annotations": ["readOnlyHint": readOnly]]
        nativeTools[name] = NativeTool(metadata: metadata, inputs: inputs, handler: handler)
    }

    /// Async providers suspend while reading the network. Local service edits remain atomic.
    @discardableResult
    func performAsync(_ name: String, _ args: JSONRecord = [:]) async throws -> JSONRecord {
        if let runner = runner(for: name, args) { return try await runner.run(name, args) }
        if let native = nativeTools[name], case let .asynchronous(handle) = native.handler {
            try CommandValidation.validate(args, schema: native.inputs, key: name)
            return try await handle(args)
        }
        return try perform(name, args)
    }

    /// Runs a command on the displays of a Mac that is off, as a preview. What it makes live is kept apart from this Mac's
    /// own displays and goes nowhere; what it edits is saved as usual.
    @discardableResult
    func rehearse(_ name: String, _ args: JSONRecord) throws -> JSONRecord {
        guard let command = PresentationCommands.named[name] else { throw StudioError("Unknown Screens command: \(name).") }
        return try perform(command, name, args, rehearsing: true)
    }

    @discardableResult
    func perform(_ name: String, _ args: [String: Any] = [:]) throws -> [String: Any] {
        if let runner = runner(for: name, args) {
            try runner.send(name, args)
            return ["ok": true]
        }
        if let native = nativeTools[name] {
            // An editor command may size its geometry to the theme layout it names; that ends with the command.
            let canvas = CanvasAlignment.pinned
            defer { CanvasAlignment.pinned = canvas }
            try CommandValidation.validate(args, schema: native.inputs, key: name)
            guard case let .immediate(handle) = native.handler else {
                throw StudioError("Use asynchronous dispatch for \(name).")
            }
            return try handle(args)
        }
        guard let command = PresentationCommands.named[name] else {
            throw StudioError("Unknown Screens command: \(name).")
        }
        return try perform(command, name, args)
    }

    private func perform(_ command: CommandDefinition, _ name: String, _ args: JSONRecord, rehearsing: Bool = false) throws -> JSONRecord {
        var args = args
        // A new display belongs to the Mac whose displays are being worked with.
        if name == "add_output", args["computer_id"] == nil, let computer = newDisplayComputer?() { args["computer_id"] = computer }
        let values = try command.validate(args)
        var next = state
        // Reading what is live answers for the Mac being run.
        if rehearsing || command.readOnly && !ThisMac.only, let elsewhere { next.session = elsewhere.session }
        let result = try command.handle(&next, values)
        if command.readOnly { return result }
        let rehearsed = rehearsing ? next.session.elsewhereShow(advances: [], withMedia: true) : nil
        if rehearsing { next.session.takeLive(from: state.session) }
        defer { if let rehearsed, elsewhere != nil { showElsewhere(rehearsed, preparing: true) } }
        try save(next, asEdit: command.draftEdit ? ChangeSummary.describe(name, args) : nil)
        return result
    }

    /// Makes one edit out of work prepared elsewhere, such as everything brought over from another app: one step on the
    /// Undo and Changes lists, checked and saved as a command's edit is.
    func edit(_ summary: String, _ change: (inout StudioSession) throws -> Void) throws {
        var next = state
        try change(&next.session)
        try next.session.validatePresentationThemes()
        next.session.repairSelection()
        try save(next, asEdit: summary)
    }

    /// Checks and saves a changed session. An edit, described by its summary, also goes on the Undo and Changes lists.
    private func save(_ changed: CommandState, asEdit summary: String?) throws {
        var next = changed
        let serviceChanged = next.session.service != state.session.service
        let themesChanged = next.session.presentationThemeLibrary != state.session.presentationThemeLibrary
            || next.session.themeGalleryLibrary != state.session.themeGalleryLibrary
        let libraryChanged = next.session.archivedServices != state.session.archivedServices
            || next.session.savedPresentations != state.session.savedPresentations
        let showChanged = next.session.show != state.session.show
        if showChanged { try next.session.showSetup.validate() }
        if let summary, serviceChanged || libraryChanged || themesChanged || showChanged {
            if serviceChanged { try next.session.service.validate(previousMedia: state.session.service.media) }
            var checkpoint = DraftCheckpoint(state.session, serviceChanged: serviceChanged || libraryChanged, themesChanged: themesChanged, showChanged: showChanged)
            checkpoint.summary = summary
            checkpoint.source = commandSource
            checkpoint.date = Date()
            next.undo.append(checkpoint)
            if next.undo.count > 64 { next.undo.removeFirst() }
            next.redo.removeAll()
            checkpointsMade += 1
        }
        guard next.session != state.session || next.undo != state.undo || next.redo != state.redo else { return }
        let outputSetupChanged = next.session.savedLooks != state.session.savedLooks
            || next.session.activeLookPresetID != state.session.activeLookPresetID
            || !next.session.outputs.elementsEqual(state.session.outputs) {
                $0.id == $1.id && $0.name == $1.name && $0.look == $1.look && $0.assignedScreen == $1.assignedScreen && $0.computer == $1.computer
            }
        // Taking a live cue or browsing drafts should never block on writing a photo library.
        if serviceChanged || libraryChanged || outputSetupChanged || themesChanged || showChanged { editsMade += 1 }
        if (serviceChanged || libraryChanged || outputSetupChanged || themesChanged || showChanged), let url = storageURL {
            guard !writeBlocked else { throw StudioError(recoveryMessage ?? "The saved service is unavailable.") }
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(next.session.persisted()).write(to: url, options: .atomic)
            } catch {
                throw StudioError("Screens could not save the service. \(error.localizedDescription)")
            }
        }
        state = next
    }
}
