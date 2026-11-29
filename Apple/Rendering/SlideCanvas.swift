import SwiftUI

/// All slides use a 1920 × 1080 design space, including thumbnails and audience output.
struct SlideCanvas: View {
    let slide: StudioSlide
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
              (object.typeface ?? .sans) == .sans, object.animation == .none else { return nil }
        return object
    }

    var body: some View {
        Color.clear.aspectRatio(16.0 / 9, contentMode: .fit)
            .overlay {
                GeometryReader { frame in
                    ZStack {
                        if hideBackdrop {
                            Color.clear
                        } else if showTransparency && !slide.hasAssignedMedia {
                            TransparencyPattern()
                        } else if let media {
                            MediaBackdrop(asset: media)
                        } else if slide.hasAssignedMedia {
                            ThemeBackdrop(theme: slide.theme)
                        } else {
                            Color.clear
                        }
                        if !backgroundOnly {
                            if let gridLyric {
                                SlideObjectArtwork(object: gridLyric, size: frame.size, fitsLyricPreview: true)
                            } else {
                                ForEach(slide.objects.filter { $0.hidden != true }.sorted { $0.z < $1.z }) { object in
                                    ProjectedObject(object: object, size: frame.size, animate: animate)
                                }
                            }
                        }
                    }
                    .clipped()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(backgroundOnly ? (slide.hasAssignedMedia ? "Media only" : "No media assigned") : slide.text)
    }
}

private struct ProjectedObject: View {
    let object: SlideObject
    let size: CGSize
    let animate: Bool
    @State private var visible = false
    @Environment(\.captureEntranceTime) private var captureTime

    var body: some View {
        let entering = animate && object.animation != .none && !visible
        let fraction: Double = {
            guard let time = captureTime, object.animation != .none, object.duration > 0 else { return entering ? 0 : 1 }
            let elapsed = min(1, max(0, time / object.duration))
            return 1 - pow(1 - elapsed, 2)
        }()
        SlideObjectArtwork(object: object, size: size)
            .rotationEffect(.degrees(object.angle ?? 0))
            .scaleEffect(object.animation == .zoom ? 0.78 + 0.22 * fraction : 1)
            .opacity(fraction * (object.opacity ?? 1))
            .offset(x: object.animation == .slide ? -size.width * 0.09 * (1 - fraction) : 0,
                    y: object.animation == .rise ? size.height * 0.055 * (1 - fraction) : 0)
            .position(x: size.width * object.x, y: size.height * object.y)
            .onAppear {
                guard animate && object.animation != .none else { return }
                withAnimation(.easeOut(duration: object.duration)) { visible = true }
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

/// The editor and the audience share the same object geometry, wrapping and color.
struct SlideObjectArtwork: View {
    let object: SlideObject
    let size: CGSize
    var fitsLyricPreview = false
    @Environment(\.slideObjectMedia) private var media

    var body: some View {
        let width = size.width * object.boxWidth
        let height = size.height * object.boxHeight
        let scale = size.width / 1920
        switch object.elementKind {
        case .text:
            let text = Text(verbatim: object.text)
                .font(font(size: object.fontSize * scale * (fitsLyricPreview ? 1.32 : 1)))
                .multilineTextAlignment(alignment)
                .foregroundStyle(Color(slideHex: object.color))
                .shadow(color: .black.opacity(0.65), radius: 3 * scale, y: 2 * scale)
            if fitsLyricPreview {
                text.minimumScaleFactor(0.5)
                    .frame(width: width, height: size.height * 0.84)
                    .clipped()
            } else {
                text.frame(width: width, alignment: textBoxAlignment)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(height: object.height.map { $0 * size.height })
                    .clipped()
            }
        case .rectangle:
            Rectangle().fill(Color(slideHex: object.color)).frame(width: width, height: height)
        case .ellipse:
            Ellipse().fill(Color(slideHex: object.color)).frame(width: width, height: height)
        case .image:
            if let asset = media.first(where: { $0.id == object.mediaID }) {
                MediaBackdrop(asset: asset, matte: false).frame(width: width, height: height)
            }
        }
    }

    private func font(size: CGFloat) -> Font {
        if let family = object.fontFamily, SlideFonts.resolves(family) {
            return Font.custom(family, fixedSize: size).weight(fontWeight)
        }
        return .system(size: size, weight: fontWeight, design: fontDesign)
    }

    private var textBoxAlignment: Alignment {
        switch object.alignment ?? .center { case .left: return .leading; case .center: return .center; case .right: return .trailing }
    }
    private var alignment: TextAlignment {
        switch object.alignment ?? .center { case .left: return .leading; case .center: return .center; case .right: return .trailing }
    }
    private var fontWeight: Font.Weight {
        switch object.weight ?? (object.typeface == .serif ? .medium : .semibold) {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        }
    }
    private var fontDesign: Font.Design {
        switch object.typeface ?? .sans {
        case .sans: return .default
        case .serif: return .serif
        case .rounded: return .rounded
        case .monospaced: return .monospaced
        }
    }
}

extension Color {
    init(slideHex: String) {
        let rgb = UInt32(slideHex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xFFFFFF
        self.init(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
}

private struct TransparencyPattern: View {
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
