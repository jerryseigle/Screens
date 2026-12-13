import SwiftUI

enum ProgramLayer {
    case video, media, slide, announcement
}

struct CaptureChannelFrame {
    private enum Outgoing {
        case cue(LiveCue, enteredAt: TimeInterval)
        case image(CGImage)
    }

    let layer: ProgramLayer
    private var outgoing: Outgoing?
    private(set) var current: LiveCue?
    private(set) var changedAt: TimeInterval = -.infinity
    private(set) var settings = TransitionSpec()
    private var initialized = false

    init(_ layer: ProgramLayer) { self.layer = layer }

    @MainActor mutating func update(_ cue: LiveCue?, settings: TransitionSpec, at now: TimeInterval,
                                    size: CGSize, screenAspect: CGFloat? = nil, animateRemoval: Bool = false) {
        guard initialized else {
            current = cue
            initialized = true
            return
        }
        if cue == nil && !animateRemoval {
            outgoing = nil
            current = nil
            changedAt = -.infinity
            return
        }
        guard current?.takeID != cue?.takeID else {
            current = cue
            if progress(now) >= 1 { outgoing = nil }
            return
        }
        if settings.seconds > 0, progress(now) < 1, let image = snapshot(at: now, size: size, screenAspect: screenAspect) {
            // A new take can interrupt either an incoming cue or a cue that is fading out.
            outgoing = .image(image)
        } else if settings.seconds > 0, let current {
            outgoing = .cue(current, enteredAt: changedAt)
        } else {
            outgoing = nil
        }
        self.settings = settings
        self.current = cue
        changedAt = now
    }

    private func progress(_ time: TimeInterval) -> Double { settings.progress(at: time - changedAt) }

    var finishesAt: TimeInterval {
        let entrance = layer == .media || layer == .video ? 0 : current?.slide.objects.lazy
            .filter { $0.animation != .none && $0.hidden != true }.map(\.duration).max() ?? 0
        return changedAt + max(settings.seconds, entrance)
    }

    @MainActor private func snapshot(at time: TimeInterval, size: CGSize, screenAspect: CGFloat?) -> CGImage? {
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.clear(CGRect(origin: .zero, size: size))
        let view = content(at: time).frame(width: size.width, height: size.height)
            .environment(\.playsDeskMedia, true).environment(\.capturesDeskMedia, true).environment(\.screenAspect, screenAspect)
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(size)
        renderer.render { _, draw in draw(context) }
        return context.makeImage()
    }

    @ViewBuilder func content(at time: TimeInterval) -> some View {
        if current != nil || outgoing != nil {
            TransitionBlend(kind: settings.kind, progress: progress(time), direction: settings.direction) {
                switch outgoing {
                case .cue(let old, let start): artwork(old, elapsed: time - start)
                case .image(let image): Image(decorative: image, scale: 1).resizable()
                case nil: Color.clear
                }
            } incoming: {
                if let current { artwork(current, elapsed: time - changedAt) }
                else { Color.clear }
            }
        } else { Color.clear }
    }

    private func artwork(_ cue: LiveCue, elapsed: Double) -> some View {
        SlideCanvas(slide: cue.slide, media: cue.backgroundMedia, backgroundOnly: layer == .media || layer == .video, hideBackdrop: layer == .slide)
            .environment(\.liveBackdrop, cue.liveSource)
            .environment(\.slideObjectMedia, cue.objectMedia ?? [])
            .environment(\.mediaPlaybackID, cue.takeID)
            .environment(\.captureEntranceTime, elapsed)
            // A slide sits in the middle of a screen that isn't 16:9.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct CaptureMoment {
    var video = CaptureChannelFrame(.video)
    var media = CaptureChannelFrame(.media)
    var slide = CaptureChannelFrame(.slide)
    var announcement = CaptureChannelFrame(.announcement)
    var time: TimeInterval = 0
    private var outputID: String?

    @MainActor mutating func update(_ output: StudioOutput, size: CGSize, screenAspect: CGFloat? = nil, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if outputID != output.id {
            self = CaptureMoment()
            outputID = output.id
        }
        time = now
        let defaults = TransitionSettings.shared
        let mediaCue = output.visibleMedia
        let slideCue = output.visibleForeground
        let announcementCue = output.channels?.announcement
        let clearedTake = output.channels?.clearingMedia?.takeID
        let clearingMedia = clearedTake != nil && (media.current == nil || media.current?.takeID == clearedTake)
        let mediaSettings = mediaCue?.transitionOverrides?[.media] ?? (clearingMedia ? media.current?.transitionOverrides?[.media] : nil) ?? defaults.media
        media.update(mediaCue, settings: mediaSettings, at: now, size: size, screenAspect: screenAspect, animateRemoval: clearingMedia)
        // The Video layer fades in and out with the media transition, like a camera cut on a switcher's preview bus.
        let videoCue = output.channels?.video
        let clearedVideo = output.channels?.clearingVideo?.takeID
        let clearingVideo = clearedVideo != nil && (video.current == nil || video.current?.takeID == clearedVideo)
        let videoSettings = videoCue?.transitionOverrides?[.media] ?? (clearingVideo ? video.current?.transitionOverrides?[.media] : nil) ?? defaults.media
        video.update(videoCue, settings: videoSettings, at: now, size: size, screenAspect: screenAspect, animateRemoval: clearingVideo)
        slide.update(slideCue, settings: slideCue?.transitionOverrides?[.slide] ?? defaults.slide, at: now, size: size, screenAspect: screenAspect)
        announcement.update(announcementCue, settings: announcementCue?.transitionOverrides?[.slide] ?? defaults.slide, at: now, size: size, screenAspect: screenAspect)
    }

    var finishesAt: TimeInterval { max(video.finishesAt, media.finishesAt, slide.finishesAt, announcement.finishesAt) }
    var changing: Bool { time < finishesAt }

    func content(at time: TimeInterval) -> some View {
        ZStack {
            video.content(at: time)
            media.content(at: time)
            slide.content(at: time)
            announcement.content(at: time)
        }
    }
}

/// A real-time display uses the same time-based frames as a recording. Stop the
/// display clock once the transition and any individual object entrances have finished.
struct LiveTransitionLayers: View {
    let output: StudioOutput
    let size: CGSize
    @Environment(\.screenAspect) private var screenAspect
    @State private var frame = CaptureMoment()
    @State private var clockDeadline: TimeInterval = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: clockDeadline == 0)) { _ in
            frame.content(at: ProcessInfo.processInfo.systemUptime)
        }
        .onChange(of: output, initial: true) { _, _ in
            frame.update(output, size: size, screenAspect: screenAspect)
            clockDeadline = frame.changing ? frame.finishesAt : 0
        }
        .task(id: clockDeadline) {
            guard clockDeadline > 0 else { return }
            do { try await Task.sleep(for: .seconds(max(0, clockDeadline - ProcessInfo.processInfo.systemUptime))) }
            catch { return }
            frame.update(output, size: size, screenAspect: screenAspect)
            clockDeadline = 0
        }
    }
}
