import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let screensService = UTType(exportedAs: "com.churchpolished.screens.service", conformingTo: .json)
}

struct ServiceFile: FileDocument {
    static var readableContentTypes: [UTType] { [.screensService, .json] }
    let data: Data
    /// Linked videos too long to carry in the file, which stay on this Mac.
    var linkedVideos: [String] = []

    @MainActor
    init(exporting store: StudioStore) throws {
        let result = try store.perform("export_service")
        guard let document = result["document"] else { throw StudioError("The service could not be exported.") }
        data = try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys])
        linkedVideos = store.service.portable().linked
    }

    /// What the operator needs to know about videos that did not travel in the file.
    var linkedVideosNote: String? {
        guard !linkedVideos.isEmpty else { return nil }
        return "These long videos stay on this Mac: " + linkedVideos.joined(separator: ", ") + ". Copy them to the other computer and point Screens at them there (relink_media)."
    }

    init(configuration: ReadConfiguration) throws {
        guard let content = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = content
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

@MainActor
final class ServiceFiles: ObservableObject {
    static let shared = ServiceFiles()
    enum Kind: String { case service, media, export, image, lyrics }
    enum Phase: String { case choosing, loading, review, completed, cancelled, failed }

    struct Operation {
        let id = UUID().uuidString
        let kind: Kind
        let serviceID: String
        var slideID: String?
        var imageUsage: String?
        var objectID: String?
        var phase = Phase.choosing
        var detail: String?
        var fileName: String?
        var mediaIDs: [String] = []
    }

    @Published private(set) var operation: Operation?
    @Published private(set) var pending: ServicePlan?
    @Published var issue: String? { didSet { if issue == nil { issueInSettings = false } } }
    /// The problem came from the Settings window, so its alert shows there and not behind it.
    @Published var issueInSettings = false
    func report(_ message: String, inSettings: Bool) {
        issueInSettings = inSettings
        issue = message
    }
    @Published var choosing = false
    @Published var saving = false
    private(set) var export: ServiceFile?
    private(set) var exportTitle: String?

    var contentTypes: [UTType] {
        switch operation?.kind {
        case .media: DeskMediaFiles.allowed
        case .image: operation?.imageUsage == "video_object" ? [.mpeg4Movie, .quickTimeMovie] : [.jpeg, .png]
        case .lyrics: [.plainText]
        default: [.screensService, .json]
        }
    }

    private var busy: Bool {
        guard let operation else { return false }
        return [.choosing, .loading, .review].contains(operation.phase)
    }

    func registerCommands(in store: StudioStore, exchangeDirectory: URL? = nil) {
        store.registerNativeTool(name: "get_workspace_alert", description: "Read the message in the operator's Screens alert, if one is open.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("message", "string", "Current alert.", required: false)]),
                                 readOnly: true) { [self] _ in issue.map { ["message": $0] } ?? [:] }
        store.registerNativeTool(name: "dismiss_workspace_alert", description: "Acknowledge the Screens alert shown to the operator.",
                                 inputs: CommandField.structure([]), outputSchema: PresentationCommands.ack) { [self] _ in
            issue = nil
            return ["ok": true]
        }
        let operationID = CommandField("operation_id", "string", "ID for this file selection or review.")
        let exchange = ServiceExchange(directory: exchangeDirectory ?? StudioStore.defaultStorageURL.deletingLastPathComponent().appendingPathComponent("Service Exchange", isDirectory: true))
        registerExchange(in: store, exchange: exchange, operationID: operationID)
        let stateSchema = CommandField.structure([
            CommandField("status", "string", "idle, choosing, loading, review, completed, cancelled or failed."),
            CommandField("operation_id", "string", "Current or most recent operation.", required: false),
            CommandField("kind", "string", "service, media, export, image or lyrics.", required: false),
            CommandField("detail", "string", "Outcome or error.", required: false),
            CommandField("file_name", "string", "Filename in the Screens service exchange, when used.", required: false),
            CommandField("service_id", "string", "Service awaiting import.", required: false),
            CommandField("title", "string", "Title of the service awaiting import.", required: false),
            CommandField("replaces_saved_copy", "boolean", "Whether accepting will replace a service in the library.", required: false),
            CommandField("slide_id", "string", "Slide targeted by a photo or video import.", required: false),
            CommandField("usage", "string", "Destination chosen for the imported file.", required: false, choices: ["object", "media", "video_object"]),
            CommandField("object_id", "string", "Inserted image or video object.", required: false),
            CommandField("media_ids", "array", "Library IDs of the selected media in file order.", required: false, items: ["type": "string"])
        ])
        let choices: [(String, Kind, String)] = [
            ("choose_service_file", .service, "Ask the operator to choose a local Screens service, including large documents. Poll get_file_operation and use resolve_service_file when ready for review."),
            ("choose_media_files", .media, "Ask the operator to choose images or movies to add to the current service library. Local files can be imported at the full native limits without sending media bytes through MCP. Poll get_file_operation for IDs."),
            ("choose_lyric_file", .lyrics, "Ask the operator to choose a local plain-text lyric sheet or SongSelect text export. Read the resulting fields with get_lyric_import_draft."),
            ("export_service_file", .export, "Save the current Screens service, including its media, to a file chosen by the operator. Poll get_file_operation for the outcome.")
        ]
        for (name, kind, description) in choices {
            store.registerNativeTool(name: name, description: description, inputs: CommandField.structure([]),
                                     outputSchema: CommandField.structure([operationID])) { [self, weak store] _ in
                guard let store else { throw StudioError("The service workspace has closed.") }
                guard !busy else { throw StudioError("Finish the current file operation first.") }
                if kind == .export {
                    export = try ServiceFile(exporting: store)
                    exportTitle = store.service.title
                }
                var request = Operation(kind: kind, serviceID: store.service.id)
                if kind == .export { request.detail = export?.linkedVideosNote }
                operation = request
                if kind == .export { saving = true } else { choosing = true }
                return ["operation_id": request.id]
            }
        }
        store.registerNativeTool(name: "choose_slide_image", description: "Ask the operator to choose a local JPEG or PNG for a slide, or an MP4 or QuickTime video with usage video_object. Place it as an editable image or video object, or assign a photo as the slide media, in one undoable edit. Poll get_file_operation for IDs.",
                                 inputs: CommandField.structure([PresentationCommands.slideID, CommandField("usage", "string", "Place a photo as an image object, assign a photo as slide media, or place a video as a video object.", choices: ["object", "media", "video_object"])]),
                                 outputSchema: CommandField.structure([operationID])) { [self, weak store] args in
            guard let store, let slideID = args["slide_id"] as? String,
                  store.service.items.contains(where: { $0.slides.contains(where: { $0.id == slideID }) }) else { throw StudioError("Choose an existing slide.") }
            guard !busy else { throw StudioError("Finish the current file operation first.") }
            let request = Operation(kind: .image, serviceID: store.service.id, slideID: slideID, imageUsage: args["usage"] as? String)
            operation = request
            choosing = true
            return ["operation_id": request.id]
        }
        store.registerNativeTool(name: "cancel_file_operation", description: "Dismiss the active file chooser, save dialog or service review by its ID.",
                                 inputs: CommandField.structure([operationID]), outputSchema: PresentationCommands.ack) { [self] args in
            guard let request = operation, request.id == args["operation_id"] as? String,
                  request.phase == .choosing || request.phase == .review else { throw StudioError("This file operation is no longer awaiting a choice.") }
            pending = nil
            operation?.phase = .cancelled
            choosing = false
            saving = false
            export = nil
            return ["ok": true]
        }
        store.registerNativeTool(name: "get_file_operation", description: "Read the current or most recent native file operation and its result. Supplying the operation ID checks that it is still current.",
                                 inputs: CommandField.structure([CommandField("operation_id", "string", "ID returned by the chooser or exporter.", required: false)]),
                                 outputSchema: stateSchema, readOnly: true) { [self, weak store] args in
            if let id = args["operation_id"] as? String, id != operation?.id { throw StudioError("This file operation is no longer current.") }
            guard let operation else { return ["status": "idle"] }
            var state: JSONRecord = ["operation_id": operation.id, "kind": operation.kind.rawValue, "status": operation.phase.rawValue]
            if let slideID = operation.slideID { state["slide_id"] = slideID }
            if let usage = operation.imageUsage { state["usage"] = usage }
            if let objectID = operation.objectID { state["object_id"] = objectID }
            if let detail = operation.detail { state["detail"] = detail }
            if let name = operation.fileName { state["file_name"] = name }
            if let pending {
                state["service_id"] = pending.id
                state["title"] = pending.title
                state["replaces_saved_copy"] = store?.scheduledServices.contains(where: { $0.id == pending.id }) ?? false
            }
            if [.media, .image].contains(operation.kind), operation.phase == .completed { state["media_ids"] = operation.mediaIDs }
            return state
        }
        store.registerNativeTool(name: "review_service_document", description: "Stage a Screens service document in the same review dialog used when opening a file. Poll get_file_operation, then use resolve_service_file to accept or dismiss.",
                                 inputs: CommandField.structure([CommandField("document", schema: PresentationCommands.serviceSchema)]),
                                 outputSchema: CommandField.structure([operationID])) { [self] args in
            let plan = try StudioJSON.decode(ServicePlan.self, from: args["document"] ?? [:])
            try plan.validate()
            return ["operation_id": try review(plan)]
        }
        store.registerNativeTool(name: "resolve_service_file", description: "Accept or dismiss the selected service document currently awaiting review. Accepting updates a matching saved copy and selects it.",
                                 inputs: CommandField.structure([operationID, CommandField("accept", "boolean", "True to import the file, false to dismiss it.")]),
                                 outputSchema: PresentationCommands.ack) { [self, weak store] args in
            guard let store, let pending, operation?.phase == .review, operation?.id == args["operation_id"] as? String else {
                throw StudioError("The selected service file is no longer awaiting review.")
            }
            let accept = args["accept"] as? Bool == true
            if accept { try store.perform("import_service", ["document": try StudioJSON.dictionary(pending)]) }
            self.pending = nil
            operation?.phase = accept ? .completed : .cancelled
            return ["ok": true]
        }
    }

    private func registerExchange(in store: StudioStore, exchange: ServiceExchange, operationID: CommandField) {
        let fileName = CommandField("file_name", "string", "A single filename ending in .screens inside the Screens service exchange folder.")
        store.registerNativeAsyncTool(name: "list_service_exchange_files", description: "List exported service files available to open directly in Screens. Returns the app-managed folder's local path and filenames.",
                                      inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                                        CommandField("directory", "string", "Local path to the service exchange folder."),
                                        CommandField("files", "array", "Filenames available for review.", items: ["type": "string"])
                                      ]), readOnly: true) { _ in
            let names = try await Task.detached { try exchange.list() }.value
            return ["directory": exchange.directory.path, "files": names]
        }
        store.registerNativeAsyncTool(name: "save_service_to_exchange", description: "Save the current service and all its media as an actual .screens file in the Screens service exchange folder. Returns its local path. Use export_service_file for an operator-chosen destination.",
                                      inputs: CommandField.structure([fileName, CommandField("replace_existing", "boolean", "Allow replacing an existing service file with this name. Defaults to false.", required: false)]),
                                      outputSchema: CommandField.structure([operationID, CommandField("path", "string", "Local path of the saved file.")])) { [self, weak store] args in
            guard let store, let name = args["file_name"] as? String else { throw StudioError("Specify the service filename.") }
            guard !busy else { throw StudioError("Finish the current file operation first.") }
            try exchange.checkName(name)
            let file = try ServiceFile(exporting: store)
            let replace = args["replace_existing"] as? Bool == true
            var request = Operation(kind: .export, serviceID: store.service.id, phase: .loading, fileName: name)
            request.detail = file.linkedVideosNote
            operation = request
            do {
                try await Task.detached(priority: .userInitiated) { try exchange.save(file.data, as: name, replace: replace) }.value
                operation?.phase = .completed
                return ["operation_id": request.id, "path": exchange.directory.appendingPathComponent(name).path]
            } catch { fail(error); throw error }
        }
        store.registerNativeAsyncTool(name: "review_service_from_exchange", description: "Open a .screens file in the Screens service exchange folder for the same review as Open Service. Use resolve_service_file to accept or dismiss. Large services stay on disk during transfer.",
                                      inputs: CommandField.structure([fileName]), outputSchema: CommandField.structure([operationID])) { [self, weak store] args in
            guard let store, let name = args["file_name"] as? String else { throw StudioError("Specify the service filename.") }
            guard !busy else { throw StudioError("Finish the current file operation first.") }
            try exchange.checkName(name)
            let request = Operation(kind: .service, serviceID: store.service.id, phase: .loading, fileName: name)
            operation = request
            do {
                pending = try await Task.detached(priority: .userInitiated) { try exchange.read(name) }.value
                operation?.phase = .review
                return ["operation_id": request.id]
            } catch { fail(error); throw error }
        }
    }

    @discardableResult
    private func review(_ plan: ServicePlan) throws -> String {
        guard !busy else { throw StudioError("Finish the current file operation before opening another service.") }
        let request = Operation(kind: .service, serviceID: plan.id, phase: .review)
        operation = request
        pending = plan
        return request.id
    }

    private nonisolated static func readService(_ url: URL) throws -> ServicePlan {
        guard url.isFileURL else { throw StudioError("Choose a local service file.") }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let plan = try JSONDecoder().decode(ServicePlan.self, from: Data(contentsOf: url))
        try plan.validate()
        return plan
    }

    func prepare(_ url: URL) {
        do { try review(Self.readService(url)) }
        catch { issue = error.localizedDescription }
    }

    func finishReview(accept: Bool, store: StudioStore) {
        guard let id = operation?.id else { return }
        do { try store.perform("resolve_service_file", ["operation_id": id, "accept": accept]) }
        catch { issue = error.localizedDescription }
    }

    func picked(_ result: Result<[URL], Error>, store: StudioStore, operationID: String? = nil) async {
        guard let request = operation, operationID == nil || operationID == request.id, request.phase == .choosing, request.kind != .export else { return }
        do {
            let urls = try result.get()
            guard let first = urls.first else { cancelPicker(); return }
            operation?.phase = .loading
            if request.kind == .service {
                let plan = try await Task.detached(priority: .userInitiated) { try Self.readService(first) }.value
                pending = plan
                operation?.phase = .review
            } else if request.kind == .lyrics {
                let text = try await Task.detached(priority: .userInitiated) {
                    let scoped = first.startAccessingSecurityScopedResource()
                    defer { if scoped { first.stopAccessingSecurityScopedResource() } }
                    var encoding = String.Encoding.utf8
                    return try String(contentsOf: first, usedEncoding: &encoding)
                }.value
                guard store.service.id == request.serviceID else { throw StudioError("The service changed while the lyric file was opening.") }
                try store.perform("set_lyric_import_draft", ["text": text])
                operation?.phase = .completed
            } else {
                let records = try await Task.detached(priority: .userInitiated) { try urls.map { try DeskMediaFiles.record(file: $0) } }.value
                guard store.service.id == request.serviceID else { throw StudioError("The service changed while these files were being imported.") }
                var fields: JSONRecord = ["target": "library", "assets": records]
                if request.kind == .image, let slideID = request.slideID {
                    let video = request.imageUsage == "video_object"
                    guard records.count == 1, (records[0]["mime_type"] as? String)?.hasPrefix(video ? "video/" : "image/") == true else {
                        throw StudioError(video ? "Choose one MP4 or QuickTime video." : "Choose one JPEG or PNG image.")
                    }
                    fields["target"] = video ? "video_object" : request.imageUsage == "object" ? "image_object" : "background"
                    fields["slide_id"] = slideID
                }
                let result = try store.perform("place_media", fields)
                if let id = result["object_id"] as? String {
                    operation?.objectID = id
                    if let slideID = request.slideID, slideID == store.selectedSlide?.id {
                        try store.perform("set_slide_editor", ["slide_id": slideID, "object_id": id, "inspector": "format"])
                    }
                }
                operation?.mediaIDs = result["media_ids"] as? [String] ?? []
                operation?.phase = .completed
            }
        } catch { fail(error) }
    }

    func finishExport(_ result: Result<URL, Error>, operationID: String? = nil) {
        guard let request = operation, request.kind == .export, request.phase == .choosing, operationID == nil || operationID == request.id else { return }
        defer { export = nil }
        do {
            _ = try result.get()
            operation?.phase = .completed
            if let note = export?.linkedVideosNote { issue = note }
        }
        catch { fail(error) }
    }

    func cancelPicker(operationID: String? = nil) {
        guard operation?.phase == .choosing, operationID == nil || operationID == operation?.id else { return }
        operation?.phase = .cancelled
        export = nil
    }

    private func fail(_ error: Error) {
        if (error as NSError).domain == NSCocoaErrorDomain, (error as NSError).code == NSUserCancelledError {
            operation?.phase = .cancelled
        } else {
            operation?.detail = error.localizedDescription
            operation?.phase = .failed
            issue = error.localizedDescription
        }
    }
}

struct WorkspaceFileDialogs: ViewModifier {
    let store: StudioStore
    @ObservedObject private var files = ServiceFiles.shared

    func body(content: Content) -> some View {
        let id = files.operation?.id
        return content
            .fileImporter(isPresented: $files.choosing,
                          allowedContentTypes: files.contentTypes,
                          allowsMultipleSelection: files.operation?.kind == .media) { result in
                Task { await files.picked(result, store: store, operationID: id) }
            } onCancellation: { files.cancelPicker(operationID: id) }
            .fileExporter(isPresented: $files.saving, document: files.export, contentTypes: [.screensService],
                          defaultFilename: files.exportTitle, onCompletion: { files.finishExport($0, operationID: id) },
                          onCancellation: { files.cancelPicker(operationID: id) })
    }
}
