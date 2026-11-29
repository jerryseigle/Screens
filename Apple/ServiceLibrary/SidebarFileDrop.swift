import SwiftUI
import UniformTypeIdentifiers


enum SidebarDropContent {
    case plan(ServicePlan), lyrics(String), media(JSONRecord), presentation(ServiceItemDrag)
}

enum SidebarFiles {
    static let itemType = UTType(exportedAs: "church.createit.screens.presentation")

    static func read(_ url: URL) throws -> SidebarDropContent {
        guard url.isFileURL else { throw StudioError("Choose a file on this device.") }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        switch url.pathExtension.lowercased() {
        case "screens", "json": return try plan(Data(contentsOf:url, options:.mappedIfSafe))
        case "txt", "text":
            let source = try FileHandle(forReadingFrom:url)
            defer { try? source.close() }
            let bytes = try source.read(upToCount: lyricLimit + 1) ?? Data()
            return try lyrics(bytes)
        default: return .media(try DeskMediaFiles.record(file:url))
        }
    }

    private static let lyricLimit = 4 * 1024 * 1024

    private static func plan(_ bytes: Data) throws -> SidebarDropContent {
        do {
            let document = try JSONDecoder().decode(ServicePlan.self, from:bytes)
            try document.validate()
            return .plan(document)
        } catch {
            throw StudioError("This file could not be opened as a Screens service. " + error.localizedDescription)
        }
    }

    private static func lyrics(_ bytes: Data) throws -> SidebarDropContent {
        guard !bytes.isEmpty, bytes.count <= lyricLimit else { throw StudioError("Choose a nonempty lyric text file under 4 MiB.") }
        let encoding: String.Encoding = bytes.starts(with:[0xff,0xfe]) || bytes.starts(with:[0xfe,0xff]) ? .utf16 : .utf8
        guard var text = String(data:bytes, encoding:encoding) else { throw StudioError("Save the lyrics as UTF-8 or UTF-16 text and drop the file again.") }
        if text.first == "\u{feff}" { text.removeFirst() }
        _ = try LyricSheet.parse(text, section:"Worship")
        return .lyrics(text)
    }

    static func resolve(_ provider: NSItemProvider) async throws -> SidebarDropContent {
        if provider.hasItemConformingToTypeIdentifier(itemType.identifier) {
            let bytes = try await representation(provider, type:itemType)
            return .presentation(try JSONDecoder().decode(ServiceItemDrag.self, from:bytes))
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            let data = try await representation(provider, type:.fileURL)
            guard let url = URL(dataRepresentation:data, relativeTo:nil), url.isFileURL else { throw StudioError("The dragged file is unavailable.") }
            return try read(url)
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.screensService.identifier) {
            return try await plan(representation(provider, type:.screensService))
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            return try await lyrics(representation(provider, type:.plainText))
        }
        return .media(try await DeskMediaFiles.resolve(provider))
    }

    private static func representation(_ provider: NSItemProvider, type: UTType) async throws -> Data {
        try await withCheckedThrowingContinuation { next in
            provider.loadDataRepresentation(forTypeIdentifier:type.identifier) { data,error in
                if let data { next.resume(returning:data) }
                else { next.resume(throwing:error ?? StudioError("The dropped file is unavailable.")) }
            }
        }
    }

    @MainActor
    static func apply(_ entries: [SidebarDropContent], store: StudioStore, target: DeskDropTarget,
                      section: String, presentation: ((ServiceItemDrag) -> Bool)? = nil) throws {
        guard !entries.isEmpty else { return }
        let media = entries.compactMap { value -> JSONRecord? in
            if case .media(let entry) = value { return entry }; return nil
        }
        if media.count == entries.count {
            try DeskMediaFiles.apply(media, to:target, store:store)
            return
        }
        guard entries.count == 1 else { throw StudioError("Drop one service or lyric sheet at a time. You can drop several media files together.") }
        switch entries[0] {
        case .plan(let plan):
            if store.scheduledServices.contains(where: { $0.id == plan.id }) {
                try store.perform("review_service_document", ["document": try StudioJSON.dictionary(plan)])
            } else {
                try store.perform("import_service", ["document":try StudioJSON.dictionary(plan)])
            }
        case .lyrics(let lyrics):
            try store.perform("open_workspace_view", ["view":"lyrics"])
            try store.perform("set_lyric_import_draft", ["text": lyrics, "section": section, "include_credits_slide": false])
        case .presentation(let item):
            guard presentation?(item) == true else { throw StudioError("Drop the presentation into a service order or the saved-items list.") }
        case .media: break
        }
    }
}

private struct SidebarDropZone: ViewModifier {
    @ObservedObject var store: StudioStore
    let target: DeskDropTarget
    let section: String
    let presentation: ((ServiceItemDrag) -> Bool)?
    @State private var hovering = false

    func body(content: Content) -> some View {
        let formats = DeskDrag.accepted + [.screensService, .plainText] + (presentation == nil ? [] : [SidebarFiles.itemType])
        content.overlay {
            if hovering {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Desk.accent, style: StrokeStyle(lineWidth:2,dash:[5,3])).allowsHitTesting(false)
            }
        }.onDrop(of:formats.map(\.identifier), isTargeted:$hovering) { providers in
            guard !providers.isEmpty else { return false }
            let original = store.service.id
            Task { @MainActor in
                do {
                    var entries: [SidebarDropContent] = []
                    for provider in providers { entries.append(try await SidebarFiles.resolve(provider)) }
                    guard original == store.service.id else { throw StudioError("The active service changed. Drop the file again in the intended service.") }
                    try SidebarFiles.apply(entries, store:store, target:target, section:section, presentation:presentation)
                } catch { ServiceFiles.shared.issue = error.localizedDescription }
            }
            return true
        }
    }
}

extension View {
    func serviceDropZone(store: StudioStore, target: DeskDropTarget, section: String = "Worship",
                         presentation: ((ServiceItemDrag) -> Bool)? = nil) -> some View {
        modifier(SidebarDropZone(store:store,target:target,section:section,presentation:presentation))
    }
}
