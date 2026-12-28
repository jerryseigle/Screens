import AVFoundation
import Foundation
import ImageIO
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Looks at the images and videos in the service: reads the words on them, then asks the computer's own AI what they show.
/// An image never leaves this computer, whichever AI Director uses. Reading words works on every computer; saying what an
/// image shows needs Apple Intelligence on macOS 27 or iOS 27.
@MainActor
final class PictureReader {
    static let shared = PictureReader()

    private struct Seen { var words: String; var shows: String? }
    /// What has been read, by the media's ID and size, so a replaced file is read again.
    private var seen: [String: Seen] = [:]
    /// Files that couldn't be opened, which aren't tried again until they change.
    private var unreadable: Set<String> = []
    private var looking: Task<Void, Never>?
    private var wanted: [MediaAsset] = []

    static var canDescribe: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 27, iOS 27, *) { return SystemLanguageModel.default.isAvailable && SystemLanguageModel.default.capabilities.contains(.vision) }
        #endif
        return false
    }

    private func key(_ asset: MediaAsset) -> String { "\(asset.id) \(asset.data.count) \(asset.path ?? "")" }

    /// What is known so far.
    func pictures(in service: ServicePlan) -> SlidePictures {
        SlidePictures(readings: service.media.reduce(into: [:]) { result, asset in
            if let seen = seen[key(asset)] { result[asset.id] = .init(words: seen.words, shows: seen.shows ?? "") }
        })
    }

    /// Reads the media on the service's slides in the background, and says when there is more to know: once for the words,
    /// which are quick, and once for what the images show. Anything added since is read on the next call.
    func look(at service: ServicePlan, changed: @escaping () -> Void) {
        let used = Set(service.items.flatMap { item in item.slides.filter { !$0.isDisabled && SlidePictures.count(on: $0, in: item) }.flatMap(SlidePictures.media) })
        wanted = service.media.filter { used.contains($0.id) && $0.isAvailable }
        guard looking == nil, wanted.contains(where: isUnread) else { return }
        looking = Task { [weak self] in
            while let self, self.wanted.contains(where: self.isUnread) {
                var found = false
                for asset in self.wanted where self.seen[self.key(asset)] == nil { found = await self.readWords(asset) || found }
                if found { changed() }
                found = false
                for asset in self.wanted where self.isUnread(asset) {
                    // Understanding what is being said comes first.
                    while DirectorMind.shared.isBusy { try? await Task.sleep(for: .seconds(0.3)) }
                    found = await self.describe(asset) || found
                }
                if found { changed() }
            }
            self?.looking = nil
        }
    }

    private func isUnread(_ asset: MediaAsset) -> Bool {
        let key = key(asset)
        guard !unreadable.contains(key) else { return false }
        guard let seen = seen[key] else { return true }
        // Words say what an image is about, so only one with hardly any is looked at further.
        return seen.shows == nil && Self.canDescribe && HeardWords.normalized(seen.words).count < 3
    }

    @discardableResult
    private func readWords(_ asset: MediaAsset) async -> Bool {
        let key = key(asset)
        guard !unreadable.contains(key), let image = await Self.picture(of: asset) else { unreadable.insert(key); return false }
        let words = await Task.detached(priority: .utility) { Self.words(in: image) }.value
        seen[key] = Seen(words: words)
        return !words.isEmpty
    }

    @discardableResult
    private func describe(_ asset: MediaAsset) async -> Bool {
        let key = key(asset)
        guard let image = await Self.picture(of: asset) else { unreadable.insert(key); return false }
        // One it can't describe isn't asked about again.
        let shows = await Self.shown(in: image) ?? ""
        seen[key]?.shows = shows
        return !shows.isEmpty
    }

    // MARK: Looking

    /// The image, or a frame from the middle of a video, because many begin in black.
    private nonisolated static func picture(of asset: MediaAsset) async -> CGImage? {
        await Task.detached(priority: .utility) { () -> CGImage? in
            if asset.isMovie {
                guard (try? asset.prepareMovie()) != nil else { return nil }
                let movie = AVURLAsset(url: asset.movieURL), generator = AVAssetImageGenerator(asset: movie)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 1600, height: 1600)
                guard let length = try? await movie.load(.duration) else { return nil }
                return try? await generator.image(at: CMTimeMultiplyByFloat64(length, multiplier: 0.5)).image
            }
            let copy = asset.data.isEmpty ? asset.cloudCopy : nil
            guard let source = copy.map({ CGImageSourceCreateWithURL($0 as CFURL, nil) }) ?? CGImageSourceCreateWithData(asset.data as CFData, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1600] as CFDictionary)
        }.value
    }

    private nonisolated static func words(in image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        // Small print, such as a flyer's address, isn't what it is about.
        request.minimumTextHeight = 0.025
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return "" }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence >= 0.4 }.map(\.string)
        return lines.joined(separator: "\n").split(separator: " ").prefix(80).joined(separator: " ")
    }

    private static func shown(in image: CGImage) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 27, iOS 27, *), canDescribe {
            let session = LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations), instructions: "You describe pictures shown on a church's screens.")
            let answer = try? await session.respond(options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 40)) {
                "Say in at most eight words what this picture shows."
                Attachment(image)
            }.content
            return answer?.trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
        }
        #endif
        return nil
    }

    // MARK: Command

    func register(in store: StudioStore) {
        store.registerNativeAsyncTool(name: "look_at_images", description: "Look at images and videos in the media library: the words on each, and what it shows. Use it to find media by what is in it, such as a sunset, or to know what a slide that is only an image says. Director reads the service's images the same way by itself. They are read on this computer and never sent anywhere.",
                                      inputs: CommandField.structure([CommandField("media_ids", "array", "Which ones, by media ID. Without it, all of them, a few new ones at a time.", required: false, items: ["type": "string"])]),
                                      outputSchema: CommandField.structure([
                                        CommandField("images", "array", "Each one's media_id, name, words, shows (what it shows, where this computer can tell) and the titles of the presentations it is in.", items: ["type": "object"]),
                                        CommandField("remaining", "integer", "How many haven't been looked at yet. Run it again for more."),
                                        CommandField("can_describe", "boolean", "This computer can say what an image shows, not only read its words.")
                                      ]), readOnly: true) { [self, weak store] args in
            guard let store else { throw StudioError("Screens isn't ready.") }
            let ids = args["media_ids"] as? [String]
            if let unknown = ids?.first(where: { id in !store.service.media.contains { $0.id == id } }) { throw StudioError("There is no media with the ID \(unknown).") }
            @MainActor func isNew(_ asset: MediaAsset) -> Bool {
                asset.isAvailable && !unreadable.contains(key(asset)) && (seen[key(asset)] == nil || seen[key(asset)]?.shows == nil && Self.canDescribe)
            }
            let media = store.service.media.filter { ids?.contains($0.id) ?? true }
            for asset in media.filter(isNew).prefix(12) {
                if seen[key(asset)] == nil { await readWords(asset) }
                if seen[key(asset)] != nil, Self.canDescribe { await describe(asset) }
            }
            let known = media.filter { seen[key($0)] != nil }
            return ["images": known.map { asset -> JSONRecord in
                let used = store.service.items.filter { $0.slides.contains { SlidePictures.media(on: $0).contains(asset.id) } }.map(\.title)
                return ["media_id": asset.id, "name": asset.name, "words": seen[key(asset)]?.words ?? "", "shows": seen[key(asset)]?.shows ?? "", "used_in": used]
            }, "remaining": media.filter(isNew).count, "can_describe": Self.canDescribe]
        }
    }
}
