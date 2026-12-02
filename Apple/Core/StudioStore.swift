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

    init(_ session: StudioSession, serviceChanged: Bool, themesChanged: Bool) {
        service = serviceChanged ? ServiceCheckpoint(session) : nil
        themes = themesChanged ? ThemeCheckpoint(session) : nil
    }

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
        let inverse = DraftCheckpoint(session, serviceChanged: service != nil, themesChanged: themes != nil)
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
                outputs = newValue.session.outputs.map(newValue.session.effectiveOutput)
            }
        }
        didSet {
            if state.session.outputs != oldValue.session.outputs || state.session.service != oldValue.session.service {
                slideTimers.synchronize(with: state.session.slideTimerPlans()) { [weak self] key in
                    self?.advanceTimedSlide(key)
                }
            }
        }
    }
    private let slideTimers = SlideTimers()

    private func advanceTimedSlide(_ key: SlideTimerKey) {
        // Recheck ownership at the deadline. A cleared or manually replaced output cannot be revived.
        guard let plan = state.session.slideTimerPlans()[key] else { return }
        var next = state
        next.session.advanceTimer(key, plan: plan)
        state = next
    }
    // Broadcast and screen draws read the same styled snapshots for every frame of a take.
    private(set) var outputs: [StudioOutput]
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

    static var defaultStorageURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Create It for Church/Screens/session-v1.json")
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
        outputs = session.outputs.map(session.effectiveOutput)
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
    var presentationThemeGalleries: [PresentationThemeGallery] { state.session.availableThemeGalleries }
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
    var activeLookPresetID: String? { state.session.activeLookPresetID }
    var servicePlaybackSlideID: String? { state.session.currentServicePlaybackSlideID }
    var servicePlaybackTakeID: String? { state.session.servicePlayback?.takeID }
    func nextTimedSlideID(outputID: String, channel: LiveChannel = .slide) -> String? {
        guard let plan = state.session.timedSlidePlan(outputID: outputID, channel: channel) else { return nil }
        return service.items[plan.itemIndex].slides[plan.nextIndex].id
    }
    var serviceFollowerIDs: [String] { state.session.serviceFollowerIDs }
    func lookPreview(outputID: String, slideID: String) throws -> StudioOutput {
        try state.session.lookPreview(outputID: outputID, slideID: slideID)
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
        if let native = nativeTools[name], case let .asynchronous(handle) = native.handler {
            try CommandValidation.validate(args, schema: native.inputs, key: name)
            return try await handle(args)
        }
        return try perform(name, args)
    }

    @discardableResult
    func perform(_ name: String, _ args: [String: Any] = [:]) throws -> [String: Any] {
        if let native = nativeTools[name] {
            try CommandValidation.validate(args, schema: native.inputs, key: name)
            guard case let .immediate(handle) = native.handler else {
                throw StudioError("Use asynchronous dispatch for \(name).")
            }
            return try handle(args)
        }
        guard let command = PresentationCommands.named[name] else {
            throw StudioError("Unknown Screens command: \(name).")
        }
        let values = try command.validate(args)
        var next = state
        let result = try command.handle(&next, values)
        if command.readOnly { return result }
        let serviceChanged = next.session.service != state.session.service
        let themesChanged = next.session.presentationThemeLibrary != state.session.presentationThemeLibrary
            || next.session.themeGalleryLibrary != state.session.themeGalleryLibrary
        let libraryChanged = next.session.archivedServices != state.session.archivedServices
            || next.session.savedPresentations != state.session.savedPresentations
        if command.draftEdit, serviceChanged || libraryChanged || themesChanged {
            if serviceChanged { try next.session.service.validate(previousMedia: state.session.service.media) }
            next.undo.append(DraftCheckpoint(state.session, serviceChanged: serviceChanged || libraryChanged, themesChanged: themesChanged))
            if next.undo.count > 64 { next.undo.removeFirst() }
            next.redo.removeAll()
        }
        guard next.session != state.session || next.undo != state.undo || next.redo != state.redo else { return result }
        let outputSetupChanged = next.session.savedLooks != state.session.savedLooks
            || next.session.activeLookPresetID != state.session.activeLookPresetID
            || !next.session.outputs.elementsEqual(state.session.outputs) {
                $0.id == $1.id && $0.name == $1.name && $0.look == $1.look
            }
        // Taking a live cue or browsing drafts should never block on writing a photo library.
        if (serviceChanged || libraryChanged || outputSetupChanged || themesChanged), let url = storageURL {
            guard !writeBlocked else { throw StudioError(recoveryMessage ?? "The saved service is unavailable.") }
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(next.session.persisted()).write(to: url, options: .atomic)
            } catch {
                throw StudioError("Screens could not save the service. \(error.localizedDescription)")
            }
        }
        state = next
        return result
    }
}
