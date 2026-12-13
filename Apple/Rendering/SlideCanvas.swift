import SwiftUI

/// The size a drawing's objects are laid out at, for the objects inside it. Slides are 1920 × 1080; a stage layout sets its own.
private struct CanvasDesignSizeKey: EnvironmentKey {
    static let defaultValue = CanvasSize.standard
}

extension EnvironmentValues {
    var canvasDesignSize: CanvasSize {
        get { self[CanvasDesignSizeKey.self] }
        set { self[CanvasDesignSizeKey.self] = newValue }
    }
}

/// The shape, width over height, of the physical screen a display is drawn on when it isn't 16:9, such as a MacBook's.
/// Media and background colors fill that whole screen, while a slide's words and objects keep their 16:9 places in the
/// middle of it.
private struct ScreenAspectKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }

extension EnvironmentValues {
    var screenAspect: CGFloat? {
        get { self[ScreenAspectKey.self] }
        set { self[ScreenAspectKey.self] = newValue }
    }
}

/// Slides use a 1920 × 1080 design space, including thumbnails and audience output. A stage layout passes its own size,
/// and a slide drawn inside it, such as a current slide picture, goes back to the standard size.
struct SlideCanvas: View {
    let slide: StudioSlide
    var canvas = CanvasSize.standard
    @Environment(\.visibilityFacts) private var visibilityFacts
    @Environment(\.liveBackdrop) private var liveBackdrop
    @Environment(\.screenAspect) private var screenAspect
    var media: MediaAsset? = nil
    var backgroundOnly = false
    var showTransparency = false
    var animate = false
    var hideBackdrop = false
    var emphasizesSongLyrics = false

    private var gridLyric: SlideObject? {
        guard emphasizesSongLyrics, slide.objects.count == 1, let object = slide.objects.first,
              object.elementKind == .text, object.hidden != true, object.fontSize == 72,
              object.x == 0.5, object.y == 0.5, object.width == nil, object.height == nil,
              (object.alignment ?? .center) == .center, (object.angle ?? 0) == 0,
              (object.opacity ?? 1) == 1, object.fontFamily == nil,
              (object.typeface ?? .sans) == .sans, object.animation == .none, object.style == nil else { return nil }
        return object
    }

    var body: some View {
        Color.clear.aspectRatio(canvas.aspect, contentMode: .fit)
            .background {
                GeometryReader { frame in
                    let size = backdropSize(frame.size)
                    backdrop.frame(width: size.width, height: size.height).clipped()
                        .position(x: frame.size.width / 2, y: frame.size.height / 2)
                }
            }
            .overlay {
                GeometryReader { frame in
                    ZStack {
                        Color.clear
                        if !backgroundOnly {
                            if let gridLyric {
                                SlideObjectArtwork(object: gridLyric, size: frame.size, fitsLyricPreview: true)
                            } else {
                                ForEach(slide.objects.filter { $0.passesVisibility(on: slide, facts: visibilityFacts) }.sorted { $0.z < $1.z }) { object in
                                    ProjectedObject(object: object, size: frame.size, animate: animate)
                                }
                            }
                        }
                    }
                    .clipped()
                    .environment(\.canvasDesignSize, canvas)
                    // A slide drawn inside an object keeps to that object.
                    .environment(\.screenAspect, nil)
                }
            }
            .transformEnvironment(\.linkedTextSource) { $0.slideLabel = slide.label }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(backgroundOnly ? (slide.hasAssignedMedia ? "Media only" : "No media assigned") : slide.text)
    }

    /// The whole screen around a slide that is fitted inside it.
    private func backdropSize(_ slide: CGSize) -> CGSize {
        guard let screenAspect, slide.height > 0 else { return slide }
        return screenAspect < slide.width / slide.height ? CGSize(width: slide.width, height: slide.width / screenAspect)
            : CGSize(width: slide.height * screenAspect, height: slide.height)
    }

    private var backdrop: some View {
        ZStack {
            if hideBackdrop {
                Color.clear
            } else if showTransparency && !slide.hasAssignedMedia {
                TransparencyPattern()
            } else if let liveBackdrop, media == nil {
                LiveSourcePicture(source: liveBackdrop)
            } else if let media {
                MediaBackdrop(asset: media)
            } else if slide.hasAssignedMedia {
                ThemeBackdrop(theme: slide.theme)
            } else {
                Color.clear
            }
            if !backgroundOnly, let color = slide.backgroundColor {
                Color(slideHex: color).opacity(slide.backgroundOpacity ?? 1)
            }
        }
    }
}

private struct ProjectedObject: View {
    let object: SlideObject
    let size: CGSize
    let animate: Bool
    @State private var visible = false
    @State private var exited = false
    @Environment(\.captureEntranceTime) private var captureTime

    private var hasEntrance: Bool { object.animation != .none || object.entranceDelay > 0 }

    var body: some View {
        let entrance: Double = {
            if let time = captureTime {
                guard hasEntrance else { return 1 }
                let elapsed = time - object.entranceDelay
                guard elapsed >= 0 else { return 0 }
                guard object.animation != .none, object.duration > 0 else { return 1 }
                return 1 - pow(1 - min(1, elapsed / object.duration), 2)
            }
            return animate && hasEntrance && !visible ? 0 : 1
        }()
        let exit: Double = {
            if let time = captureTime {
                guard let start = object.exitStart, time >= start else { return 0 }
                guard object.exitAnimation != .none, object.exitDuration > 0 else { return 1 }
                return pow(min(1, (time - start) / object.exitDuration), 2)
            }
            return animate && exited ? 1 : 0
        }()
        SlideObjectArtwork(object: object, size: size)
            .rotationEffect(.degrees(object.angle ?? 0))
            .scaleEffect((object.animation == .zoom ? 0.78 + 0.22 * entrance : 1) * (object.exitAnimation == .zoom ? 1 - 0.22 * exit : 1))
            .opacity(entrance * (1 - exit) * (object.opacity ?? 1))
            .offset(x: (object.animation == .slide ? -size.width * 0.09 * (1 - entrance) : 0) + (object.exitAnimation == .slide ? size.width * 0.09 * exit : 0),
                    y: (object.animation == .rise ? size.height * 0.055 * (1 - entrance) : 0) - (object.exitAnimation == .rise ? size.height * 0.055 * exit : 0))
            .position(x: size.width * object.x, y: size.height * object.y)
            .task(id: animate) {
                guard animate, captureTime == nil else { return }
                if hasEntrance {
                    if object.animation == .none {
                        try? await Task.sleep(for: .seconds(object.entranceDelay))
                        guard !Task.isCancelled else { return }
                        visible = true
                    } else {
                        withAnimation(.easeOut(duration: object.duration).delay(object.entranceDelay)) { visible = true }
                    }
                }
                guard let start = object.exitStart else { return }
                // A delayed cut has already waited for its entrance. Other entrances use
                // SwiftUI's animation delay and schedule the exit from the start of the slide.
                let elapsed = object.animation == .none ? object.entranceDelay : 0
                try? await Task.sleep(for: .seconds(start - elapsed))
                guard !Task.isCancelled else { return }
                withAnimation(object.exitAnimation == .none ? nil : .easeIn(duration: object.exitDuration)) { exited = true }
            }
    }
}

private struct CaptureEntranceKey: EnvironmentKey { static let defaultValue: Double? = nil }
extension EnvironmentValues {
    var captureEntranceTime: Double? {
        get { self[CaptureEntranceKey.self] }
        set { self[CaptureEntranceKey.self] = newValue }
    }
}

private struct SlideObjectMediaKey: EnvironmentKey {
    static let defaultValue: [MediaAsset] = []
}

extension EnvironmentValues {
    var slideObjectMedia: [MediaAsset] {
        get { self[SlideObjectMediaKey.self] }
        set { self[SlideObjectMediaKey.self] = newValue }
    }
}

extension Color {
    init(slideHex: String) {
        let rgb = UInt32(slideHex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xFFFFFF
        self.init(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
}

struct TransparencyPattern: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let appearance = OperatorAppearance.shared
        let columns = appearance.number(.checkerColumns)
        let dark = appearance.color(.checkerDark)
        let light = appearance.color(.checkerLight)
        Canvas { context, size in
            let tile = max(4, (size.width / columns * displayScale).rounded() / displayScale)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(dark))
            for row in 0..<Int(ceil(size.height / tile)) {
                for col in stride(from: row % 2, to: Int(ceil(size.width / tile)), by: 2) {
                    context.fill(Path(CGRect(x: CGFloat(col) * tile, y: CGFloat(row) * tile,
                                             width: tile, height: tile)), with: .color(light))
                }
            }
        }
    }
}

struct ThemeBackdrop: View {
    let theme: SlideTheme

    var body: some View {
        GeometryReader { frame in
            ZStack {
                if theme == .aurora || theme == .gathering {
                    Image(theme == .gathering ? "Gathering" : "CoastalLight").resizable().scaledToFill()
                } else if theme == .ink {
                    Color(slideHex: "#101318")
                } else {
                    LinearGradient(colors: palette, startPoint: .topLeading, endPoint: .bottomTrailing)
                    Canvas { context, size in
                        // Broad, overlapping ribbons give the built-in designs depth at any output size.
                        for index in 0..<7 {
                            let offset = CGFloat(index) * size.height * 0.09
                            var ribbon = Path()
                            ribbon.move(to: CGPoint(x: 0, y: size.height * 0.78 + offset))
                            ribbon.addQuadCurve(to: CGPoint(x: size.width, y: size.height * 0.18 + offset),
                                                control: CGPoint(x: size.width * 0.63, y: size.height * 0.48 - offset))
                            ribbon.addLine(to: CGPoint(x: size.width, y: size.height))
                            ribbon.addLine(to: CGPoint(x: 0, y: size.height))
                            ribbon.closeSubpath()
                            context.fill(ribbon, with: .color(.black.opacity(0.10)))
                        }
                    }
                }
            }
            .frame(width: frame.size.width, height: frame.size.height)
            .clipped()
            .contentShape(Rectangle())
        }
    }

    private var palette: [Color] {
        let values: [String]
        switch theme {
        case .ember: values = ["#42182A", "#A64740", "#FAB16C"]
        case .ocean: values = ["#091D37", "#16658A", "#58A6AC"]
        case .forest: values = ["#0B302E", "#29685D", "#8CAA79"]
        case .dusk: values = ["#24213F", "#6C588B", "#C493A7"]
        case .aurora, .gathering, .ink: values = ["#0B1529", "#344866"]
        }
        return values.map { Color(slideHex: $0) }
    }
}

private struct VisibilityFactsKey: EnvironmentKey { static let defaultValue: VisibilityFacts? = nil }
extension EnvironmentValues {
    /// Set by the views that draw a display, so slides can check visibility conditions.
    var visibilityFacts: VisibilityFacts? {
        get { self[VisibilityFactsKey.self] }
        set { self[VisibilityFactsKey.self] = newValue }
    }
}
