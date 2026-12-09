import Foundation

/// A layer of what a display shows, each with its own clear button. The stage message is not a layer: it is a private
/// note to the stage that stays up through every clear until it is hidden.
enum LiveChannel: String, CaseIterable, Identifiable, Codable {
    /// Bottom to top under the clear buttons: Video (cameras and capture cards) sits under Media, as ProPresenter's
    /// Video Input layer does.
    case slide, media, video, overlay, message, announcement, audio
    var id: Self { self }

    var title: String {
        switch self {
        case .slide: return "Slide"
        case .media: return "Media"
        case .video: return "Video"
        case .overlay: return "Overlays"
        case .message: return "Messages"
        case .announcement: return "Announcements"
        case .audio: return "Audio"
        }
    }
    var symbol: String {
        switch self {
        case .slide: return "rectangle.on.rectangle"
        case .media: return "photo"
        case .video: return "video"
        case .overlay: return "square.2.layers.3d"
        case .message: return "text.bubble"
        case .announcement: return "megaphone"
        case .audio: return "waveform"
        }
    }
}

/// Each output owns its own live components. None is restored when relaunching Screens.
struct OutputChannels: Codable, Equatable {
    var media: LiveCue?
    var mediaSourceSlideID: String?
    var clearingMedia: MediaClear?
    var overlayText: String?
    var overlayImage: MediaAsset?
    var message: String?
    var announcement: LiveCue?
    /// The stage message: a private note shown only on stage screens. Clearing layers leaves it up.
    var stage: String?
    var audio: String?
    /// Saved overlays on screen, bottom to top.
    var overlays: [ActiveOverlay]?
    /// How a message from a template looks, and which template it came from.
    var messageStyle: MessageStyle?
    var messageID: String?
    var messageShownAt: Date?
    var messageAutoHide: Double?
    /// The stage message flashes to catch the eye.
    var stageFlash: Bool?
    /// When the stage message went up, so a stage screen can say how long it has been showing.
    var stageShownAt: Date?
    /// A camera, capture card, NDI source or app window on the Video layer, the lowest picture on the display.
    var video: LiveCue?
    /// The Video layer is fading out after being cleared.
    var clearingVideo: MediaClear?

    /// What is left after every layer is cleared: only the stage message, which stays up until it is hidden.
    var keepingStageMessage: OutputChannels? {
        guard let stage else { return nil }
        return OutputChannels(stage: stage, stageFlash: stageFlash, stageShownAt: stageShownAt)
    }
}

struct MediaClear: Codable, Equatable {
    let takeID: String
    let beganAt: Date
    let transition: TransitionSpec?
}

extension StudioOutput {
    var visibleMedia: LiveCue? { channels?.media }
    var visibleForeground: LiveCue? {
        guard let live, !live.backgroundOnly else { return nil }
        let hasContent = live.slide.objects.contains { object in
            guard object.hidden != true, (object.opacity ?? 1) > 0 else { return false }
            switch object.elementKind {
            case .text:
                // A clock or date fills itself in while the slide is on screen.
                let clock = object.style?.text("linked_text").flatMap(LinkedText.init(rawValue:))?.isClock == true
                if clock || object.text.contains(where: { !$0.isWhitespace }) { return true }
                let style = object.styling
                let fill = style.choice("fill_style", style.text("fill_color") == nil ? ObjectFillKind.none : .solid)
                return (!style.flag("lines_only") && fill != .none && (style.number("fill_opacity") ?? 1) > 0)
                    || (style.number("stroke_width") ?? 0) > 0
            case .image, .video: return live.objectMedia?.contains { $0.id == object.mediaID } == true
            default: return true
            }
        }
        return hasContent ? live : nil
    }
    var contentSummary: String {
        if isActive(.announcement) { return "Announcement" }
        if isActive(.slide) { return isActive(.media) ? "Slide + media" : isActive(.video) ? "Slide + video" : "Slide only" }
        if isActive(.media) { return "Media only" }
        return LiveChannel.allCases.first(where: isActive)?.title ?? "Send content"
    }
    var hasContent: Bool { LiveChannel.allCases.contains(where: isActive) }
    func isActive(_ channel: LiveChannel) -> Bool {
        switch channel {
        case .slide: return visibleForeground != nil
        case .media: return visibleMedia != nil
        case .video: return channels?.video != nil
        case .overlay: return channels?.overlayText != nil || channels?.overlayImage != nil || channels?.overlays?.isEmpty == false
        case .message: return channels?.message != nil
        case .announcement: return channels?.announcement != nil
        case .audio: return channels?.audio != nil
        }
    }
    var channelRecord: JSONRecord {
        var result: JSONRecord = ["active": LiveChannel.allCases.filter(isActive).map(\.rawValue)]
        result["overlay_text"] = channels?.overlayText
        result["overlay_media_id"] = channels?.overlayImage?.id
        result["overlay_ids"] = channels?.overlays?.map(\.overlayID)
        result["message"] = channels?.message
        result["message_id"] = channels?.messageID
        result["announcement_slide_id"] = channels?.announcement?.slide.id
        result["announcement_transition"] = channels?.announcement?.transitionOverrides?.slide?.record
        result["slide_transition"] = visibleForeground?.transitionOverrides?.slide?.record
        result["media_slide_id"] = channels?.mediaSourceSlideID
        if let cue = visibleMedia {
            result["media_transition"] = cue.transitionOverrides?.media?.record
            if let media = cue.backgroundMedia { result["media_id"] = media.id }
            else { result["media_theme"] = cue.slide.theme.rawValue }
        }
        if let source = channels?.video?.liveSource {
            result["video_source"] = source.fillID
            result["video_input_id"] = source.inputID
        }
        result["stage_message"] = channels?.stage
        result["audio_id"] = channels?.audio
        return result
    }
    mutating func clear(_ channel: LiveChannel) {
        guard isActive(channel) else { return }
        switch channel {
        case .slide:
            if visibleMedia == nil {
                live = nil
            } else if live?.backgroundOnly == false {
                live?.backgroundOnly = true
                live?.restoreTextOnStep = true
            }
        case .media:
            if let media = visibleMedia {
                channels?.clearingMedia = MediaClear(takeID: media.takeID, beganAt: Date(), transition: media.transitionOverrides?.media)
            }
            channels?.media = nil
            channels?.mediaSourceSlideID = nil
            if live?.backgroundOnly == true { live = nil } else { live?.mediaHidden = true }
        case .video:
            if let video = channels?.video {
                channels?.clearingVideo = MediaClear(takeID: video.takeID, beganAt: Date(), transition: video.transitionOverrides?.media)
            }
            channels?.video = nil
        case .overlay:
            channels?.overlayText = nil
            channels?.overlayImage = nil
            channels?.overlays = nil
        case .message:
            channels?.message = nil
            channels?.messageStyle = nil
            channels?.messageID = nil
            channels?.messageShownAt = nil
            channels?.messageAutoHide = nil
        case .announcement:
            if announcementPlayback?.takeID == channels?.announcement?.takeID { announcementPlayback = nil }
            channels?.announcement = nil
        case .audio: channels?.audio = nil
        }
    }

    /// Clear All: every layer goes, and the stage message stays up, since only Hide takes it down.
    mutating func clearEveryLayer() {
        live = nil
        channels = channels?.keepingStageMessage
        announcementPlayback = nil
    }

    var stageMessage: String? { channels?.stage }
    /// A stage screen shows a stage layout instead of the audience picture, and is the only kind of display that
    /// shows the stage message.
    var isStageScreen: Bool { look?.stageLayoutID != nil }

    var withoutStageMessage: StudioOutput {
        var copy = self
        copy.channels?.stage = nil
        copy.channels?.stageFlash = nil
        copy.channels?.stageShownAt = nil
        return copy
    }

    mutating func showStageMessage(_ text: String, flash: Bool) {
        var layers = channels ?? OutputChannels()
        if layers.stage != text { layers.stageShownAt = Date() }
        layers.stage = text
        layers.stageFlash = flash ? true : nil
        channels = layers
    }

    mutating func hideStageMessage() {
        channels?.stage = nil
        channels?.stageFlash = nil
        channels?.stageShownAt = nil
    }

    mutating func playMedia(_ cue: LiveCue, sourceSlideID: String?) {
        var channels = channels ?? OutputChannels()
        channels.media = cue
        channels.mediaSourceSlideID = sourceSlideID
        channels.clearingMedia = nil
        self.channels = channels
        live?.mediaHidden = nil
    }

    /// Puts a camera, capture card, NDI source or window on the Video layer, under any media.
    mutating func playVideo(_ cue: LiveCue) {
        var layers = channels ?? OutputChannels()
        layers.video = cue
        layers.clearingVideo = nil
        channels = layers
    }

    mutating func takeAnnouncement(_ cue: LiveCue) {
        var layers = channels ?? OutputChannels()
        layers.announcement = cue
        channels = layers
    }
}

extension StudioSession {
    func mediaCue(assetID: String?, theme: SlideTheme?) throws -> LiveCue {
        let asset: MediaAsset?
        let slide: StudioSlide
        switch (assetID, theme) {
        case (let id?, nil):
            guard let source = service.media.first(where: { $0.id == id }) else {
                throw StudioError("This media is missing from the service.")
            }
            asset = source
            slide = StudioSlide(label: source.name, theme: .ink, objects: [], backgroundMediaID: id)
        case (nil, let theme?):
            asset = nil
            slide = StudioSlide(label: theme.rawValue.capitalized, theme: theme, objects: [])
        default: throw StudioError("Choose one library asset or built-in Media design.")
        }
        return LiveCue(itemID: service.id, itemTitle: slide.label, slide: slide, backgroundOnly: true,
                       backgroundMedia: asset, transitionOverrides: asset?.transition.map { CueTransitionOverrides(media: $0) })
    }

    func snapshot(item: ServiceItem, slide: StudioSlide, backgroundOnly: Bool) -> LiveCue {
        let objectIDs = Set(slide.objects.flatMap(\.referencedMediaIDs))
        let media = service.media.first { $0.id == slide.backgroundMediaID }
        let transitions = CueTransitionOverrides(
            slide: slide.resolvedTransition(for: .slide, in: item, asset: media),
            media: slide.hasAssignedMedia ? slide.resolvedTransition(for: .media, in: item, asset: media) : nil)
        return LiveCue(
            serviceID: service.id, itemID: item.id, itemTitle: item.title,
            slide: slide.resolvingLinkedText(presentation: item, serviceTitle: service.title), backgroundOnly: backgroundOnly,
            backgroundMedia: media, objectMedia: objectIDs.isEmpty ? nil : service.media.filter { objectIDs.contains($0.id) },
            transitionOverrides: transitions.nonempty, itemKind: item.kind)
    }
}

extension PresentationCommands {
    static let channelStateSchema = CommandField.structure([
        CommandField("active", "array", "Channels currently contributing to this output.", items: ["type": "string"]),
        CommandField("overlay_text", "string", "Persistent overlay text.", required: false),
        CommandField("overlay_media_id", "string", "Persistent image overlay.", required: false),
        CommandField("overlay_ids", "array", "Saved overlays on screen, from list_overlays.", required: false, items: ["type": "string"]),
        CommandField("message", "string", "Audience message.", required: false),
        CommandField("message_id", "string", "Message template the message came from.", required: false),
        CommandField("announcement_slide_id", "string", "Independent announcement slide.", required: false),
        CommandField("announcement_transition", schema: transitionSpecSchema, required: false),
        CommandField("slide_transition", schema: transitionSpecSchema, required: false),
        CommandField("media_slide_id", "string", "Source slide when Media was triggered from a slide.", required: false),
        CommandField("media_transition", schema: transitionSpecSchema, required: false),
        CommandField("media_id", "string", "Library asset currently playing on the Media layer.", required: false),
        CommandField("media_theme", "string", "Built-in design currently playing on the Media layer.", required: false),
        CommandField("video_source", "string", "Camera, capture card, NDI source or window on the Video layer, from list_live_sources.", required: false),
        CommandField("video_input_id", "string", "The video input from get_inputs on the Video layer, when it came from one.", required: false),
        CommandField("stage_message", "string", "The stage message on this display. It is not a layer: clearing leaves it up, and hide_stage_message takes it down.", required: false),
        CommandField("audio_id", "string", "Playing audio clip.", required: false)
    ])
    static let channelCommands: [CommandDefinition] = [
        CommandDefinition(
            "show_media", "Play a library asset or built-in design immediately on one output's Media layer. Supply exactly one of media_id and theme. The current slide and service selection are preserved.",
            [outputID, CommandField("media_id", "string", "Asset from list_media.", required: false), theme()], result: ack
        ) { state, args in
            let i = try state.session.outputIndex(args.string("output_id"))
            let cue = try state.session.mediaCue(assetID: args.raw["media_id"] as? String, theme: SlideTheme(rawValue: args.string("theme")))
            state.session.outputs[i].playMedia(cue, sourceSlideID: nil)
            return ["ok": true]
        },
        CommandDefinition(
            "clear_output_channel",
            "Clear only the named channel on this display. All other channels and displays keep playing.",
            [
                outputID, CommandField("channel", "string", "Output channel.", choices: LiveChannel.allCases.map(\.rawValue))
            ], result: ack
        ) { state, args in
            let index = try state.session.outputIndex(args.string("output_id"))
            // Macros saved when the stage message had a layer button still take it down.
            if args.string("channel") == "stage" { state.session.outputs[index].hideStageMessage(); return ["ok": true] }
            guard let channel = LiveChannel(rawValue: args.string("channel")) else {
                throw StudioError("Select a valid channel.")
            }
            state.session.outputs[index].clear(channel)
            return ["ok": true]
        },
        CommandDefinition(
            "show_output_text", "Show corner text (overlay) or an audience message on the specified display. For a private note to the stage, use show_stage_message.",
            [
                outputID, CommandField("channel", "string", "Destination channel.", choices: ["overlay", "message"]),
                CommandField("text", "string", "The text to show.")
            ], result: ack
        ) { state, args in
            let index = try state.session.outputIndex(args.string("output_id"))
            var channels = state.session.outputs[index].channels ?? OutputChannels()
            let text = args.string("text").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= 2000 else { throw StudioError("Enter between 1 and 2,000 characters.") }
            switch args.string("channel") {
            case "overlay":
                channels.overlayImage = nil
                channels.overlayText = text
            default: channels.message = text
            }
            state.session.outputs[index].channels = channels
            return ["ok": true]
        },
        CommandDefinition(
            "show_output_overlay_image", "Keep a service photo or logo in the top corner over this display's slides.",
            [outputID, mediaID], result: ack
        ) { state, args in
            let index = try state.session.outputIndex(args.string("output_id"))
            guard let image = state.session.service.media.first(where: { $0.id == args.string("media_id") && !$0.isMovie })
            else {
                throw StudioError("Choose an image in this service.")
            }
            var channels = state.session.outputs[index].channels ?? OutputChannels()
            channels.overlayImage = image
            channels.overlayText = nil
            state.session.outputs[index].channels = channels
            return ["ok": true]
        },
        CommandDefinition(
            "show_output_slide_channel",
            "Send a slide to a specific layer on one display, overriding its usual destination. An announcement leaves primary Slide and Media untouched.",
            [
                outputID, slideID, CommandField("channel", "string", "Channel to change.", choices: ["announcement", "media", "slide"])
            ], result: ack
        ) { state, args in
            let destination = args.string("channel")
            if destination == "slide" {
                try state.session.take(slideID: args.string("slide_id"), outputID: args.string("output_id"), backgroundOnly: false, forceSlide: true)
                return ["ok": true]
            }
            let i = try state.session.outputIndex(args.string("output_id"))
            let p = try state.session.slideLocation(args.string("slide_id"))
            let item = state.session.service.items[p.item]
            let mediaOnly = destination == "media"
            let slide = item.slides[p.slide]
            var cue = state.session.snapshot(item: item, slide: slide, backgroundOnly: mediaOnly)
            if mediaOnly {
                guard slide.hasAssignedMedia else { throw StudioError("This slide has no Media cue.") }
                state.session.outputs[i].playMedia(cue, sourceSlideID: slide.id)
            } else {
                cue.hasExplicitDestination = true
                state.session.outputs[i].takeAnnouncement(cue)
            }
            return ["ok": true]
        }
    ]
}

extension StudioOutput {
    /// The slide on this display was edited after it went live, so the audience still sees the earlier version.
    func liveSlideWasEdited(in service: ServicePlan) -> Bool {
        guard let live = cue(in: service) else { return false }
        guard let current = service.items.first(where: { $0.id == live.itemID })?.slides.first(where: { $0.id == live.slide.id }) else { return false }
        return current.objects != live.slide.objects || current.backgroundMediaID != live.slide.backgroundMediaID || current.backgroundColor != live.slide.backgroundColor
    }
}
