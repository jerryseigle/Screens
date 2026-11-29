import Foundation

/// Content the operator is preparing. Preparing a draft never changes a live output.
struct LiveComposerDraft {
    let channel: LiveChannel
    var text = ""
    var slideID = ""
    var mediaID = ""
    var photoID = ""
    var audioID = ""
    var volume = 1.0

    static func presentations(for channel: LiveChannel, in service: ServicePlan) -> [ServiceItem] {
        let announcements = service.items.filter { $0.kind == .announcement }
        return channel == .announcement && !announcements.isEmpty ? announcements : service.items
    }

    @MainActor
    init(channel: LiveChannel, store: StudioStore) {
        self.channel = channel
        let slides = Self.presentations(for: channel, in: store.service).flatMap(\.slides)
        slideID = store.selectedSlide.flatMap { selected in slides.first { $0.id == selected.id }?.id } ?? slides.first?.id ?? ""
        mediaID = MediaLibraryItem.playingID(on: store.selectedOutput) ?? ""
    }

    @MainActor
    mutating func update(_ args: JSONRecord, store: StudioStore) throws {
        let allowed: Set<String>
        switch channel {
        case .overlay: allowed = ["text", "image_id"]
        case .message, .stage: allowed = ["text"]
        case .announcement, .slide: allowed = ["slide_id"]
        case .media: allowed = ["media_id"]
        case .audio: allowed = ["audio_id", "volume"]
        }
        guard Set(args.keys).isSubset(of: allowed) else { throw StudioError("Choose fields appropriate to the prepared channel.") }
        if let value = args["slide_id"] as? String {
            guard value.isEmpty || Self.presentations(for: channel, in: store.service).contains(where: { $0.slides.contains(where: { $0.id == value }) }) else {
                throw StudioError("Choose a slide available in this channel.")
            }
            slideID = value
        }
        if let value = args["media_id"] as? String {
            guard value.isEmpty || MediaLibraryItem.items(in: store.service).contains(where: { $0.id == value }) else { throw StudioError("Choose a media bin item.") }
            mediaID = value
        }
        if let value = args["image_id"] as? String {
            guard value.isEmpty || store.service.media.contains(where: { $0.id == value && $0.mimeType.hasPrefix("image/") }) else { throw StudioError("Choose an image in the service.") }
            photoID = value
        }
        if let value = args["audio_id"] as? String {
            guard value.isEmpty || OutputAudio.shared.clips.contains(where: { $0.id == value }) else { throw StudioError("Choose an imported audio clip.") }
            audioID = value
        }
        if let value = args["volume"] as? NSNumber { volume = value.doubleValue }
        if let value = args["text"] as? String { text = value }
    }

    @MainActor
    func sendAction(in store: StudioStore) -> (name: String, args: JSONRecord)? {
        guard let id = store.selectedOutput?.id else { return nil }
        switch channel {
        case .overlay where !photoID.isEmpty:
            guard store.service.media.contains(where: { $0.id == photoID && $0.mimeType.hasPrefix("image/") }) else { return nil }
            return ("show_output_overlay_image", ["output_id": id, "media_id": photoID])
        case .overlay, .message, .stage:
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return ("show_output_text", ["output_id": id, "text": text, "channel": channel.rawValue])
        case .slide, .announcement:
            guard Self.presentations(for: channel, in: store.service).contains(where: { $0.slides.contains(where: { $0.id == slideID }) }) else { return nil }
            if channel == .slide { return ("show_slide", ["output_id": id, "slide_id": slideID]) }
            return ("show_output_slide_channel", ["output_id": id, "slide_id": slideID, "channel": channel.rawValue])
        case .media:
            guard let entry = MediaLibraryItem.items(in: store.service).first(where: { $0.id == mediaID }) else { return nil }
            return ("show_media", entry.playbackFields(on: id))
        case .audio:
            guard OutputAudio.shared.clips.contains(where: { $0.id == audioID }) else { return nil }
            return ("play_output_audio", ["output_id": id, "audio_id": audioID, "volume": volume])
        }
    }
}
