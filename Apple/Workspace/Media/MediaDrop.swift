import SwiftUI
import UniformTypeIdentifiers

enum DeskDropTarget {
    case background(String), cue(item: String, slide: String), append(String), library

    var defaults: JSONRecord {
        switch self {
        case .background(let slide), .cue(_, let slide): return ["target": "background", "slide_id": slide]
        case .append(let item): return ["target": "append", "item_id": item]
        case .library: return ["target": "library"]
        }
    }
}

enum DeskDrag {
    static let asset = UTType(exportedAs: "church.createit.screens.media-reference")
    static let slide = UTType(exportedAs: "church.createit.screens.slide-reference")
    static let accepted: [UTType] = [asset, slide, .fileURL, .jpeg, .png, .mpeg4Movie, .quickTimeMovie, .image]

    static func provider(type: UTType, value: String) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { completion in
            completion(Data(value.utf8), nil)
            return nil
        }
        return provider
    }
}

enum DeskMediaFiles {
    static let allowed: [UTType] = [.jpeg, .png, .mpeg4Movie, .quickTimeMovie]
    static func record(data: Data, name: String, fileExtension: String = "") throws -> JSONRecord {
        let mime: String
        if data.starts(with: [0xff, 0xd8, 0xff]) { mime = "image/jpeg" }
        else if data.starts(with: [0x89, 0x50, 0x4e, 0x47]) { mime = "image/png" }
        else if data.count >= 12 && (data[4..<8] == Data("ftyp".utf8) || fileExtension.lowercased() == "mov") {
            mime = fileExtension.lowercased() == "mov" || data[8..<12] == Data("qt  ".utf8) ? "video/quicktime" : "video/mp4"
        } else { throw StudioError("Choose a JPEG, PNG, MP4 or MOV file.") }
        let cap = mime.hasPrefix("video/") ? MediaAsset.maximumMovieBytes : MediaAsset.maximumBytes
        guard !data.isEmpty, data.count <= cap else { throw StudioError("Choose an image up to 12 MiB or a movie up to 64 MiB.") }
        return ["name": name.isEmpty ? "Imported media" : name, "data": data.base64EncodedString(), "mime_type": mime]
    }

    static func record(file url: URL) throws -> JSONRecord {
        let scope = url.startAccessingSecurityScopedResource()
        defer { if scope { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: MediaAsset.maximumMovieBytes + 1) ?? Data()
        return try record(data: data, name: url.deletingPathExtension().lastPathComponent, fileExtension: url.pathExtension)
    }

    static func resolve(_ provider: NSItemProvider) async throws -> JSONRecord {
        for type in [DeskDrag.slide, DeskDrag.asset] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
            let bytes = try await representation(provider, as: type)
            guard let id = String(data: bytes, encoding: .utf8), !id.isEmpty else { throw StudioError("This dragged item is no longer available.") }
            if type == DeskDrag.slide { return ["slide_id":id] }
            if id.hasPrefix("theme:") { return ["theme":String(id.dropFirst(6))] }
            return ["media_id":id]
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            let data = try await representation(provider, as: .fileURL)
            if let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL { return try record(file: url) }
        }
        for type in allowed + [.image] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
            // Read a temporary provider copy inside its callback, while the file still exists.
            return try await withCheckedThrowingContinuation { continuation in
                provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                    do {
                        guard let url else { throw error ?? StudioError("The dragged file could not be opened.") }
                        var entry = try record(file: url)
                        if let name = provider.suggestedName { entry["name"] = (name as NSString).deletingPathExtension }
                        continuation.resume(returning: entry)
                    } catch { continuation.resume(throwing: error) }
                }
            }
        }
        throw StudioError("Drop a Screens slide, image or movie here.")
    }
    private static func representation(_ item: NSItemProvider, as type: UTType) async throws -> Data {
        try await withCheckedThrowingContinuation { next in
            item.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
                if let data { next.resume(returning: data) } else { next.resume(throwing: error ?? StudioError("The drag did not contain media.")) }
            }
        }
    }

    @MainActor static func apply(_ records: [JSONRecord], to target: DeskDropTarget, store: StudioStore) throws {
        if let moving = records.first?["slide_id"] as? String {
            guard records.count == 1 else { throw StudioError("Move one slide at a time.") }
            var args: JSONRecord = ["slide_id": moving]
            switch target {
            case .cue(let item, let slide): args["item_id"] = item; args["before_slide_id"] = slide
            case .append(let item): args["item_id"] = item
            default: throw StudioError("Drop the slide into a presentation.")
            }
            try store.perform("relocate_slide", args)
        } else {
            var args = target.defaults
            args["assets"] = records
            try store.perform("place_media", args)
        }
    }
}

private struct DeskDropModifier: ViewModifier {
    let store: StudioStore
    let target: DeskDropTarget
    @State private var targeted = false
    func body(content: Content) -> some View {
        content.overlay {
            if targeted { RoundedRectangle(cornerRadius: 6).strokeBorder(Desk.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 3])).allowsHitTesting(false) }
        }.onDrop(of: DeskDrag.accepted.map(\.identifier), isTargeted: $targeted) { providers in
            guard !providers.isEmpty else { return false }
            let serviceID = store.service.id
            Task { @MainActor in
                do {
                    var records: [JSONRecord] = []
                    for provider in providers { records.append(try await DeskMediaFiles.resolve(provider)) }
                    guard store.service.id == serviceID else { throw StudioError("The service changed during this drop. Drop the files into the intended service again.") }
                    try DeskMediaFiles.apply(records, to: target, store: store)
                } catch { ServiceFiles.shared.issue = error.localizedDescription }
            }
            return true
        }
    }
}

extension View {
    func deskMediaDrop(store: StudioStore, target: DeskDropTarget) -> some View {
        modifier(DeskDropModifier(store: store, target: target))
    }
    func deskSlideDrag(_ id: String) -> some View {
        onDrag { DeskDrag.provider(type: DeskDrag.slide, value: id) }
    }
}
