#if os(macOS)
import AppKit
import SwiftUI

/// The catalog is independent of the booth selection. Looking at another song on a phone
/// never opens it in the Mac operator's workspace.
@MainActor
final class WebRemoteCatalog {
    private struct SlideAddress: Hashable {
        var serviceID: String?
        var itemID: String
        var slideID: String
    }

    private struct Preview {
        var token: String
        var slide: StudioSlide
        var kind: ItemKind
        var media: [MediaAsset]
    }

    private var previousServices: [ServicePlan] = []
    private var previousLibrary: [LibraryPresentation] = []
    private var previews: [SlideAddress: Preview] = [:]
    private var tokenIndex: [String: SlideAddress] = [:]
    private let images = NSCache<NSString, NSData>()
    private(set) var services: [JSONRecord] = []
    private(set) var library: [JSONRecord] = []

    init() { images.totalCostLimit = 24 * 1024 * 1024 }

    func refresh(from store: StudioStore) {
        let plans = store.scheduledServices
        let saved = store.savedPresentations
        guard plans != previousServices || saved != previousLibrary else { return }
        var refreshed: [SlideAddress: Preview] = [:]
        var tokens: [String: SlideAddress] = [:]

        func record(item: ServiceItem, id: String, serviceID: String?, media: [String: MediaAsset]) -> JSONRecord {
            let slides = item.slides.map { slide -> JSONRecord in
                let address = SlideAddress(serviceID: serviceID, itemID: id, slideID: slide.id)
                // Asset IDs are content hashes. If a photo or movie changes, its slide reference changes too.
                let preview: Preview
                if let current = previews[address], current.slide == slide, current.kind == item.kind {
                    preview = current
                } else {
                    preview = Preview(token: UUID().uuidString, slide: slide, kind: item.kind,
                                      media: slide.referencedMedia.compactMap { media[$0] })
                }
                refreshed[address] = preview
                tokens[preview.token] = address
                return ["id": slide.id, "label": slide.label, "text": slide.text,
                        "thumbnail": "/api/thumbnail/" + preview.token]
            }
            var result: JSONRecord = ["id": id, "title": item.title, "kind": item.kind.rawValue,
                                      "section": item.section, "slides": slides]
            result["serviceId"] = serviceID
            return result
        }

        func assets(_ media: [MediaAsset]) -> [String: MediaAsset] {
            Dictionary(uniqueKeysWithValues: media.map { ($0.id, $0) })
        }

        library = saved.map { record(item: $0.item, id: $0.id, serviceID: nil, media: assets($0.media)) }
        services = plans.map { plan in
            let media = assets(plan.media)
            let items = plan.items.map { record(item: $0, id: $0.id, serviceID: plan.id, media: media) }
            library.append(contentsOf: items)
            return ["id": plan.id, "name": plan.title, "items": items]
        }
        previews = refreshed
        tokenIndex = tokens
        previousServices = plans
        previousLibrary = saved
    }

    func thumbnail(_ path: String) throws -> Data {
        let prefix = "/api/thumbnail/"
        guard path.hasPrefix(prefix) else { throw StudioError("Slide preview not found.") }
        let token = String(path.dropFirst(prefix.count))
        guard let address = tokenIndex[token], let preview = previews[address] else {
            throw StudioError("This slide preview has changed. Refresh the remote.")
        }
        if let cached = images.object(forKey: token as NSString) { return cached as Data }

        let slide = preview.slide
        let background = preview.media.first { $0.id == slide.backgroundMediaID }
        let canvas = SlideCanvas(slide: slide, media: background, showTransparency: true, emphasizesSongLyrics: preview.kind == .song)
            .environment(\.slideObjectMedia, preview.media)
            .environment(\.capturesDeskMedia, true)
            .environment(\.moviePosterOnly, true)
            .environment(\.colorScheme, .dark)
            .frame(width: 448, height: 252)
            .background(Color.black)
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 1
        renderer.isOpaque = true
        guard let image = renderer.cgImage,
              let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.84]) else {
            throw StudioError("Screens could not draw this slide preview.")
        }
        images.setObject(jpeg as NSData, forKey: token as NSString, cost: jpeg.count)
        return jpeg
    }
}
#endif
