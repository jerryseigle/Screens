import SwiftUI

/// Used by the display thumbnails, audience windows and video capture. Overlays belong to the output.
struct LiveProgramView: View {
    let output: StudioOutput
    var animate = true
    var playsMedia = true
    var captureMoment: CaptureMoment?
    /// Leave transparent where nothing shows, for keyed outputs.
    var transparent = false
    @ObservedObject private var broadcast = BroadcastCoordinator.shared
    @ObservedObject private var videoInputs = VideoInputs.shared
    @Environment(\.showsThisMac) private var here
    @Environment(\.screenAspect) private var screenAspect

    var body: some View {
        (transparent ? Color.clear : Color.black).aspectRatio(screenAspect ?? 16.0 / 9, contentMode: .fit).overlay {
            GeometryReader { geometry in
                // Words are sized by the slide, which a screen wider than 16:9 has room beside.
                let width = min(geometry.size.width, geometry.size.height * 16 / 9)
                ZStack {
                    if let frame = captureMoment {
                        frame.content(at: frame.time)
                    } else if animate {
                        LiveTransitionLayers(output: output, size: geometry.size)
                    } else {
                        if let cue = output.channels?.video { cueView(cue, backgroundOnly: true) }
                        if let cue = output.visibleMedia { cueView(cue, backgroundOnly: true) }
                        if let cue = output.visibleForeground { foreground(cue) }
                        if let announcement = output.channels?.announcement { cueView(announcement, backgroundOnly: false) }
                    }
                    if let overlays = output.channels?.overlays, !overlays.isEmpty { OverlayLayer(overlays: overlays).frame(maxWidth: .infinity, maxHeight: .infinity) }
                    if let photo = output.channels?.overlayImage {
                        MediaBackdrop(asset: photo, matte: false, scaling: .fit)
                            .aspectRatio(16.0 / 9, contentMode: .fit)
                            .frame(width: width * 0.20)
                            .padding(width * 0.035)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    } else if let text = output.channels?.overlayText {
                        Text(text).font(.system(size: width * 0.036, weight: .bold))
                            .foregroundStyle(.white).shadow(radius: width * 0.005)
                            .padding(width * 0.035)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    }
                    if let message = output.channels?.message, let style = output.channels?.messageStyle {
                        StyledMessage(text: message, style: style, width: width)
                    }
                    VStack(spacing: width * 0.012) {
                        Spacer()
                        if let message = output.channels?.message, output.channels?.messageStyle == nil { banner(LiveTokens.resolve(message, live: ScreensSessionAccess.store?.showLive(here: here)), width: width, color: .white) }
                    }.padding(width * 0.032)
                }.frame(width: geometry.size.width, height: geometry.size.height)
            }
        }.clipped()
            .environment(\.playsDeskMedia, playsMedia)
            .environment(\.visibilityFacts, LiveInformation.visibilityFacts(for: output, broadcast: broadcast, inputs: videoInputs))
            .transformEnvironment(\.liveInformation) { information in
                // A preview drawn inside a fill stays nested, so it cannot draw fills of its own.
                if information?.nested != true { information = LiveInformation(outputID: output.id) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(output.channels?.announcement?.slide.text ?? output.visibleForeground?.slide.text ?? output.contentSummary)
    }

    private func foreground(_ cue: LiveCue) -> some View {
        SlideCanvas(slide: cue.slide, animate: animate, hideBackdrop: true)
            .environment(\.slideObjectMedia, cue.objectMedia ?? [])
            .environment(\.mediaPlaybackID, cue.takeID)
    }
    private func cueView(_ cue: LiveCue, backgroundOnly: Bool) -> some View {
        SlideCanvas(slide: cue.slide, media: cue.backgroundMedia, backgroundOnly: backgroundOnly, animate: animate)
            .environment(\.slideObjectMedia, cue.objectMedia ?? [])
            .environment(\.mediaPlaybackID, cue.takeID)
            .environment(\.liveBackdrop, cue.liveSource)
    }
    private func banner(_ text: String, width: CGFloat, color: Color) -> some View {
        Text(text).font(.system(size: width * 0.039, weight: .semibold))
            .multilineTextAlignment(.center).foregroundStyle(color)
            .padding(.vertical, width * 0.011).padding(.horizontal, width * 0.025)
            .background(.black.opacity(0.84), in: RoundedRectangle(cornerRadius: width * 0.012))
    }
}
