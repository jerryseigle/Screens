import SwiftUI

private struct ShowsThisMacKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// The picture goes to this Mac's own screens, NDI, SDI or broadcast, so it always shows what is live here, even
    /// while the operator runs another Mac and their previews show that one.
    var showsThisMac: Bool {
        get { self[ShowsThisMacKey.self] }
        set { self[ShowsThisMacKey.self] = newValue }
    }
}

/// Everything one display shows, drawn the same way for its preview card, the physical screen, NDI and SDI
/// outputs and the broadcast: the audience picture or its stage layout, its canvas slice, its screen shape
/// and any test pattern.
struct OutputSurface: View {
    let output: StudioOutput
    var animate = true
    var playsMedia = true
    var captureMoment: CaptureMoment?
    /// Leave transparent where nothing shows, for keyed NDI and SDI outputs.
    var transparent = false
    /// The shape of the physical screen this fills, so its picture covers all of it. Previews and streams are 16:9.
    var screenAspect: CGFloat?
    @ObservedObject private var store = ScreensSession.store
    @Environment(\.showsThisMac) private var here

    private var settings: OutputSettings { store.showSetup.outputSettings[output.id] ?? OutputSettings() }
    private var stageLayout: PresentationTheme? {
        output.look?.stageLayoutID.flatMap { id in store.presentationThemes.first { $0.id == id } }
    }

    /// A stage layout has its own shape, and a canvas slice, region or blended edge was lined up on a 16:9 picture.
    private var fillAspect: CGFloat? {
        guard let screenAspect, (1.2...2.4).contains(screenAspect), abs(screenAspect - 16.0 / 9) > 0.01, stageLayout == nil, settings.shape.isPlain,
              !store.showSetup.canvases.contains(where: { $0.id == settings.canvasID && $0.spans && $0.slices.contains { $0.outputID == output.id } }) else { return nil }
        return screenAspect
    }

    var body: some View {
        ZStack {
            if let layout = stageLayout {
                StageLayoutView(output: output, layout: layout, animate: animate)
            } else if let canvas = store.showSetup.canvases.first(where: { $0.id == settings.canvasID && $0.spans }),
                      let slice = canvas.slices.first(where: { $0.outputID == output.id }) {
                CanvasSliceView(output: output, canvas: canvas, slice: slice, animate: animate, playsMedia: playsMedia, captureMoment: captureMoment, transparent: transparent)
            } else {
                LiveProgramView(output: output, animate: animate, playsMedia: playsMedia, captureMoment: captureMoment, transparent: transparent)
                    .environment(\.screenAspect, fillAspect)
            }
            if let pattern = store.showLive(here: here).testPatterns[output.id] {
                TestPatternView(pattern: pattern, name: output.name, number: ((here ? MacDisplays.shared.ofThisMac(store.ownOutputs) : store.outputs).firstIndex { $0.id == output.id } ?? 0) + 1)
            }
        }
        // A stage layout keeps its own shape, such as 16:10 or portrait, and fits the screen it is shown on.
        .aspectRatio(stageLayout?.canvasSize.aspect ?? fillAspect ?? 16.0 / 9, contentMode: .fit)
        .modifier(ScreenShaping(shape: settings.shape))
    }
}

/// A display on a canvas: the media and video are drawn at the canvas's size and shifted so this display shows its slice,
/// in step with the others because they share one player. Words and overlays stay on this display.
struct CanvasSliceView: View {
    let output: StudioOutput
    let canvas: OutputCanvas
    let slice: OutputCanvas.Slice
    var animate = true
    var playsMedia = true
    var captureMoment: CaptureMoment?
    var transparent = false

    var body: some View {
        GeometryReader { geometry in
            let scaleX = geometry.size.width / CGFloat(max(1, slice.width))
            let scaleY = geometry.size.height / CGFloat(max(1, slice.height))
            ZStack(alignment: .topLeading) {
                (transparent ? Color.clear : Color.black)
                LiveProgramView(output: mediaOnly, animate: animate, playsMedia: playsMedia, captureMoment: captureMoment, transparent: transparent)
                    .frame(width: CGFloat(canvas.width) * scaleX, height: CGFloat(canvas.height) * scaleY)
                    .offset(x: -CGFloat(slice.x) * scaleX, y: -CGFloat(slice.y) * scaleY)
                LiveProgramView(output: foreground, animate: animate, playsMedia: playsMedia, captureMoment: captureMoment, transparent: true)
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .clipped()
        }
    }

    private var mediaOnly: StudioOutput {
        var copy = output
        copy.live = nil
        copy.channels = OutputChannels(media: output.channels?.media, mediaSourceSlideID: output.channels?.mediaSourceSlideID, clearingMedia: output.channels?.clearingMedia,
                                       video: output.channels?.video, clearingVideo: output.channels?.clearingVideo)
        return copy
    }

    private var foreground: StudioOutput {
        var copy = output
        copy.channels?.media = nil
        copy.channels?.video = nil
        copy.channels?.clearingVideo = nil
        copy.live?.mediaHidden = true
        if copy.live?.backgroundOnly == true { copy.live = nil }
        return copy
    }
}

/// A stage layout: a theme layout whose boxes show live information for the band or speaker, such as the
/// current and next slide, notes, chords, the clock and timers. The stage message always shows, even when the
/// layout has no box for it.
struct StageLayoutView: View {
    let output: StudioOutput
    let layout: PresentationTheme
    var animate = true

    var body: some View {
        let slide = layout.editorSlide
        let hasMessageBox = layout.elements.contains { $0.style?.text("linked_text") == LinkedText.stageMessage.rawValue }
        ZStack {
            Color(slideHex: layout.backgroundColor ?? "#000000").opacity(layout.backgroundColor == nil ? 1 : (layout.backgroundOpacity ?? 1))
            SlideCanvas(slide: slide, canvas: layout.canvasSize, animate: false, hideBackdrop: true)
                .environment(\.slideObjectMedia, layout.media)
            if !hasMessageBox, let message = output.channels?.stage {
                GeometryReader { geometry in
                    StageMessageBanner(text: message, flash: output.channels?.stageFlash == true, width: geometry.size.width)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .environment(\.liveInformation, LiveInformation(outputID: output.id))
        .accessibilityLabel("Stage layout " + layout.name)
    }
}

struct StageMessageBanner: View {
    let text: String
    let flash: Bool
    let width: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let on = !flash || Int(context.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
            Text(text).font(.system(size: width * 0.045, weight: .bold)).multilineTextAlignment(.center)
                .foregroundStyle(.black).padding(.vertical, width * 0.012).padding(.horizontal, width * 0.03)
                .frame(maxWidth: .infinity)
                .background(Color(red: 1, green: 0.84, blue: 0.04).opacity(on ? 1 : 0.35))
        }
    }
}

/// Region, soft edges, rounded corners, a mask picture and flips, applied to everything a display shows.
struct ScreenShaping: ViewModifier {
    let shape: ScreenShape

    func body(content: Content) -> some View {
        if shape.isPlain {
            content
        } else {
            GeometryReader { geometry in
                let size = geometry.size
                content
                    .frame(width: size.width / shape.regionWidth, height: size.height / shape.regionHeight)
                    .offset(x: -size.width / shape.regionWidth * shape.regionX, y: -size.height / shape.regionHeight * shape.regionY)
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .clipped()
                    .scaleEffect(x: shape.flipHorizontal ? -1 : 1, y: shape.flipVertical ? -1 : 1)
                    .mask {
                        RoundedRectangle(cornerRadius: shape.cornerRadius * size.width / 1920, style: .continuous)
                            .mask {
                                if let mask = shape.mask { MediaBackdrop(asset: mask, matte: true, scaling: .stretch).luminanceToAlpha() } else { Color.white }
                            }
                            .mask { EdgeBlend(shape: shape) }
                    }
            }
        }
    }
}

/// The soft edges where two projectors overlap: full brightness inside, falling to black along each blended
/// edge. The ramp follows the projector's gamma, so the light of two overlapping projectors adds up evenly.
private struct EdgeBlend: View {
    let shape: ScreenShape

    var body: some View {
        Color.white
            .mask(LinearGradient(stops: Self.stops(shape.blendLeft, shape.blendRight, shape.blendGamma), startPoint: .leading, endPoint: .trailing))
            .mask(LinearGradient(stops: Self.stops(shape.blendTop, shape.blendBottom, shape.blendGamma), startPoint: .top, endPoint: .bottom))
    }

    static func stops(_ start: Double, _ end: Double, _ gamma: Double) -> [Gradient.Stop] {
        var stops: [Gradient.Stop] = []
        if start > 0 {
            for step in 0...8 { let t = Double(step) / 8; stops.append(Gradient.Stop(color: .white.opacity(pow(t, 1 / gamma)), location: start * t)) }
        } else { stops.append(Gradient.Stop(color: .white, location: 0)) }
        if end > 0 {
            for step in 0...8 { let t = Double(8 - step) / 8; stops.append(Gradient.Stop(color: .white.opacity(pow(t, 1 / gamma)), location: 1 - end * t)) }
        } else { stops.append(Gradient.Stop(color: .white, location: 1)) }
        return stops
    }
}

/// Patterns for lining up projectors, checking focus and color, finding the edges of a blend, and naming each display.
struct TestPatternView: View {
    let pattern: TestPattern
    let name: String
    let number: Int

    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width, h = geometry.size.height
            switch pattern.kind {
            case .bars:
                HStack(spacing: 0) {
                    ForEach([Color.white, .yellow, .cyan, .green, Color(red: 1, green: 0, blue: 1), .red, .blue, .black], id: \.self) { $0 }
                }
            case .grid, .crosshatch:
                Canvas { context, size in
                    context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
                    let step = size.width / (pattern.kind == .grid ? 16 : 32)
                    var lines = Path()
                    var x: CGFloat = 0
                    while x <= size.width { lines.move(to: CGPoint(x: x, y: 0)); lines.addLine(to: CGPoint(x: x, y: size.height)); x += step }
                    var y: CGFloat = 0
                    while y <= size.height { lines.move(to: CGPoint(x: 0, y: y)); lines.addLine(to: CGPoint(x: size.width, y: y)); y += step }
                    context.stroke(lines, with: .color(.white), lineWidth: max(1, size.width / 1920))
                    if pattern.kind == .grid {
                        let r = size.height * 0.45
                        context.stroke(Path(ellipseIn: CGRect(x: size.width / 2 - r, y: size.height / 2 - r, width: r * 2, height: r * 2)), with: .color(.white), lineWidth: 2)
                        for corner in [CGPoint(x: r / 2, y: r / 2), CGPoint(x: size.width - r / 2, y: r / 2), CGPoint(x: r / 2, y: size.height - r / 2), CGPoint(x: size.width - r / 2, y: size.height - r / 2)] {
                            context.stroke(Path(ellipseIn: CGRect(x: corner.x - r / 3, y: corner.y - r / 3, width: r / 1.5, height: r / 1.5)), with: .color(.white), lineWidth: 2)
                        }
                    }
                    context.stroke(Path(CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)), with: .color(.red), lineWidth: 3)
                }
            case .gradient:
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black, .white], startPoint: .leading, endPoint: .trailing)
                    HStack(spacing: 0) { ForEach(0..<11) { Color(white: Double($0) / 10) } }
                }
            case .solid:
                Color(slideHex: pattern.color)
            case .identify:
                ZStack {
                    Color(red: 0.04, green: 0.32, blue: 0.85)
                    VStack(spacing: h * 0.02) {
                        Text("\(number)").font(.system(size: h * 0.45, weight: .heavy, design: .rounded))
                        Text(name).font(.system(size: h * 0.07, weight: .semibold))
                        Text("\(Int(w)) × \(Int(h)) points").font(.system(size: h * 0.035)).opacity(0.7)
                    }.foregroundStyle(.white)
                }
            case .motion:
                TimelineView(.animation) { context in
                    let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2) / 2
                    ZStack(alignment: .leading) {
                        Color.black
                        Color.white.frame(width: w * 0.04).offset(x: CGFloat(t) * w * 0.96)
                    }
                }
            case .edges:
                ZStack {
                    Color(white: 0.5)
                    Rectangle().stroke(Color.white, lineWidth: max(2, w / 480))
                    Path { path in path.move(to: .zero); path.addLine(to: CGPoint(x: w, y: h)); path.move(to: CGPoint(x: w, y: 0)); path.addLine(to: CGPoint(x: 0, y: h)) }
                        .stroke(Color.white, lineWidth: 2)
                    Text(name).font(.system(size: h * 0.06, weight: .bold)).foregroundStyle(.white)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityLabel("Test pattern: " + pattern.kind.title)
    }
}

/// Live information for text boxes in stage layouts and lower thirds, looked up from what a display is showing.
@MainActor
enum LiveText {
    static func words(_ link: LinkedText, object: SlideObject, outputID: String?, at date: Date, here: Bool = false) -> String {
        guard let store = ScreensSessionAccess.store else { return link.placeholder }
        let session = store.session(here: here)
        let output = outputID.flatMap { id in store.outputs(here: here).first { $0.id == id } }
        let current = output?.visibleForeground ?? output?.live
        let item = current.flatMap { cue in session.service.items.first { $0.id == cue.itemID } }
        // Where the live slide sits in its song, from the shared song position, so a repeated chorus is placed right.
        let position = current.flatMap(session.songPosition(of:))
        func nextSlide() -> StudioSlide? {
            guard let id = try? session.nextServiceSlide(for: "next_slide") else { return nil }
            return session.service.items.flatMap(\.slides).first { $0.id == id }
        }
        func nextItem() -> ServiceItem? {
            guard let item, let index = session.service.items.firstIndex(where: { $0.id == item.id }) else { return nil }
            return session.service.items.dropFirst(index + 1).first { $0.placeholder != true }
        }
        // A slide object named like the box's linked_element_name, as ProPresenter's Match Element Name does.
        func named(in slide: StudioSlide) -> String {
            let name = (object.style?.text("linked_element_name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return "" }
            return slide.objects.first { $0.name?.caseInsensitiveCompare(name) == .orderedSame && $0.hidden != true }?.text ?? ""
        }
        func elapsed(since start: Date?) -> String {
            guard let start else { return "" }
            return TimerClock.text(date.timeIntervalSince(start), format: .automatic)
        }
        switch link {
        case .timer:
            guard let id = object.style?.text("linked_timer_id"), let timer = store.showSetup.timers.first(where: { $0.id == id }) else { return object.text.isEmpty ? "0:00" : object.text }
            return TimerClock.display(timer, run: session.live.timers[timer.id], setup: store.showSetup, at: date)
        case .currentText: return current?.slide.text ?? ""
        case .nextText: return nextSlide()?.text ?? ""
        case .stageNotes: return current?.slide.stageNotes ?? ""
        case .nextStageNotes: return nextSlide()?.stageNotes ?? ""
        case .presentationNotes: return item?.notes ?? ""
        case .currentSlideElement: return current.map { named(in: $0.slide) } ?? ""
        case .nextSlideElement: return nextSlide().map(named(in:)) ?? ""
        // A slide's own label, such as Instrumental, or nothing when its label only repeats its section.
        case .currentSlideLabel: return current.map { cue in item.map { $0.ownLabel(of: cue.slide) ?? "" } ?? cue.slide.label } ?? ""
        case .nextSlideLabel:
            guard let next = nextSlide() else { return "" }
            return session.service.items.first { $0.slides.contains { $0.id == next.id } }.map { $0.ownLabel(of: next) ?? "" } ?? next.label
        case .currentSection:
            guard let slide = current?.slide else { return "" }
            return position?.section?.name ?? item?.section(of: slide)?.name ?? slide.label
        case .nextSection:
            if let name = position?.nextSectionName { return name }
            // After the song's last section, the next presentation's first section.
            guard let next = nextSlide(), let owner = session.service.items.first(where: { $0.slides.contains { $0.id == next.id } }) else { return "" }
            return owner.section(of: next)?.name ?? next.label
        case .sectionProgress:
            guard let position, position.sectionCount > 1 else { return "" }
            return "Section \(position.sectionNumber) of \(position.sectionCount)"
        case .arrangementName: return item?.chosenArrangement?.name ?? ""
        case .slideNumber:
            guard let position else { return "" }
            return "\(position.slideNumber) / \(position.slideCount)"
        case .slideCount:
            guard let position else { return "" }
            return position.slideCount == 1 ? "1 slide" : "\(position.slideCount) slides"
        case .slidesRemaining:
            guard let position else { return "" }
            return position.slidesRemaining == 0 ? "Last slide" : "\(position.slidesRemaining) left"
        case .slideAdvance:
            guard let outputID, let deadline = store.advances(here: here).first(where: { $0.outputIDs.contains(outputID) }) ?? store.advances(here: here).first else { return "" }
            return TimerClock.text(max(0, deadline.date.timeIntervalSince(date)), format: .automatic)
        case .currentItem: return current?.itemTitle ?? ""
        case .nextItem: return nextItem()?.title ?? ""
        case .currentServiceSection: return item?.section ?? ""
        case .nextServiceSection:
            guard let item, let index = session.service.items.firstIndex(where: { $0.id == item.id }) else { return "" }
            return session.service.items.dropFirst(index + 1).first { $0.section != item.section }?.section ?? ""
        case .stageMessage: return output?.channels?.stage ?? ""
        case .videoCountdown, .videoElapsed:
            guard let asset = output?.visibleMedia?.backgroundMedia, asset.isMovie, let takeID = output?.visibleMedia?.takeID,
                  let time = MovieFrames.shared.time(asset: asset, playbackID: takeID) else { return "" }
            return TimerClock.text(link == .videoCountdown ? -(time.duration - time.elapsed) : time.elapsed, format: .automatic)
        case .musicTrack: return (here ? MusicPlayer.shared.status : OtherMac.shared.music).trackName ?? ""
        case .musicRemaining:
            let music = here ? MusicPlayer.shared.status : OtherMac.shared.music
            guard music.playing else { return "" }
            return TimerClock.text(-(music.duration - music.elapsed), format: .automatic)
        case .songKey:
            guard let key = item?.playingKey ?? item?.chartKey else { return "" }
            return "Key of " + key
        case .syncSong: return BandFollowing.shared.song ?? ""
        case .syncPlayhead: return BandFollowing.shared.currentPlayhead.map { TimerClock.text($0, format: .automatic) } ?? ""
        case .syncSectionCall: return BandFollowing.shared.lastCall ?? ""
        case .recordingTime:
            if !here, let broadcast = OtherMac.shared.report?.broadcast { return broadcast.recording ? "REC " + elapsed(since: broadcast.recordingStartedAt) : "" }
            let broadcast = BroadcastCoordinator.shared
            return broadcast.recording ? "REC " + elapsed(since: broadcast.recordingStartedAt) : ""
        case .streamTime:
            if !here, let broadcast = OtherMac.shared.report?.broadcast { return broadcast.streaming ? "LIVE " + elapsed(since: broadcast.streamStartedAt) : "" }
            let broadcast = BroadcastCoordinator.shared
            return broadcast.streaming ? "LIVE " + elapsed(since: broadcast.streamStartedAt) : ""
        case .ticker: return TickerFeeds.shared.words(for: object.style?.text("ticker_source") ?? "")
        case .planningCenterItem: return PlanningCenterLive.shared.currentItem(serviceID: session.service.id)
        case .planningCenterItemTime: return PlanningCenterLive.shared.itemTimeLeft(serviceID: session.service.id, at: date)
        default: return object.text
        }
    }

    /// Whether a flashing stage message is lit at this moment. A message that is not set to flash is always lit.
    static func stageFlashLit(outputID: String, at date: Date, here: Bool = false) -> Bool {
        guard ScreensSessionAccess.store?.outputs(here: here).first(where: { $0.id == outputID })?.channels?.stageFlash == true else { return true }
        return Int(date.timeIntervalSinceReferenceDate * 2) % 2 == 0
    }
}

/// Saved overlays on a display, above the slide and below messages.
struct OverlayLayer: View {
    let overlays: [ActiveOverlay]

    var body: some View {
        ZStack {
            ForEach(overlays, id: \.overlayID) { overlay in
                SlideCanvas(slide: overlay.slide, animate: true, hideBackdrop: true)
                    .environment(\.slideObjectMedia, overlay.media)
                    .id(overlay.overlayID + overlay.shownAt.description)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: overlays.map(\.overlayID))
    }
}

/// A message from a template, styled as the template says, with live tokens kept current.
struct StyledMessage: View {
    let text: String
    let style: MessageStyle
    let width: CGFloat
    @Environment(\.showsThisMac) private var here

    var body: some View {
        TimelineView(.periodic(from: .now, by: LiveTokens.hasLive(text) ? 0.5 : 3600)) { context in
            let words = LiveTokens.resolve(text, at: context.date, live: ScreensSessionAccess.store?.showLive(here: here))
            let scale = width / 1920
            let body = Text(words).font(.system(size: style.fontSize * scale, weight: style.bold ? .bold : .medium))
                .foregroundStyle(Color(slideHex: style.textColor)).multilineTextAlignment(.center)
            Group {
                switch style.position {
                case .banner:
                    TickerText(text: words, scrolls: style.scrolls, font: .system(size: style.fontSize * scale, weight: style.bold ? .bold : .medium), color: Color(slideHex: style.textColor))
                        .padding(.vertical, style.fontSize * scale * 0.35).frame(maxWidth: .infinity)
                        .background(Color(slideHex: style.backgroundColor).opacity(style.backgroundOpacity))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                default:
                    body.padding(.vertical, style.fontSize * scale * 0.3).padding(.horizontal, style.fontSize * scale * 0.6)
                        .background(Color(slideHex: style.backgroundColor).opacity(style.backgroundOpacity), in: RoundedRectangle(cornerRadius: style.fontSize * scale * 0.35, style: .continuous))
                        .padding(width * 0.03)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: style.position == .top ? .top : style.position == .center ? .center : .bottom)
                }
            }
        }
    }
}

/// Words that scroll across like a ticker, or sit still in the middle.
private struct TickerText: View {
    let text: String
    let scrolls: Bool
    let font: Font
    let color: Color
    @State private var width: CGFloat = 0

    var body: some View {
        if scrolls {
            GeometryReader { geometry in
                TimelineView(.animation) { context in
                    let travel = geometry.size.width + width
                    let x = geometry.size.width - CGFloat(context.date.timeIntervalSinceReferenceDate * 140).truncatingRemainder(dividingBy: max(1, travel))
                    Text(text).font(font).foregroundStyle(color).fixedSize()
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                        .offset(x: x)
                }
            }.clipped().frame(height: 80)
        } else {
            Text(text).font(font).foregroundStyle(color).multilineTextAlignment(.center)
        }
    }
}
