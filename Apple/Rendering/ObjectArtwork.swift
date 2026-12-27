import SwiftUI

/// Values that linked text shows in the editor before the slide is taken.
struct LinkedTextSource: Equatable {
    var slideLabel: String?
    var presentationTitle: String?
    var serviceTitle: String?
    var songCredits: String?

    func words(for object: SlideObject, at date: Date = .now) -> String {
        let link = object.styling.choice("linked_text", LinkedText.none)
        switch link {
        case .none: return object.text
        case .slideLabel: return slideLabel ?? object.text
        case .presentationTitle: return presentationTitle ?? object.text
        case .serviceTitle: return serviceTitle ?? object.text
        case .songCredits: return songCredits ?? object.text
        case .time: return date.formatted(date: .omitted, time: .shortened)
        case .timeSeconds: return date.formatted(date: .omitted, time: .standard)
        case .time24: return date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        case .date: return date.formatted(date: .abbreviated, time: .omitted)
        case .dateLong: return date.formatted(date: .complete, time: .omitted)
        case .weekday: return date.formatted(.dateTime.weekday(.wide))
        case .timecode: return Self.timecode(at: date)
        default: return object.text.isEmpty ? link.placeholder : object.text
        }
    }

    /// The incoming timecode while Screens listens for it (Settings › Inputs › Timecode), otherwise the time of day as
    /// hours, minutes, seconds and frames at 30 frames a second, as a timecode display shows it.
    static func timecode(at date: Date) -> String {
        if let incoming = TimecodeInput.displayText { return incoming }
        let parts = Calendar.current.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        let frame = Int(Double(parts.nanosecond ?? 0) / 1_000_000_000 * 30)
        return String(format: "%02d:%02d:%02d:%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0, frame)
    }
}

extension LinkedText {
    /// Counts that change every second are redrawn four times a second, so they never skip a number.
    var ticksQuickly: Bool {
        [.timer, .videoCountdown, .videoElapsed, .musicRemaining, .slideAdvance, .syncPlayhead, .recordingTime, .streamTime, .planningCenterItemTime].contains(self)
    }

    /// What the editor shows for live information before a display fills it in.
    var placeholder: String {
        switch self {
        case .timer: "0:00"
        case .currentText: "Current slide words"
        case .nextText: "Next slide words"
        case .stageNotes: "Stage notes"
        case .currentSection: "Chorus"
        case .nextSection: "Next: Verse 2"
        case .currentItem: "Current presentation"
        case .nextItem: "Next presentation"
        case .stageMessage: "Stage message"
        case .videoCountdown: "−0:32"
        case .videoElapsed: "0:28"
        case .musicTrack: "Music track"
        case .musicRemaining: "−2:10"
        case .songKey: "Key of G"
        case .slideNumber: "3 / 12"
        case .nextStageNotes: "Next slide's stage notes"
        case .currentSlideLabel: "Slide label"
        case .nextSlideLabel: "Next slide label"
        case .slideCount: "12 slides"
        case .slidesRemaining: "9 left"
        case .slideAdvance: "0:08"
        case .sectionProgress: "Section 3 of 7"
        case .arrangementName: "Arrangement"
        case .currentServiceSection: "Worship"
        case .nextServiceSection: "Next: Word"
        case .syncSong: "Director song"
        case .syncPlayhead: "1:23"
        case .syncSectionCall: "Chorus"
        case .recordingTime: "REC 0:42:10"
        case .streamTime: "LIVE 0:42:10"
        case .ticker: "Ticker headlines scroll here"
        case .planningCenterItem: "Planning Center item"
        case .planningCenterItemTime: "4:30"
        case .presentationNotes: "Presentation notes"
        case .currentSlideElement, .nextSlideElement: "Words from a named slide box"
        default: title
        }
    }
}

private struct LinkedTextSourceKey: EnvironmentKey { static let defaultValue = LinkedTextSource() }
extension EnvironmentValues {
    var linkedTextSource: LinkedTextSource {
        get { self[LinkedTextSourceKey.self] }
        set { self[LinkedTextSourceKey.self] = newValue }
    }
}

/// The editor and the audience share the same object geometry, wrapping, color and styling.
struct SlideObjectArtwork: View {
    let object: SlideObject
    let size: CGSize
    var fitsLyricPreview = false
    @Environment(\.slideObjectMedia) private var media
    @Environment(\.canvasDesignSize) private var design

    private var style: ObjectStyle { object.styling }
    private var scale: CGFloat { size.width / design.width }

    /// Ask the same text layout that draws the slide for its size in canvas pixels.
    /// Reading the layout size does not allocate or draw a slide-sized image.
    @MainActor static func naturalTextHeight(of object: SlideObject, words: String) -> CGFloat {
        let canvas = CanvasAlignment.canvas
        let size = CGSize(width: canvas.width, height: canvas.height)
        let text = StyledSlideText(object: object, size: size, fitsLyricPreview: false, measuring: canvas)
        let renderer = ImageRenderer(content: text.box(words: words))
        var height: CGFloat = 0
        renderer.render { size, _ in height = size.height }
        return max(10, height)
    }

    var body: some View {
        let feather = CGFloat(style.number("feather") ?? 0) * scale
        content
            .modifier(ObjectShadow(style: style, scale: scale))
            .modifier(ObjectFeather(radius: feather, blursShape: object.elementKind.isShape))
            .scaleEffect(x: style.flag("flip_horizontal") ? -1 : 1, y: style.flag("flip_vertical") ? -1 : 1)
    }

    @ViewBuilder private var content: some View {
        let width = size.width * object.boxWidth
        let height = size.height * object.boxHeight
        let radius = CGFloat(style.number("corner_radius") ?? 0) * scale
        switch object.elementKind {
        case .text:
            StyledSlideText(object: object, size: size, fitsLyricPreview: fitsLyricPreview)
        case .image, .video:
            if let asset = media.first(where: { $0.id == object.mediaID }) {
                MediaBackdrop(asset: asset, matte: false, scaling: style.choice("media_scaling", MediaScaling.fill),
                              playback: MoviePlayback(style: style), objectKey: object.id)
                    .frame(width: width, height: height)
                    .background { ObjectFill.box(style, fallback: nil, radius: radius, object: object) }
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay { ObjectOutline(shape: AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous)), style: style, scale: scale, line: false) }
            }
        case .web:
            WebPicture(address: style.text("web_url"), canvasSize: CGSize(width: object.boxWidth * design.width, height: object.boxHeight * design.height),
                       zoom: style.number("web_zoom") ?? 1, refresh: style.number("web_refresh") ?? 0)
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay { ObjectOutline(shape: AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous)), style: style, scale: scale, line: false) }
        case .videoInput:
            VideoInputPicture(inputID: style.text("video_input_id"), scaling: style.choice("media_scaling", MediaScaling.fill),
                              mirrored: style.flag("video_input_mirror"))
                .frame(width: width, height: height)
                .background { ObjectFill.box(style, fallback: nil, radius: radius, object: object) }
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay { ObjectOutline(shape: AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous)), style: style, scale: scale, line: false) }
        default:
            let shape = SlideShapes.shape(for: object, radius: radius)
            ZStack {
                if object.elementKind != .line, !object.isOpenPath {
                    if style.choice("fill_style", ObjectFillKind.solid).showsSource {
                        SourceFill(object: object).clipShape(shape)
                    } else if let paint = ObjectFill.paint(style, fallback: object.color, size: CGSize(width: width, height: height)) {
                        shape.fill(paint)
                    }
                }
                ObjectOutline(shape: shape, style: style, scale: scale, line: object.elementKind == .line || object.isOpenPath, lineColor: object.color)
            }
            .frame(width: width, height: height)
        }
    }
}

enum SlideShapes {
    static func shape(for object: SlideObject, radius: CGFloat) -> AnyShape {
        let style = object.styling
        let sides = Int(style.number("polygon_sides") ?? 5)
        switch object.elementKind {
        case .ellipse: return AnyShape(Ellipse())
        case .triangle: return AnyShape(PointsShape { r in [CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)] })
        case .rightTriangle: return AnyShape(PointsShape { r in [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)] })
        case .rhombus: return AnyShape(PointsShape { r in [CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)] })
        case .polygon: return AnyShape(PointsShape { r in radial(in: r, count: sides, inner: nil) })
        case .star: return AnyShape(PointsShape { r in radial(in: r, count: sides, inner: style.number("star_inner_radius") ?? 0.45) })
        case .arrow: return AnyShape(PointsShape { r in arrow(in: r, double: false) })
        case .doubleArrow: return AnyShape(PointsShape { r in arrow(in: r, double: true) })
        case .line: return AnyShape(LineShape())
        case .path: return AnyShape(DrawnPath(points: object.pathPoints ?? [], closed: !object.isOpenPath))
        default: return AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }

    private static func radial(in r: CGRect, count: Int, inner: Double?) -> [CGPoint] {
        let points = inner == nil ? count : count * 2
        return (0..<points).map { index in
            let angle = -Double.pi / 2 + Double(index) * 2 * .pi / Double(points)
            let factor = inner != nil && index % 2 == 1 ? CGFloat(inner!) : 1
            return CGPoint(x: r.midX + cos(angle) * r.width / 2 * factor, y: r.midY + sin(angle) * r.height / 2 * factor)
        }
    }

    private static func arrow(in r: CGRect, double: Bool) -> [CGPoint] {
        let head = min(r.width * (double ? 0.3 : 0.4), r.height * 0.9)
        let shaft = r.height * 0.22
        let right = [CGPoint(x: r.maxX - head, y: r.midY - shaft), CGPoint(x: r.maxX - head, y: r.minY),
                     CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.maxX - head, y: r.maxY), CGPoint(x: r.maxX - head, y: r.midY + shaft)]
        let left = double
            ? [CGPoint(x: r.minX + head, y: r.midY + shaft), CGPoint(x: r.minX + head, y: r.maxY), CGPoint(x: r.minX, y: r.midY),
               CGPoint(x: r.minX + head, y: r.minY), CGPoint(x: r.minX + head, y: r.midY - shaft)]
            : [CGPoint(x: r.minX, y: r.midY + shaft), CGPoint(x: r.minX, y: r.midY - shaft)]
        return right + left
    }
}

private struct PointsShape: Shape {
    let points: @Sendable (CGRect) -> [CGPoint]
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addLines(points(rect))
        path.closeSubpath()
        return path
    }
}

/// A shape drawn with the pen tool. Each segment curves when either end has a handle.
struct DrawnPath: Shape {
    let points: [PathPoint]
    let closed: Bool

    func path(in rect: CGRect) -> Path {
        func place(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height) }
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: place(first.x, first.y))
        let segments = closed ? points.count : points.count - 1
        for index in 0..<max(0, segments) {
            let from = points[index], to = points[(index + 1) % points.count]
            let end = place(to.x, to.y)
            if from.outX != nil || to.inX != nil {
                path.addCurve(to: end, control1: place(from.outX ?? from.x, from.outY ?? from.y), control2: place(to.inX ?? to.x, to.inY ?? to.y))
            } else {
                path.addLine(to: end)
            }
        }
        if closed { path.closeSubpath() }
        return path
    }
}

private struct LineShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

enum ObjectFill {
    /// A shape without fill settings uses its color. Text boxes and images have no fill unless one is set.
    static func paint(_ style: ObjectStyle, fallback: String?, size: CGSize) -> AnyShapeStyle? {
        let kind = style.choice("fill_style", style.text("fill_color") != nil ? ObjectFillKind.solid : (fallback == nil ? .none : .solid))
        let first = Color(slideHex: style.text("fill_color") ?? fallback ?? "#000000")
        let opacity = style.number("fill_opacity") ?? 1
        switch kind {
        case .none, .media, .videoInput, .web, .currentSlide, .nextSlide, .screenPreview, .chordChart, .broadcastStatus, .sectionColor, .labelColor, .timecodeStatus: return nil
        case .solid: return AnyShapeStyle(first.opacity(opacity))
        case .linear, .radial:
            let colors = [first, Color(slideHex: style.text("fill_color_2") ?? "#000000")].map { $0.opacity(opacity) }
            if kind == .radial {
                return AnyShapeStyle(RadialGradient(colors: colors, center: .center, startRadius: 0, endRadius: max(size.width, size.height) / 2))
            }
            let angle = (style.number("fill_angle") ?? 0) * .pi / 180
            let dx = cos(angle) / 2, dy = sin(angle) / 2
            return AnyShapeStyle(LinearGradient(colors: colors, startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy), endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy)))
        }
    }

    @ViewBuilder static func box(_ style: ObjectStyle, fallback: String?, radius: CGFloat, object: SlideObject) -> some View {
        if style.choice("fill_style", ObjectFillKind.none).showsSource {
            SourceFill(object: object).clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            GeometryReader { frame in
                if let paint = paint(style, fallback: fallback, size: frame.size) {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).fill(paint)
                }
            }
        }
    }
}

/// A shape or text box filled with a photo or video, a live camera, or a web page, clipped by the caller.
/// It uses the same options as the video, live video and web objects.
struct SourceFill: View {
    let object: SlideObject
    @Environment(\.slideObjectMedia) private var media
    @Environment(\.canvasDesignSize) private var design

    var body: some View {
        picture.opacity(object.styling.number("fill_opacity") ?? 1)
    }

    @ViewBuilder private var picture: some View {
        let style = object.styling
        let scaling = style.choice("media_scaling", MediaScaling.fill)
        switch style.choice("fill_style", ObjectFillKind.solid) {
        case .media:
            if let asset = media.first(where: { $0.id == style.text("fill_media_id") }) {
                MediaBackdrop(asset: asset, matte: false, scaling: scaling, playback: MoviePlayback(style: style), objectKey: object.id)
            } else {
                ObjectPlaceholder(symbol: "photo", title: "Choose media")
            }
        case .videoInput:
            VideoInputPicture(inputID: style.text("video_input_id"), scaling: scaling, mirrored: style.flag("video_input_mirror"))
        case .web:
            WebPicture(address: style.text("web_url"), canvasSize: CGSize(width: object.boxWidth * design.width, height: object.boxHeight * design.height),
                       zoom: style.number("web_zoom") ?? 1, refresh: style.number("web_refresh") ?? 0)
        case let kind where kind.isLiveInformation:
            LiveInformationFill(kind: kind, outputID: style.text("fill_output_id"), nashville: style.text("chord_style") == "nashville")
        default:
            Color.clear
        }
    }
}

struct ObjectOutline: View {
    let shape: AnyShape
    let style: ObjectStyle
    let scale: CGFloat
    var line = false
    var lineColor = "#FFFFFF"

    var body: some View {
        // A line is only its stroke, so it keeps a visible width and the object's color by default.
        let width = CGFloat(style.number("stroke_width") ?? (line ? 6 : 0)) * scale
        if width > 0 {
            let pattern: [CGFloat] = switch style.choice("stroke_style", OutlineStyle.solid) {
            case .solid: []
            case .dashed: [width * 3, width * 2]
            case .dotted: [0.1, width * 2]
            }
            let color = Color(slideHex: style.text("stroke_color") ?? (line ? lineColor : "#FFFFFF"))
            shape.stroke(color, style: StrokeStyle(lineWidth: width, lineCap: pattern.first == 0.1 ? .round : .butt, dash: pattern))
        }
    }
}

private struct ObjectShadow: ViewModifier {
    let style: ObjectStyle
    let scale: CGFloat

    func body(content: Content) -> some View {
        if style.flag("shadow_enabled") {
            let angle = (style.number("shadow_angle") ?? 90) * .pi / 180
            let distance = CGFloat(style.number("shadow_distance") ?? 8) * scale
            content.shadow(color: Color(slideHex: style.text("shadow_color") ?? "#000000").opacity(style.number("shadow_opacity") ?? 0.5),
                           radius: CGFloat(style.number("shadow_blur") ?? 12) * scale / 2,
                           x: cos(angle) * distance, y: sin(angle) * distance)
        } else {
            content
        }
    }
}

private struct ObjectFeather: ViewModifier {
    let radius: CGFloat
    let blursShape: Bool

    func body(content: Content) -> some View {
        if radius <= 0 {
            content
        } else if blursShape {
            content.blur(radius: radius / 2)
        } else {
            content.mask { Rectangle().padding(radius).blur(radius: radius / 2) }
        }
    }
}

/// Text with the case, line, list, spacing, outline, shadow, fit and scrolling settings applied.
private struct StyledSlideText: View {
    let object: SlideObject
    let size: CGSize
    let fitsLyricPreview: Bool
    /// The drawing's size when text is measured outside a view, where the environment is not set.
    var measuring: CanvasSize?
    @Environment(\.linkedTextSource) private var source
    @Environment(\.liveInformation) private var liveInformation
    @Environment(\.showsThisMac) private var here
    @Environment(\.canvasDesignSize) private var design

    private var style: ObjectStyle { object.styling }
    private var scale: CGFloat { size.width / (measuring ?? design).width }
    private var link: LinkedText { style.choice("linked_text", LinkedText.none) }

    var body: some View {
        if link.isLive, let outputID = liveInformation?.outputID, liveInformation?.nested != true || link == .timer {
            TimelineView(.periodic(from: .now, by: link.ticksQuickly ? 0.25 : 0.5)) { context in
                box(words: LiveText.words(link, object: object, outputID: outputID, at: context.date, here: here))
                    .opacity(link == .stageMessage && !LiveText.stageFlashLit(outputID: outputID, at: context.date, here: here) ? 0.3 : 1)
            }
        } else if link == .timecode {
            TimelineView(.periodic(from: .now, by: 1.0 / 30)) { context in box(words: source.words(for: object, at: context.date)) }
        } else if link == .timer {
            TimelineView(.periodic(from: .now, by: 0.25)) { context in box(words: LiveText.words(link, object: object, outputID: nil, at: context.date, here: here)) }
        } else if link.isClock {
            TimelineView(.periodic(from: .now, by: 1)) { context in box(words: source.words(for: object, at: context.date)) }
        } else if LiveTokens.hasLive(object.text) {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in box(words: LiveTokens.resolve(object.text, at: context.date, live: ScreensSessionAccess.store?.showLive(here: here))) }
        } else {
            box(words: source.words(for: object))
        }
    }

    @ViewBuilder fileprivate func box(words: String) -> some View {
        let width = size.width * object.boxWidth
        let scaling = style.choice("scaling", TextScaling.none)
        let fixedHeight: CGFloat? = scaling == .container ? nil
            : (object.height.map { $0 * size.height } ?? (scaling == .none ? nil : size.height * object.boxHeight))
        let radius = CGFloat(style.number("corner_radius") ?? 0) * scale
        let margins = EdgeInsets(top: margin("margin_top"), leading: margin("margin_left"), bottom: margin("margin_bottom"), trailing: margin("margin_right"))
        let vertical: VerticalAlignment = switch style.choice("vertical_alignment", TextVerticalAlignment.middle) {
        case .top: .top
        case .middle: .center
        case .bottom: .bottom
        }
        let lines = displayLines(words)
        let scroll = style.choice("scroll_direction", TextScrollDirection.none)
        Group {
            if fitsLyricPreview {
                text(lines, fontSize: object.fontSize * 1.32, fitting: nil).minimumScaleFactor(0.5)
                    .frame(width: width, height: size.height * 0.84).clipped()
            } else if scroll != .none {
                ScrollingSlideText(direction: scroll, speed: (style.number("scroll_speed") ?? 120) * scale,
                                   box: CGSize(width: width, height: fixedHeight ?? size.height * object.boxHeight)) {
                    text(lines, fontSize: object.fontSize, fitting: nil)
                        .fixedSize(horizontal: scroll == .left || scroll == .right, vertical: true)
                        .frame(width: scroll == .up || scroll == .down ? width - margins.leading - margins.trailing : nil)
                }
                .padding(margins)
            } else if let fixedHeight, scaling == .none {
                // Overflowing words are clipped at the box edge rather than shortened.
                text(lines, fontSize: object.fontSize, fitting: nil)
                    .padding(margins)
                    .frame(width: width, alignment: Alignment(horizontal: horizontal, vertical: .center))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: width, height: fixedHeight, alignment: Alignment(horizontal: horizontal, vertical: vertical))
            } else if let fixedHeight {
                text(lines, fontSize: scaling.grows ? 400 : object.fontSize, fitting: scaling)
                    .padding(margins)
                    .frame(width: width, height: fixedHeight, alignment: Alignment(horizontal: horizontal, vertical: vertical))
            } else {
                text(lines, fontSize: object.fontSize, fitting: nil)
                    .padding(margins)
                    .frame(width: width, alignment: Alignment(horizontal: horizontal, vertical: .center))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .background { if !style.flag("lines_only") { ObjectFill.box(style, fallback: nil, radius: radius, object: object) } }
        .overlay { ObjectOutline(shape: AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous)), style: style, scale: scale) }
        .modifier(BoxClip(radius: radius, active: fixedHeight != nil || scroll != .none))
    }

    private func margin(_ name: String) -> CGFloat { CGFloat(style.number(name) ?? 0) * scale }

    private var horizontal: HorizontalAlignment {
        switch object.alignment ?? .center { case .left: .leading; case .center: .center; case .right: .trailing }
    }
    private var alignment: TextAlignment {
        switch object.alignment ?? .center { case .left: .leading; case .center: .center; case .right: .trailing }
    }

    /// The displayed lines after the case, line and list settings. The stored words never change.
    private func displayLines(_ words: String) -> [String] {
        var text = words
        switch style.choice("capitalization", TextCapitalization.none) {
        case .none: break
        case .allCaps: text = text.uppercased()
        case .lowercase: text = text.lowercased()
        case .startCase: text = Self.capitalizeWords(text) { _, _ in true }
        case .titleCase:
            let minor: Set<String> = ["a", "an", "and", "as", "at", "but", "by", "for", "in", "nor", "of", "on", "or", "the", "to", "up"]
            text = Self.capitalizeWords(text) { word, edge in edge || !minor.contains(word.lowercased()) }
        }
        var lines = text.components(separatedBy: "\n")
        switch style.choice("line_transform", LineTransform.none) {
        case .none: break
        case .removeLineReturns: lines = [lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")]
        case .replaceLineReturns:
            lines = [lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: style.text("line_return_replacement") ?? " / ")]
        case .oneWordPerLine: lines = text.split(whereSeparator: \.isWhitespace).map(String.init)
        case .oneCharacterPerLine: lines = text.filter { !$0.isWhitespace }.map(String.init)
        }
        let list = style.choice("list_style", TextListStyle.none)
        guard list != .none else { return lines }
        var number = 0
        return lines.map { line in
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return line }
            number += 1
            switch list {
            case .bullet: return "•  " + line
            case .dash: return "–  " + line
            case .number: return "\(number).  " + line
            case .letter: return Self.letter(number) + ".  " + line
            case .none: return line
            }
        }
    }

    private static func letter(_ number: Int) -> String {
        var value = number, result = ""
        while value > 0 {
            value -= 1
            result = String(UnicodeScalar(UInt8(97 + value % 26))) + result
            value /= 26
        }
        return result
    }

    private static func capitalizeWords(_ text: String, _ capitalizes: (String, Bool) -> Bool) -> String {
        text.components(separatedBy: "\n").map { line in
            let words = line.components(separatedBy: " ")
            return words.enumerated().map { index, word in
                guard let first = word.first, capitalizes(word, index == 0 || index == words.count - 1) else { return word }
                return first.uppercased() + word.dropFirst()
            }.joined(separator: " ")
        }.joined(separator: "\n")
    }

    @ViewBuilder private func text(_ lines: [String], fontSize: Double, fitting: TextScaling?) -> some View {
        let paragraph = CGFloat(style.number("paragraph_spacing") ?? 0) * scale
        let pixels = fontSize * scale
        let spacing = max(0, ((style.number("line_height") ?? 1) - 1) * pixels + CGFloat(style.number("line_spacing") ?? 0) * scale)
        let body = Group {
            if paragraph > 0 && lines.count > 1 {
                VStack(alignment: horizontal, spacing: paragraph) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        outlined(attributed(line, pixels: pixels, offset: lines.prefix(index).reduce(0) { $0 + $1.count + 1 }))
                    }
                }
            } else {
                outlined(attributed(lines.joined(separator: "\n"), pixels: pixels, offset: 0))
            }
        }
        .multilineTextAlignment(alignment)
        .lineSpacing(spacing)
        .modifier(TextShadow(style: style, scale: scale))
        switch fitting {
        case .textDown?: body.minimumScaleFactor(0.05)
        case .textUp?: body.minimumScaleFactor(min(1, object.fontSize / 400))
        case .textUpDown?: body.minimumScaleFactor(0.02)
        default: body
        }
    }

    private func attributed(_ line: String, pixels: CGFloat, offset: Int = 0) -> AttributedString {
        var text = attributedBase(line, pixels: pixels)
        // Formatting on parts of the words. Spans count characters in the stored words, so they apply when the
        // displayed lines are those words in order (no list markers or line changes).
        guard let spans = object.spans, !spans.isEmpty, style.choice("list_style", TextListStyle.none) == .none,
              style.choice("line_transform", LineTransform.none) == .none else { return text }
        let count = line.count
        // Resolved runs combine overlapping formatting, so bold then italic shows bold italic.
        for span in TextSpan.resolved(spans, count: object.text.count) {
            let start = max(0, span.start - offset), end = min(count, span.start + span.length - offset)
            guard start < end else { continue }
            let lower = text.characters.index(text.characters.startIndex, offsetBy: start)
            let upper = text.characters.index(text.characters.startIndex, offsetBy: end)
            var shape = object
            if let family = span.fontFamily { shape.fontFamily = family }
            if span.bold == true { shape.weight = .bold } else if span.bold == false { shape.weight = .regular }
            var font = SlideFonts.font(for: shape, size: pixels * CGFloat(span.scale ?? 1))
            if span.italic ?? style.flag("italic") { font = font.italic() }
            text[lower..<upper].font = font
            if let color = span.color { text[lower..<upper].foregroundColor = Color(slideHex: color) }
            if let highlight = span.highlight { text[lower..<upper].backgroundColor = Color(slideHex: highlight) }
            if let underline = span.underline { text[lower..<upper].underlineStyle = underline ? .single : nil }
            if let strike = span.strikethrough { text[lower..<upper].strikethroughStyle = strike ? .single : nil }
        }
        return text
    }

    private func attributedBase(_ line: String, pixels: CGFloat) -> AttributedString {
        var text = AttributedString(line)
        var font = SlideFonts.font(for: object, size: pixels)
        if style.flag("italic") { font = font.italic() }
        text.font = font
        text.foregroundColor = Color(slideHex: object.color)
        if style.flag("underline") { text.underlineStyle = .single }
        if style.flag("strikethrough") { text.strikethroughStyle = .single }
        if let spacing = style.number("character_spacing"), spacing != 0 { text.kern = spacing * scale }
        switch style.choice("baseline", TextBaseline.normal) {
        case .normal: break
        case .superscript: text.baselineOffset = pixels * 0.33
        case .subscript: text.baselineOffset = -pixels * 0.2
        }
        if style.flag("lines_only"), let fill = style.text("fill_color") {
            text.backgroundColor = Color(slideHex: fill).opacity(style.number("fill_opacity") ?? 1)
        } else if let highlight = style.text("text_background_color") {
            text.backgroundColor = Color(slideHex: highlight).opacity(style.number("text_background_opacity") ?? 1)
        }
        return text
    }

    private func outlineCopy(_ text: AttributedString) -> AttributedString {
        var outline = text
        outline.foregroundColor = Color(slideHex: style.text("text_stroke_color") ?? "#000000")
        outline.backgroundColor = nil
        return outline
    }

    @ViewBuilder private func outlined(_ text: AttributedString) -> some View {
        let width = CGFloat(style.number("text_stroke_width") ?? 0) * scale
        if width > 0 {
            let outline = outlineCopy(text)
            let steps = width > 3 ? 16 : 8
            ZStack {
                ForEach(0..<steps, id: \.self) { step in
                    let angle = Double(step) * 2 * .pi / Double(steps)
                    Text(outline).offset(x: cos(angle) * width, y: sin(angle) * width)
                }
                Text(text)
            }
        } else {
            Text(text)
        }
    }
}

/// Text without a set height can draw its shadow and outline past the box, as it always has.
private struct BoxClip: ViewModifier {
    let radius: CGFloat
    let active: Bool
    func body(content: Content) -> some View {
        if active { content.clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous)) } else { content }
    }
}

extension SlideFonts {
    @MainActor static func font(for object: SlideObject, size: CGFloat) -> Font {
        let weight: Font.Weight = switch object.effectiveWeight {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        }
        if let family = object.fontFamily, resolves(family) { return Font.custom(family, fixedSize: size).weight(weight) }
        let design: Font.Design = switch object.typeface ?? .sans {
        case .sans: .default
        case .serif: .serif
        case .rounded: .rounded
        case .monospaced: .monospaced
        }
        return .system(size: size, weight: weight, design: design)
    }
}

private extension TextScaling {
    var grows: Bool { self == .textUp || self == .textUpDown }
}

private struct TextShadow: ViewModifier {
    let style: ObjectStyle
    let scale: CGFloat

    func body(content: Content) -> some View {
        switch style.values["text_shadow_enabled"] {
        case .flag(false)?:
            content
        case .flag(true)?:
            let angle = (style.number("text_shadow_angle") ?? 90) * .pi / 180
            let distance = CGFloat(style.number("text_shadow_distance") ?? 2) * scale
            content.shadow(color: Color(slideHex: style.text("text_shadow_color") ?? "#000000").opacity(style.number("text_shadow_opacity") ?? 0.65),
                           radius: CGFloat(style.number("text_shadow_blur") ?? 3) * scale,
                           x: cos(angle) * distance, y: sin(angle) * distance)
        default:
            // Text created before shadow settings keeps its original soft shadow.
            content.shadow(color: .black.opacity(0.65), radius: 3 * scale, y: 2 * scale)
        }
    }
}

/// Moves its content continuously through a clipped box, starting just outside it.
private struct ScrollingSlideText<Content: View>: View {
    let direction: TextScrollDirection
    let speed: CGFloat
    let box: CGSize
    @ViewBuilder let content: () -> Content
    @State private var contentSize = CGSize.zero
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation) { context in
            let travelled = CGFloat(context.date.timeIntervalSince(start)) * max(1, speed)
            let horizontal = direction == .left || direction == .right
            let cycle = max(1, (horizontal ? contentSize.width + box.width : contentSize.height + box.height))
            let progress = travelled.truncatingRemainder(dividingBy: cycle)
            let offset: CGSize = switch direction {
            case .left: CGSize(width: box.width - progress, height: 0)
            case .right: CGSize(width: progress - contentSize.width, height: 0)
            case .up: CGSize(width: 0, height: box.height - progress)
            case .down: CGSize(width: 0, height: progress - contentSize.height)
            case .none: .zero
            }
            content()
                .onGeometryChange(for: CGSize.self) { $0.size } action: { contentSize = $0 }
                .offset(offset)
                .frame(width: box.width, height: box.height, alignment: horizontal ? .leading : .top)
                .clipped()
        }
        .onAppear { start = Date() }
    }
}
