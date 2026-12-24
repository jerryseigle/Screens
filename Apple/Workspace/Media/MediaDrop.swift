import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

enum DeskDropTarget {
    case background(String), append(String), library
    case insert(item: String, before: String)

    /// On a slide, or before or after it.
    init(item: ServiceItem, index: Int, position: SlideDropPosition) {
        switch position {
        case .before: self = .insert(item: item.id, before: item.slides[index].id)
        case .after:
            let next = index + 1
            self = item.slides.indices.contains(next) ? .insert(item: item.id, before: item.slides[next].id) : .append(item.id)
        case .media: self = .background(item.slides[index].id)
        }
    }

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
    static func receive(_ providers: [NSItemProvider], at target: DeskDropTarget, store: StudioStore,
                        preview: SlideDropPreview? = nil) -> Bool {
        guard !providers.isEmpty else {
            preview?.clear()
            return false
        }
        let serviceID = store.service.id
        // The gap stays open until the slide is in it, so the slides don't close and open again.
        preview?.hold()
        Task {
            defer { preview?.clear() }
            do {
                var records: [JSONRecord] = []
                for provider in providers { records.append(try await resolve(provider)) }
                preview?.carried = records.first?["slide_id"] as? String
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

    /// The slide picked up last. Every slide drag sets it as it starts, so it is the one in any slide drag.
    static var dragged: String?

    /// Whether the dragged slide is already in this place, on either side of itself, so dropping it changes nothing.
    static func isOwnPlace(index: Int, position: SlideDropPosition, in slideIDs: [String]) -> Bool {
        guard position != .media, let dragged, let own = slideIDs.firstIndex(of: dragged) else { return false }
        let insertion = index + (position == .after ? 1 : 0)
        return insertion == own || insertion == own + 1
    }

    private(set) var target: Target?
    /// A drop outside the slides adds to the end, where there is no place between slides to show, such as in an arrangement.
    private(set) var addsToEnd = false
    /// Where each slide on screen is, in the scrolling content's own space, so a drop beside the slides finds the nearest.
    @ObservationIgnored private var frames: [String: CGRect] = [:]
    /// Where the scrolling content is on the page.
    @ObservationIgnored var contentOrigin = CGPoint.zero
    /// The page is showing the place rather than a slide, so leaving the page is what clears it.
    @ObservationIgnored private var fromPage = false
    /// A drop has been let go and is being read, so the gap waits for it.
    @ObservationIgnored private var holding = false
    /// The slide being dropped, which tells a slide moved one place from the one it changed places with.
    @ObservationIgnored var carried: String?
    /// The presentation whose slides are showing. Choosing another one shows its slides at once, with nothing moving.
    @ObservationIgnored private(set) var shownItemID: String?
    /// How many times each slide has landed in a new place. A change plays its landing.
    private(set) var landings: [String: Int] = [:]
    /// The slides that landed last, which pass over the others on their way.
    private(set) var landed: Set<String> = []
    #if os(macOS)
    @ObservationIgnored private var releaseCheck: Task<Void, Never>?
    #endif

    func show(slideID: String, at index: Int, position: SlideDropPosition) {
        let insertion = position == .media ? nil : index + (position == .after ? 1 : 0)
        let next = Target(slideID: slideID, position: position, insertion: insertion)
        holding = false
        fromPage = false
        if addsToEnd { addsToEnd = false }
        if target != next { target = next }
        watchForRelease()
    }

    /// The place between slides nearest a point in the scrolling content. Past the last slide is the end.
    func nearest(to point: CGPoint, in item: ServiceItem, axis: Axis) -> (index: Int, position: SlideDropPosition)? {
        let shown = item.slides.enumerated().compactMap { index, slide in frames[slide.id].map { (index: index, frame: $0) } }
        guard let last = shown.last else { return nil }
        if last.index == item.slides.count - 1, point.y > last.frame.maxY { return (last.index, .after) }
        func gap(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { max(low - value, value - high, 0) }
        let closest = shown.min {
            let a = (gap(point.y, $0.frame.minY, $0.frame.maxY), gap(point.x, $0.frame.minX, $0.frame.maxX))
            let b = (gap(point.y, $1.frame.minY, $1.frame.maxY), gap(point.x, $1.frame.minX, $1.frame.maxX))
            return a < b
        }!
        let before = axis == .horizontal ? point.x < closest.frame.midX : point.y < closest.frame.midY
        return (closest.index, before ? .before : .after)
    }

    func place(_ frame: CGRect?, of slideID: String) { frames[slideID] = frame }

    func showOnPage(_ place: (index: Int, position: SlideDropPosition)?, in item: ServiceItem) {
        if let place {
            show(slideID: item.slides[place.index].id, at: place.index, position: place.position)
        } else {
            if target != nil { target = nil }
            if !addsToEnd { addsToEnd = true }
            holding = false
            watchForRelease()
        }
        fromPage = true
    }

    /// The dragged slide is over its own place, so nothing moves and nothing is marked.
    func rest() {
        holding = false
        if target != nil { target = nil }
        if addsToEnd { addsToEnd = false }
    }

    func leavePage() { if fromPage, !holding { clear() } }

    func hold() {
        holding = true
        #if os(macOS)
        releaseCheck?.cancel()
        releaseCheck = nil
        #endif
    }

    /// The slides changed: closes the gap and lands the ones that are new or moved.
    func settle(from old: SlideOrder, to new: SlideOrder) {
        shownItemID = new.itemID
        let moved = carried
        carried = nil
        clear()
        guard old.itemID == new.itemID, old.slideIDs != new.slideIDs else { return }
        var arrived: Set<String>
        if let moved, old.slideIDs.contains(moved), new.slideIDs.contains(moved),
           old.slideIDs.filter({ $0 != moved }) == new.slideIDs.filter({ $0 != moved }) {
            arrived = [moved]
        } else {
            arrived = []
            for case .insert(_, let id, _) in new.slideIDs.difference(from: old.slideIDs) { arrived.insert(id) }
        }
        landed = arrived
        for id in arrived { landings[id, default: 0] += 1 }
    }

    private func watchForRelease() {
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
        if !fromPage, !holding, target?.slideID == slideID { clear() }
    }

    func clear() {
        target = nil
        addsToEnd = false
        fromPage = false
        holding = false
        #if os(macOS)
        releaseCheck?.cancel()
        releaseCheck = nil
        #endif
    }
}

private struct SlideDropDelegate: DropDelegate {
    let size: CGSize
    let axis: Axis
    let slideIDs: [String]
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

    private var slideID: String { slideIDs[index] }

    private func staysPut(_ info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [DeskDrag.slide])
            && SlideDropPreview.isOwnPlace(index: index, position: position(info), in: slideIDs)
    }

    private func show(_ info: DropInfo) {
        if staysPut(info) { preview.rest() } else { preview.show(slideID: slideID, at: index, position: position(info)) }
    }

    func dropEntered(info: DropInfo) { show(info) }
    func dropExited(info: DropInfo) { preview.leave(slideID) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        show(info)
        return DropProposal(operation: info.hasItemsConforming(to: [DeskDrag.slide]) ? .move : .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        guard !staysPut(info) else {
            preview.clear()
            return true
        }
        return finish(info.itemProviders(for: DeskDrag.accepted), position(info))
    }
}

/// Takes a drop anywhere on the page that isn't on a slide, and puts it at the nearest place between slides.
private struct SlidePageDropDelegate: DropDelegate {
    let store: StudioStore
    let item: ServiceItem
    let axis: Axis
    /// An arrangement sets its own order, so new slides go to the end and slides aren't moved here.
    let arranged: Bool
    /// The drop's location is on the page rather than in the scrolling content.
    let onPage: Bool
    let preview: SlideDropPreview

    private func place(_ info: DropInfo) -> (index: Int, position: SlideDropPosition)? {
        guard !arranged else { return nil }
        let origin = onPage ? preview.contentOrigin : .zero
        return preview.nearest(to: CGPoint(x: info.location.x - origin.x, y: info.location.y - origin.y), in: item, axis: axis)
    }

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: DeskDrag.accepted) && !(arranged && info.hasItemsConforming(to: [DeskDrag.slide]))
    }
    private func staysPut(_ place: (index: Int, position: SlideDropPosition)?, _ info: DropInfo) -> Bool {
        guard let place, info.hasItemsConforming(to: [DeskDrag.slide]) else { return false }
        return SlideDropPreview.isOwnPlace(index: place.index, position: place.position, in: item.slides.map(\.id))
    }

    private func show(_ info: DropInfo) {
        let place = place(info)
        if staysPut(place, info) { preview.rest() } else { preview.showOnPage(place, in: item) }
    }

    func dropEntered(info: DropInfo) { show(info) }
    func dropExited(info: DropInfo) { preview.leavePage() }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard validateDrop(info: info) else { return DropProposal(operation: .forbidden) }
        show(info)
        return DropProposal(operation: info.hasItemsConforming(to: [DeskDrag.slide]) ? .move : .copy)
    }
    func performDrop(info: DropInfo) -> Bool {
        let place = place(info)
        guard !staysPut(place, info) else {
            preview.clear()
            return true
        }
        let target = place.map { DeskDropTarget(item: item, index: $0.index, position: $0.position) } ?? .append(item.id)
        return DeskMediaFiles.receive(info.itemProviders(for: DeskDrag.accepted), at: target, store: store, preview: preview)
    }
}

private struct SlidePageDropModifier: ViewModifier {
    static let contentSpace = "slide-drop-content", pageSpace = "slide-drop-page"
    let delegate: SlidePageDropDelegate

    func body(content: Content) -> some View {
        content.contentShape(Rectangle())
            .overlay {
                if delegate.onPage {
                    Desk.slideShape.strokeBorder(Desk.accent, lineWidth: 2).padding(6)
                        .opacity(delegate.preview.addsToEnd ? 1 : 0)
                        .operatorFeedback(for: delegate.preview.addsToEnd)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .onGeometryChange(for: CGPoint.self, of: { $0.frame(in: .named(Self.pageSpace)).origin }) {
                if !delegate.onPage { delegate.preview.contentOrigin = $0 }
            }
            .coordinateSpace(.named(delegate.onPage ? Self.pageSpace : Self.contentSpace))
            .onDrop(of: DeskDrag.accepted, delegate: delegate)
    }
}

/// The slides of a presentation in order.
struct SlideOrder: Equatable {
    let itemID: String
    let slideIDs: [String]
}

/// How slides move as one is dragged among them and put down.
enum SlideMotion {
    /// The slides beside the gap spring apart.
    static let push = Animation.spring(response: 0.34, dampingFraction: 0.62)
    /// Slides glide to their new places and settle.
    static let settle = Animation.spring(response: 0.42, dampingFraction: 0.74)

    /// How far the push reaches a slide this many places from the gap: all of it beside the gap, then fading.
    static func share(_ distance: Int) -> CGFloat {
        switch distance {
        case 0: 1
        case 1: 0.5
        case 2: 0.2
        default: 0
        }
    }
}

/// Goes on the slides' container: slides glide to their new places when one is added, moved or removed.
private struct SlideSettleModifier: ViewModifier {
    let item: ServiceItem
    let preview: SlideDropPreview
    @Environment(\.operatorMotionEnabled) private var motionEnabled

    func body(content: Content) -> some View {
        let order = SlideOrder(itemID: item.id, slideIDs: item.slides.map(\.id))
        content
            .animation(motionEnabled && preview.shownItemID == item.id ? SlideMotion.settle : nil, value: order)
            .onChange(of: order, initial: true) { old, new in preview.settle(from: old, to: new) }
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
        let push = push
        content
            .keyframeAnimator(initialValue: 1.0, trigger: motionEnabled ? preview.landings[slideID] ?? 0 : 0) { view, scale in
                view.scaleEffect(scale)
            } keyframes: { _ in
                // Lifted as it arrives, then put down.
                CubicKeyframe(axis == .horizontal ? 1.07 : 1.02, duration: 0.16)
                SpringKeyframe(1.0, duration: 0.5, spring: Spring(response: 0.36, dampingRatio: 0.55))
            }
            .animation(motionEnabled ? SlideMotion.push : nil) { $0.scaleEffect(push.scale).offset(push.offset) }
            .contentShape(Rectangle())
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(SlidePageDropModifier.contentSpace)) }) {
                size = $0.size
                preview.place($0, of: slideID)
            }
            .overlay {
                indicator.animation(motionEnabled ? .easeOut(duration: 0.16) : nil, value: preview.target)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .onDrop(of: DeskDrag.accepted, delegate: SlideDropDelegate(size: size, axis: axis, slideIDs: item.slides.map(\.id),
                                                                      index: index, preview: preview, finish: receive))
            .onDisappear {
                preview.leave(slideID)
                preview.place(nil, of: slideID)
            }
            .transition(.scale(scale: 0.8).combined(with: .opacity))
            .zIndex(preview.landed.contains(slideID) ? 1 : 0)
    }

    private func rowBreak(at insertion: Int) -> Bool {
        guard let columns else { return false }
        return insertion > 0 && insertion < item.slides.count && insertion.isMultiple(of: columns)
    }

    /// Where the gap pushes this slide. The slides beside it move the most and draw in a little, and the push fades
    /// along the row.
    private var push: (offset: CGSize, scale: CGFloat) {
        guard let insertion = preview.target?.insertion else { return (.zero, 1) }
        let spacing = CGFloat(OperatorAppearance.shared.number(.insertionSpacing)) / 2
        guard spacing > 0 else { return (.zero, 1) }
        if let columns, rowBreak(at: insertion) {
            let row = index / columns, next = insertion / columns
            guard row == next || row == next - 1 else { return (.zero, 1) }
            return (CGSize(width: 0, height: row == next ? spacing : -spacing), 0.97)
        }
        if let columns {
            // At the very end the gap is after the last slide, in that slide's row.
            let row = min(insertion, item.slides.count - 1) / columns
            guard index / columns == row else { return (.zero, 1) }
        }
        let after = index >= insertion
        let share = SlideMotion.share(after ? index - insertion : insertion - 1 - index)
        let length = axis == .horizontal ? size.width : size.height
        let distance = min(spacing, length * 0.25) * share * (after ? 1 : -1)
        let scale = 1 - (axis == .horizontal ? 0.05 : 0.015) * share
        return (axis == .horizontal ? CGSize(width: distance, height: 0) : CGSize(width: 0, height: distance), scale)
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
            .frame(width: axis == .horizontal ? 4 : nil, height: axis == .vertical ? 4 : nil)
            .padding(axis == .horizontal ? .vertical : .horizontal, 3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .transition(.scale(scale: 0.3).combined(with: .opacity))
    }

    private func receive(_ providers: [NSItemProvider], _ position: SlideDropPosition) -> Bool {
        DeskMediaFiles.receive(providers, at: DeskDropTarget(item: item, index: index, position: position), store: store, preview: preview)
    }
}

extension View {
    func deskMediaDrop(store: StudioStore, target: DeskDropTarget) -> some View {
        modifier(DeskDropModifier(store: store, target: target))
    }
    /// Takes drops beside the slides. It goes on the scrolling content and, with `onPage`, on the page around it, because
    /// the scrolling content has the pointer to itself.
    func deskSlidePageDrop(store: StudioStore, item: ServiceItem, axis: Axis, arranged: Bool, onPage: Bool = false, preview: SlideDropPreview) -> some View {
        modifier(SlidePageDropModifier(delegate: SlidePageDropDelegate(store: store, item: item, axis: axis, arranged: arranged, onPage: onPage, preview: preview)))
    }
    /// Slides glide to their new places and settle. It goes on the container of slides that take drops.
    func deskSlideSettle(item: ServiceItem, preview: SlideDropPreview) -> some View {
        modifier(SlideSettleModifier(item: item, preview: preview))
    }
    func deskSlideDrag(_ id: String) -> some View {
        onDrag {
            SlideDropPreview.dragged = id
            return DeskDrag.provider(type: DeskDrag.slide, value: id)
        }
    }
    func deskSlideDrop(store: StudioStore, item: ServiceItem, index: Int, axis: Axis, columns: Int? = nil,
                       preview: SlideDropPreview) -> some View {
        modifier(SlideDropModifier(store: store, item: item, index: index, axis: axis, columns: columns, preview: preview))
    }
}
