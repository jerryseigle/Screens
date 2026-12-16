import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

enum DeskDropTarget {
    case background(String), append(String), library
    case insert(item: String, before: String)

    var defaults: JSONRecord {
        switch self {
        case .background(let slide): return ["target": "background", "slide_id": slide]
        case .append(let item): return ["target": "append", "item_id": item]
        case .insert(let item, let before): return ["target": "append", "item_id": item, "before_slide_id": before]
        case .library: return ["target": "library"]
        }
    }
}

enum DeskDrag {
    static let asset = UTType(exportedAs: "com.churchpolished.screens.media-reference")
    static let slide = UTType(exportedAs: "com.churchpolished.screens.slide-reference")
    /// A song section or an arrangement entry dragged within the arrangement bar.
    static let section = UTType(exportedAs: "com.churchpolished.screens.section-reference")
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

    /// A file as a place_media record. A video too large to keep inside the service stays where it is and plays
    /// from there; a temporary copy (from a drag out of another app) is first kept in the Screens library.
    static func record(file url: URL, temporary: Bool = false) throws -> JSONRecord {
        let scope = url.startAccessingSecurityScopedResource()
        defer { if scope { url.stopAccessingSecurityScopedResource() } }
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.intValue ?? 0
        if let mime = MediaAsset.movieExtensions[url.pathExtension.lowercased()], size > MediaAsset.maximumMovieBytes {
            let name = url.deletingPathExtension().lastPathComponent
            let place = temporary ? try keep(url) : url
            return ["path": place.path, "name": name.isEmpty ? "Imported video" : name, "mime_type": mime]
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: MediaAsset.maximumMovieBytes + 1) ?? Data()
        return try record(data: data, name: url.deletingPathExtension().lastPathComponent, fileExtension: url.pathExtension)
    }

    /// Copies a file that is about to disappear into the library's Videos folder, under a name not yet taken.
    static func keep(_ url: URL) throws -> URL {
        let folder = LibraryPaths.videos
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var target = folder.appendingPathComponent(url.lastPathComponent)
        var number = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = folder.appendingPathComponent(url.deletingPathExtension().lastPathComponent + " \(number)").appendingPathExtension(url.pathExtension)
            number += 1
        }
        try FileManager.default.copyItem(at: url, to: target)
        return target
    }

    static func resolve(_ provider: NSItemProvider) async throws -> JSONRecord {
        for type in [DeskDrag.slide, DeskDrag.asset] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
            let bytes = try await representation(provider, as: type)
            guard let id = String(data: bytes, encoding: .utf8), !id.isEmpty else { throw StudioError("This item is no longer available.") }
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
                        guard let url else { throw error ?? StudioError("The file could not be opened.") }
                        var entry = try record(file: url, temporary: true)
                        if let name = provider.suggestedName { entry["name"] = (name as NSString).deletingPathExtension }
                        continuation.resume(returning: entry)
                    } catch { continuation.resume(throwing: error) }
                }
            }
        }
        throw StudioError("Choose a Screens slide, image, or movie.")
    }
    private static func representation(_ item: NSItemProvider, as type: UTType) async throws -> Data {
        try await withCheckedThrowingContinuation { next in
            item.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
                if let data { next.resume(returning: data) } else { next.resume(throwing: error ?? StudioError("The item did not contain media.")) }
            }
        }
    }

    @MainActor static func apply(_ records: [JSONRecord], to target: DeskDropTarget, store: StudioStore) throws {
        if let moving = records.first?["slide_id"] as? String {
            guard records.count == 1 else { throw StudioError("Move one slide at a time.") }
            var args: JSONRecord = ["slide_id": moving]
            switch target {
            case .insert(let item, let slide): args["item_id"] = item; args["before_slide_id"] = slide
            case .append(let item): args["item_id"] = item
            default: throw StudioError("Choose a presentation for the slide.")
            }
            try store.perform("relocate_slide", args)
        } else {
            var args = target.defaults
            args["assets"] = records
            try store.perform("place_media", args)
        }
    }

    @MainActor
    static func receive(_ providers: [NSItemProvider], at target: DeskDropTarget, store: StudioStore) -> Bool {
        guard !providers.isEmpty else { return false }
        let serviceID = store.service.id
        Task {
            do {
                var records: [JSONRecord] = []
                for provider in providers { records.append(try await resolve(provider)) }
                guard store.service.id == serviceID else { throw StudioError("The active service changed. Choose the intended service and try again.") }
                try apply(records, to: target, store: store)
            } catch { ServiceFiles.shared.issue = error.localizedDescription }
        }
        return true
    }
}

private struct DeskDropModifier: ViewModifier {
    let store: StudioStore
    let target: DeskDropTarget
    @State private var targeted = false
    func body(content: Content) -> some View {
        content.overlay {
            Desk.rounded(max(Desk.slideRadius, 6))
                .strokeBorder(Desk.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 3]))
                .opacity(targeted ? 1 : 0)
                .operatorFeedback(for: targeted)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }.onDrop(of: DeskDrag.accepted.map(\.identifier), isTargeted: $targeted) { providers in
            DeskMediaFiles.receive(providers, at: target, store: store)
        }
    }
}

enum SlideDropPosition {
    case before, media, after
}

@MainActor
@Observable
final class SlideDropPreview {
    struct Target: Equatable {
        let slideID: String
        let position: SlideDropPosition
        let insertion: Int?
    }

    private(set) var target: Target?
    #if os(macOS)
    @ObservationIgnored private var releaseCheck: Task<Void, Never>?
    #endif

    func show(slideID: String, at index: Int, position: SlideDropPosition) {
        let insertion = position == .media ? nil : index + (position == .after ? 1 : 0)
        let next = Target(slideID: slideID, position: position, insertion: insertion)
        if target != next { target = next }
        #if os(macOS)
        // AppKit can end a drag without SwiftUI delivering a matching exit to the last tile.
        if releaseCheck == nil {
            releaseCheck = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
                    guard let self else { return }
                    if NSEvent.pressedMouseButtons & 1 == 0 {
                        self.clear()
                        return
                    }
                }
            }
        }
        #endif
    }

    func leave(_ slideID: String) {
        if target?.slideID == slideID { clear() }
    }

    func clear() {
        target = nil
        #if os(macOS)
        releaseCheck?.cancel()
        releaseCheck = nil
        #endif
    }
}

private struct SlideDropDelegate: DropDelegate {
    let size: CGSize
    let axis: Axis
    let slideID: String
    let index: Int
    let preview: SlideDropPreview
    let finish: ([NSItemProvider], SlideDropPosition) -> Bool

    private func position(_ info: DropInfo) -> SlideDropPosition {
        let offset = axis == .horizontal ? info.location.x : info.location.y
        let length = axis == .horizontal ? size.width : size.height
        if info.hasItemsConforming(to: [DeskDrag.slide]) {
            return offset < length / 2 ? .before : .after
        }
        let edge = min(30, length * 0.22)
        if offset < edge { return .before }
        if offset >= length - edge { return .after }
        return .media
    }

    func dropEntered(info: DropInfo) {
        preview.show(slideID: slideID, at: index, position: position(info))
    }
    func dropExited(info: DropInfo) { preview.leave(slideID) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        preview.show(slideID: slideID, at: index, position: position(info))
        return DropProposal(operation: info.hasItemsConforming(to: [DeskDrag.slide]) ? .move : .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        preview.clear()
        return finish(info.itemProviders(for: DeskDrag.accepted), position(info))
    }
}

private struct SlideDropModifier: ViewModifier {
    let store: StudioStore
    let item: ServiceItem
    let index: Int
    let axis: Axis
    let columns: Int?
    let preview: SlideDropPreview
    @State private var size = CGSize.zero
    @Environment(\.operatorMotionEnabled) private var motionEnabled

    private var slideID: String { item.slides[index].id }

    func body(content: Content) -> some View {
        let offset = displacement
        content
            .animation(motionEnabled ? .easeInOut(duration: 0.16) : nil) { $0.offset(offset) }
            .contentShape(Rectangle())
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { size = $0 }
            .overlay { indicator.allowsHitTesting(false).accessibilityHidden(true) }
            .onDrop(of: DeskDrag.accepted, delegate: SlideDropDelegate(size: size, axis: axis, slideID: slideID,
                                                                      index: index, preview: preview, finish: receive))
            .onDisappear { preview.leave(slideID) }
    }

    private func rowBreak(at insertion: Int) -> Bool {
        guard let columns else { return false }
        return insertion > 0 && insertion < item.slides.count && insertion.isMultiple(of: columns)
    }

    private var displacement: CGSize {
        guard let insertion = preview.target?.insertion else { return .zero }
        let offset = CGFloat(OperatorAppearance.shared.number(.insertionSpacing)) / 2
        if let columns, rowBreak(at: insertion) {
            let row = index / columns
            let next = insertion / columns
            return CGSize(width: 0, height: row == next ? offset : row == next - 1 ? -offset : 0)
        }
        let delta = index == insertion ? offset : index + 1 == insertion ? -offset : 0
        return axis == .horizontal ? CGSize(width: delta, height: 0) : CGSize(width: 0, height: delta)
    }

    @ViewBuilder private var indicator: some View {
        if let target = preview.target, let insertion = target.insertion {
            if rowBreak(at: insertion) {
                if target.slideID == slideID { insertionLine(on: .vertical, before: target.position == .before) }
            } else if index == insertion {
                insertionLine(on: axis, before: true)
            } else if insertion == item.slides.count, index + 1 == insertion {
                insertionLine(on: axis, before: false)
            }
        } else if preview.target?.slideID == slideID {
            Desk.slideShape.strokeBorder(Desk.accent, lineWidth: 2)
        }
    }

    private func insertionLine(on axis: Axis, before: Bool) -> some View {
        let alignment: Alignment = axis == .horizontal ? (before ? .leading : .trailing) : (before ? .top : .bottom)
        return Capsule().fill(Desk.accent)
            .frame(width: axis == .horizontal ? 3 : nil, height: axis == .vertical ? 3 : nil)
            .padding(axis == .horizontal ? .vertical : .horizontal, 3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
    }

    private func receive(_ providers: [NSItemProvider], _ position: SlideDropPosition) -> Bool {
        let target: DeskDropTarget
        switch position {
        case .before:
            target = .insert(item: item.id, before: item.slides[index].id)
        case .after:
            let next = index + 1
            target = item.slides.indices.contains(next) ? .insert(item: item.id, before: item.slides[next].id) : .append(item.id)
        case .media:
            target = .background(item.slides[index].id)
        }
        return DeskMediaFiles.receive(providers, at: target, store: store)
    }
}

extension View {
    func deskMediaDrop(store: StudioStore, target: DeskDropTarget) -> some View {
        modifier(DeskDropModifier(store: store, target: target))
    }
    func deskSlideDrag(_ id: String) -> some View {
        onDrag { DeskDrag.provider(type: DeskDrag.slide, value: id) }
    }
    func deskSlideDrop(store: StudioStore, item: ServiceItem, index: Int, axis: Axis, columns: Int? = nil,
                       preview: SlideDropPreview) -> some View {
        modifier(SlideDropModifier(store: store, item: item, index: index, axis: axis, columns: columns, preview: preview))
    }
}
