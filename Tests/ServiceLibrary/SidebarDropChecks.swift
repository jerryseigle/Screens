import AppKit
import UniformTypeIdentifiers
@testable import Screens

/// Runs against a Debug build of the Mac app, including its native drag providers and command registry.
@main
struct SidebarDropChecks {
    static func provider(_ type: UTType, _ bytes: Data) -> NSItemProvider {
        let result = NSItemProvider()
        result.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { completion in
            completion(bytes, nil)
            return nil
        }
        return result
    }

    @MainActor
    static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = folder.appendingPathComponent("session.json")
        let store = StudioStore(storageURL: session)
        DeskNavigation.shared.register(in: store)
        ServiceFiles.shared.registerCommands(in: store)
        LyricImportDraft.shared.register(in: store)
        EditorWorkspaceState.shared.register(in: store)
        ScriptureLibrary.registerCommands(in: store, databaseURL: URL(fileURLWithPath: "Apple/Integrations/Scripture/WorldEnglishBible.sqlite"))
        ScriptureBrowser.shared.register(in: store)
        try store.perform("show_slide", ["output_id":"main", "slide_id":"amazing-grace-1"])
        let onAir = store.outputs
        let original = store.service

        var incoming = original
        incoming.id = "import-test"
        incoming.title = "Guest service"
        incoming.scheduledDate = "2026-12-13"
        let planURL = folder.appendingPathComponent("guest.screens")
        try JSONEncoder().encode(incoming).write(to: planURL)
        let file = try await SidebarFiles.resolve(provider(.fileURL, planURL.dataRepresentation))
        try SidebarFiles.apply([file], store: store, target: .library, section: "Worship")
        precondition(store.service == incoming && store.outputs == onAir)
        precondition(store.scheduledServices.contains(original))
        precondition(store.outputs.first { $0.id == "main" }?.cue(in: incoming) == nil)
        let selected = try store.perform("choose_service_file")
        await ServiceFiles.shared.picked(.success([planURL]), store: store)
        let reviewState = try store.perform("get_file_operation", selected)
        precondition(reviewState["status"] as? String == "review" && reviewState["replaces_saved_copy"] as? Bool == true)
        try store.perform("resolve_service_file", ["operation_id": selected["operation_id"]!, "accept": false])
        let cancelled = try store.perform("get_file_operation", selected)
        precondition(cancelled["status"] as? String == "cancelled" && ServiceFiles.shared.pending == nil)
        let exporting = try store.perform("export_service_file")
        let bytes = ServiceFiles.shared.export!.data
        let exportPlan = try JSONDecoder().decode(ServicePlan.self, from: bytes)
        precondition(exportPlan == store.service)
        try store.perform("cancel_file_operation", exporting)
        let saveStatus = try store.perform("get_file_operation", exporting)
        precondition(saveStatus["status"] as? String == "cancelled")

        incoming.title = "Changed by the guest"
        let replacement = try await SidebarFiles.resolve(provider(.screensService, try JSONEncoder().encode(incoming)))
        try SidebarFiles.apply([replacement], store: store, target: .library, section: "Worship")
        precondition(ServiceFiles.shared.pending == incoming && store.service.title == "Guest service")
        ServiceFiles.shared.finishReview(accept: true, store: store)
        precondition(store.service == incoming && store.scheduledServices.count == 2)

        let words = "Sunday prayer\n\nVerse 1\nWe gather here\n\nCCLI Song # 387\nAuthor: Guest Writer"
        let lyricURL = folder.appendingPathComponent("song.txt")
        try words.data(using: .utf16)!.write(to: lyricURL)
        let lyrics = try await SidebarFiles.resolve(provider(.fileURL, lyricURL.dataRepresentation))
        try SidebarFiles.apply([lyrics], store: store, target: .append("vision"), section: "Response")
        let review = try store.perform("get_lyric_import_draft")
        precondition(review["text"] as? String == words && review["section"] as? String == "Response")
        precondition(review["can_import"] as? Bool == true && review["credits_available"] as? Bool == true)
        try store.perform("set_lyric_import_draft", ["text": ""])
        let emptyReview = try store.perform("get_lyric_import_draft")
        precondition(emptyReview["can_import"] as? Bool == false && emptyReview["credits_available"] as? Bool == false)
        let lyricChoice = try store.perform("choose_lyric_file")
        await ServiceFiles.shared.picked(.success([lyricURL]), store: store)
        let lyricResult = try store.perform("get_file_operation", lyricChoice)
        precondition(lyricResult["status"] as? String == "completed" && LyricImportDraft.shared.text == words)
        precondition(DeskNavigation.shared.destination == .lyrics && store.service == incoming)
        try store.perform("finish_lyric_import", ["accept": true])
        precondition(LyricImportDraft.shared.text.isEmpty && DeskNavigation.shared.destination == .run)
        precondition(store.selectedItem?.songCredits?.ccliNumber == "387" && store.selectedItem?.section == "Response")
        precondition(store.outputs == onAir)

        try store.perform("set_scripture_browser", ["mode": "words", "query": "shepherd", "section": "Message", "action": "search"])
        let bible = try store.perform("get_scripture_browser")
        precondition((bible["matches"] as? [JSONRecord])?.count == 25 && bible["has_more"] as? Bool == true)
        precondition(bible["can_add"] as? Bool == false && bible["can_search"] as? Bool == true)
        precondition((bible["sections"] as? [String])?.contains("Word") == true)
        try store.perform("set_scripture_browser", ["action": "search", "offset": 25])
        try store.perform("set_scripture_browser", ["action": "preview", "reference": "John 3:16"])
        let passage = try store.perform("get_scripture_browser")
        precondition(passage["reference"] as? String == "John 3:16" && ScriptureBrowser.shared.state.preview.count == 1)
        precondition(passage["can_add"] as? Bool == true)
        try store.perform("set_scripture_browser", ["section": " "])
        do {
            try store.perform("add_previewed_scripture")
            preconditionFailure("A Bible preview needs a destination section.")
        } catch is StudioError {}
        let invalid = try store.perform("get_scripture_browser")
        precondition(invalid["issue"] as? String != nil && invalid["can_add"] as? Bool == false)
        try store.perform("set_scripture_browser", ["section": "Message"])
        try store.perform("add_previewed_scripture")
        precondition(store.selectedItem?.section == "Message" && store.outputs == onAir)
        try store.perform("undo")
        try store.perform("set_scripture_browser", ["action": "back_to_matches"])
        precondition(ScriptureBrowser.shared.state.offset == 25 && ScriptureBrowser.shared.state.reference == nil)

        let image = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNQdGoHAAFyAOsxvdBBAAAAAElFTkSuQmCC")!
        let imageURL = folder.appendingPathComponent("image.png")
        try image.write(to: imageURL)
        let selectedSlide = store.selectedSlide!.id
        let beforePhoto = store.service
        let selection = try store.perform("choose_slide_image", ["slide_id": selectedSlide, "usage": "object"])
        await ServiceFiles.shared.picked(.success([imageURL]), store: store)
        let placed = try store.perform("get_file_operation", selection)
        guard let objectID = placed["object_id"] as? String else { fatalError("Image import failed: " + String(describing: placed)) }
        precondition(store.selectedSlide?.objects.last?.id == objectID && store.outputs == onAir)
        try store.perform("undo")
        precondition(store.service == beforePhoto)
        let selectedMedia = try store.perform("choose_slide_image", ["slide_id": selectedSlide, "usage": "media"])
        await ServiceFiles.shared.picked(.success([imageURL]), store: store)
        let attached = try store.perform("get_file_operation", selectedMedia)
        precondition((attached["media_ids"] as? [String])?.first == store.selectedSlide?.backgroundMediaID && store.selectedSlide?.backgroundMediaID != nil)
        try store.perform("undo")

        let beforeMixed = store.service
        let plain = try await SidebarFiles.resolve(provider(.plainText, Data(words.utf8)))
        do {
            try SidebarFiles.apply([replacement, plain], store: store, target: .library, section: "Welcome")
            preconditionFailure("Mixed document drops were partially imported.")
        } catch is StudioError {}
        precondition(store.service == beforeMixed && ServiceFiles.shared.pending == nil)

        let item = ServiceItemDrag(itemID: "vision", sourceServiceID: incoming.id)
        let reference = try await SidebarFiles.resolve(provider(SidebarFiles.itemType, try JSONEncoder().encode(item)))
        var reorderCalls = 0
        try SidebarFiles.apply([reference], store: store, target: .append("vision"), section: "Response") { moved in
            reorderCalls += 1
            return moved.itemID == item.itemID && moved.sourceServiceID == item.sourceServiceID
        }
        precondition(reorderCalls == 1)
        let media = try await SidebarFiles.resolve(DeskDrag.provider(type: DeskDrag.asset, value: "theme:aurora"))
        let priorCount = store.service.items.first { $0.id == "vision" }!.slides.count
        try SidebarFiles.apply([media], store: store, target: .append("vision"), section: "Worship")
        precondition(store.service.items.first { $0.id == "vision" }!.slides.count == priorCount + 1)
        let restored = StudioStore(storageURL: session)
        precondition(restored.service == store.service && restored.scheduledServices.contains(original))
        try store.perform("select_slide", ["slide_id":"amazing-grace-1"])
        try store.perform("next_slide", ["output_id":"main"])
        precondition(store.selectedOutput?.cue(in: incoming)?.slide.id == "amazing-grace-1")
        if CommandLine.arguments.count > 1 {
            let big = StudioStore(storageURL: nil)
            let files = ServiceFiles()
            files.registerCommands(in: big)
            let movie = URL(fileURLWithPath: CommandLine.arguments[1])
            let choice = try big.perform("choose_media_files")
            await files.picked(.success([movie]), store: big)
            let imported = try big.perform("get_file_operation", choice)
            precondition(imported["status"] as? String == "completed" && big.service.media.last!.data.count > 32 * 1024 * 1024)
            let save = try big.perform("export_service_file")
            let exported = folder.appendingPathComponent("large.screens")
            try files.export!.data.write(to: exported)
            files.finishExport(.success(exported), operationID: save["operation_id"] as? String)
            let reopen = try big.perform("choose_service_file")
            await files.picked(.success([exported]), store: big)
            let review = try big.perform("get_file_operation", reopen)
            precondition(review["status"] as? String == "review")
            try big.perform("resolve_service_file", ["operation_id": reopen["operation_id"]!, "accept": true])
        }
        print("Verified external service and UTF-16 lyric drops, replacement review, saved plans, live isolation, internal presentation drops, media placement and mixed-file rejection.")
    }
}
