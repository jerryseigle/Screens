import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Reads ProPresenter 7's files into Screens' own slides, sections, arrangements and layouts. ProPresenter doesn't publish
/// the format, so the field numbers come from a church's own files (docs/propresenter-inspection.md). Files are only read.
struct ProPresenterFiles {
    /// Finds or makes the media Screens uses for a file ProPresenter names. Nil when it can't be used.
    typealias MediaFinder = (_ file: MediaFile) -> MediaAsset?

    /// A photo, video or audio file as ProPresenter points to it.
    struct MediaFile: Hashable {
        enum Kind { case image, video, audio }
        var kind: Kind
        /// Where it was on the computer that added it.
        var path: String
        /// Where it is inside the ProPresenter folder, when it is kept there.
        var relativePath: String?
        var duration = 0.0
        var name: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
    }

    struct Presentation {
        var id: String
        var item: ServiceItem
        var media: [MediaAsset]
        /// Music its slides play, which play_music_track steps name by ID.
        var sounds: [MediaFile] = []
        /// How many actions its slides ran that Screens has no match for.
        var lostActions = 0
    }

    struct Playlist {
        enum Entry {
            case header(String)
            case presentation(name: String, path: String, relativePath: String?, arrangementID: String?)
            case media(name: String, MediaFile)
            /// Something this reader doesn't know, kept by name.
            case other(String)
        }
        var id: String
        var name: String
        var folder: String?
        var entries: [Entry]
    }

    /// IDs Screens gives what it brings over, so a second move finds it instead of adding it twice.
    static func screensID(_ kind: String, _ uuid: String) -> String { "propresenter-\(kind)-\(uuid.lowercased())" }

    static func trackID(_ file: MediaFile) -> String { screensID("track", MediaAsset.linkedIdentifier(for: file.relativePath ?? file.path)) }

    // MARK: Presentations

    static func presentation(_ data: Data, title: String, media find: @escaping MediaFinder) throws -> Presentation {
        guard let root = ProtoFields(data), root.has(13) || root.has(12) || root.has(3) else {
            throw StudioError("\(title) is not a ProPresenter 7 presentation.")
        }
        var used = MediaCollector(find: find)
        var lost = 0, sounds: [MediaFile] = []
        var cues: [String: StudioSlide] = [:]
        var cueOrder: [String] = []
        for cue in root.messages(13) {
            guard let id = cue.uuid(1), let slide = slide(cue, media: &used, sounds: &sounds, lostActions: &lost) else { continue }
            if cues.updateValue(slide, forKey: id) == nil { cueOrder.append(id) }
        }
        guard !cues.isEmpty else { throw StudioError("\(title) has no slides.") }

        // ProPresenter plays its groups in order, whatever order the cues are written in.
        var sections: [SongSection] = [], sectionIDs: [String: String] = [:]
        var slides: [StudioSlide] = []
        let arranged = Set(root.messages(11).flatMap { $0.uuids(3) })
        for entry in root.messages(12) {
            guard let group = entry.message(1) else { continue }
            let id = group.uuid(1) ?? UUID().uuidString
            let members = entry.uuids(2).compactMap { cues.removeValue(forKey: $0) }
            guard !members.isEmpty else { continue }
            let name = (group.text(2) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var section: SongSection?
            if !name.isEmpty || arranged.contains(id) {
                section = SongSection(id: UUID().uuidString, name: name.isEmpty ? "Section \(sections.count + 1)" : name,
                                      color: color(group.message(3))?.hex ?? SongSection.color(for: name))
                sections.append(section!)
                sectionIDs[id] = section!.id
            }
            for var slide in members {
                slide.groupID = section?.id
                if slide.label.isEmpty { slide.label = section?.name ?? SectionsAndLabels.plainLabel }
                slides.append(slide)
            }
        }
        for id in cueOrder {
            guard var slide = cues[id] else { continue }
            if slide.label.isEmpty { slide.label = SectionsAndLabels.plainLabel }
            slides.append(slide)
        }
        // A letter shows one slide in Screens, so the first slide to have it keeps it.
        var letters = Set<String>()
        for index in slides.indices { if let key = slides[index].hotKey, !letters.insert(key).inserted { slides[index].hotKey = nil } }

        // ProPresenter lists a presentation by its file's name, which can differ from the name written inside.
        var item = ServiceItem(title: title, section: "Service", kind: .message, slides: slides)
        if !sections.isEmpty { item.sections = sections }
        let arrangements = root.messages(11).compactMap { entry -> (String, SongArrangement)? in
            let order = entry.uuids(3).compactMap { sectionIDs[$0] }
            guard let id = entry.uuid(1), !order.isEmpty else { return nil }
            return (id, SongArrangement(id: screensID("arrangement", id), name: entry.text(2) ?? "Arrangement", sectionIDs: order))
        }
        if !arrangements.isEmpty {
            item.arrangements = arrangements.map(\.1)
            if let chosen = root.uuid(10) { item.arrangementID = arrangements.first { $0.0 == chosen }?.1.id }
        }
        if let song = root.message(14) { item.songCredits = credits(song) }
        if let notes = words(root, 7) { item.notes = notes }
        if root.has(15) { item.kind = .scripture }
        else if item.songCredits != nil || sections.contains(where: { SongSection.looksLikeSection($0.name) }) { item.kind = .song }
        return Presentation(id: root.uuid(2) ?? UUID().uuidString, item: item, media: used.assets, sounds: sounds, lostActions: lost)
    }

    private static func credits(_ song: ProtoFields) -> SongCredits? {
        let author = song.text(1) ?? song.text(2)
        let year = song.int(5), number = song.int(6)
        let copyright = [year > 0 ? String(year) : nil, song.text(4)].compactMap { $0 }.joined(separator: " ")
        guard author != nil || !copyright.isEmpty || number > 0 else { return nil }
        let authors = (author ?? "").split(whereSeparator: { ",;|/".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return SongCredits(authors: authors, copyright: copyright.isEmpty ? nil : copyright, ccliNumber: number > 0 ? String(number) : nil, source: "ProPresenter")
    }

    /// Notes are kept as RTF, or as plain words.
    private static func words(_ message: ProtoFields, _ field: Int) -> String? {
        guard let data = message.data(field) else { return nil }
        for candidate in [data] + (ProtoFields(data).map { inner in (1...6).compactMap(inner.data) } ?? []) where isRTF(candidate) {
            let text = FileFormats.plainText(fromRTF: candidate)
            return text.isEmpty ? nil : text
        }
        guard ProtoFields(data) == nil, let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private static func isRTF(_ data: Data) -> Bool { data.starts(with: Data("{\\rtf".utf8)) }

    /// Collects the media slides use, once each, as a service keeps them.
    struct MediaCollector {
        let find: MediaFinder
        private(set) var assets: [MediaAsset] = []
        private var ids = Set<String>()
        init(find: @escaping MediaFinder) { self.find = find }
        mutating func use(_ file: MediaFile) -> MediaAsset? {
            guard let asset = find(file) else { return nil }
            if ids.insert(asset.id).inserted { assets.append(asset) }
            return asset
        }
    }

    // MARK: Cues

    private static func slide(_ cue: ProtoFields, media: inout MediaCollector, sounds: inout [MediaFile], lostActions: inout Int) -> StudioSlide? {
        var slide = StudioSlide(label: "", theme: .ink, objects: [], triggersTheme: false)
        var hasContent = false
        for action in cue.messages(10) where action.flag(6) {
            switch action.int(9) {
            case 11:
                guard let shown = action.message(23, 2), let base = shown.message(1) else { continue }
                hasContent = true
                draw(base, on: &slide, media: &media)
                if let notes = words(shown, 2) { slide.stageNotes = notes }
                if let label = action.message(3)?.text(2)?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty { slide.label = label }
            case 2:
                guard let file = action.message(20, 5).flatMap(mediaFile) else { lostActions += 1; continue }
                if file.kind == .audio {
                    sounds.append(file)
                    slide.actions = (slide.actions ?? []) + [ShowAction(command: "play_music_track", arguments: ["track_id": .string(trackID(file))])]
                    continue
                }
                hasContent = true
                if let asset = media.use(file) { slide.backgroundMediaID = asset.id }
            case 3:
                guard let timer = action.message(25), let id = timer.message(4)?.uuid(1) else { lostActions += 1; continue }
                let commands: [String]
                switch timer.int(2) {
                case 0: commands = ["start_timer"]
                case 1: commands = ["stop_timer"]
                case 2: commands = ["reset_timer"]
                case 3: commands = ["reset_timer", "start_timer"]
                default: lostActions += 1; continue
                }
                slide.actions = (slide.actions ?? []) + commands.map { ShowAction(command: $0, arguments: ["timer_id": JSONValue(screensID("timer", id))]) }
            default: lostActions += 1
            }
        }
        guard hasContent else { return nil }
        if !cue.flag(12) { slide.disabled = true }
        // A letter is counted from A.
        if let key = cue.message(9)?.int(1), (1...26).contains(key) { slide.hotKey = String(UnicodeScalar(UInt8(64 + key))) }
        return slide
    }

    static func mediaFile(_ element: ProtoFields) -> MediaFile? {
        let kind: MediaFile.Kind
        if element.has(6) { kind = .video } else if element.has(5) { kind = .image } else if element.has(4) { kind = .audio } else { return nil }
        guard let place = element.message(2).flatMap(location) else { return nil }
        let transport = element.message(6, 3) ?? element.message(4, 3)
        return MediaFile(kind: kind, path: place.path, relativePath: place.relative, duration: transport?.number(3) ?? 0)
    }

    static func location(_ url: ProtoFields) -> (path: String, relative: String?)? {
        let relative = url.message(4)?.text(2)
        guard let text = url.text(1) else { return relative.map { ($0, $0) } }
        let path = URL(string: text).flatMap { $0.isFileURL ? $0.path : nil } ?? text.replacingOccurrences(of: "file://", with: "").removingPercentEncoding ?? text
        return (path, relative)
    }

    // MARK: Slides

    /// How a drawing of any size lies on Screens' 1920 × 1080 slide: whole, and centered.
    private struct Fit {
        var scale: Double, dx: Double, dy: Double, size: CanvasSize
        init(width: Double, height: Double, on size: CanvasSize) {
            let w = width > 0 ? width : size.width, h = height > 0 ? height : size.height
            scale = min(size.width / w, size.height / h)
            dx = (size.width - w * scale) / 2
            dy = (size.height - h * scale) / 2
            self.size = size
        }
    }

    private static func draw(_ base: ProtoFields, on slide: inout StudioSlide, media: inout MediaCollector) {
        let fit = Fit(width: base.message(6)?.number(1) ?? 0, height: base.message(6)?.number(2) ?? 0, on: .standard)
        slide.objects = objects(base, fit: fit, media: &media, keepsEmptyText: false)
        if base.flag(4), let color = color(base.message(5)) {
            slide.backgroundColor = color.hex
            slide.backgroundOpacity = color.alpha
        }
    }

    /// ProPresenter lists its objects from the front to the back.
    private static func objects(_ base: ProtoFields, fit: Fit, media: inout MediaCollector, keepsEmptyText: Bool) -> [SlideObject] {
        let elements = base.messages(1)
        var result: [SlideObject] = []
        for (index, wrapper) in elements.enumerated() {
            guard var object = object(wrapper, fit: fit, media: &media, keepsEmptyText: keepsEmptyText) else { continue }
            object.z = elements.count - index
            result.append(object)
        }
        return result.reversed()
    }

    private static func object(_ wrapper: ProtoFields, fit: Fit, media: inout MediaCollector, keepsEmptyText: Bool) -> SlideObject? {
        guard let element = wrapper.message(1) else { return nil }
        let bounds = element.message(3), origin = bounds?.message(1), size = bounds?.message(2)
        let width = (size?.number(1) ?? 0) * fit.scale, height = (size?.number(2) ?? 0) * fit.scale
        let left = (origin?.number(1) ?? 0) * fit.scale + fit.dx, top = (origin?.number(2) ?? 0) * fit.scale + fit.dy
        let canvasWidth = fit.size.width, canvasHeight = fit.size.height
        // An object wholly off the slide was never seen.
        guard left < canvasWidth, top < canvasHeight, left + width > 0, top + height > 0 else { return nil }
        var object = SlideObject(text: "")
        object.x = ((left + width / 2) / canvasWidth).clamped(0, 1)
        object.y = ((top + height / 2) / canvasHeight).clamped(0, 1)
        object.width = (width / canvasWidth).clamped(0.01, 2)
        object.height = (height / canvasHeight).clamped(0.01, 2)
        let angle = element.number(4).truncatingRemainder(dividingBy: 360)
        if angle != 0 { object.angle = angle > 180 ? angle - 360 : angle < -180 ? angle + 360 : angle }
        let opacity = element.number(5).clamped(0, 1)
        if opacity < 1 { object.opacity = opacity }
        object.name = element.text(2).map { String($0.prefix(80)) }

        var style = ObjectStyle()
        if element.flag(6) { style.set("locked", .flag(true)) }
        if element.flag(7) { style.set("keep_proportions", .flag(true)) }
        let link = link(wrapper)
        let text = element.message(13)
        let typed = text.flatMap { type($0, into: &object, style: &style, scale: fit.scale) } ?? false
        let isText = typed || link != nil || (keepsEmptyText && wrapper.int(4) & 2 != 0)
        let shape = Shape(element.message(8), width: width, height: height)

        var fillsWithMedia: MediaAsset?
        if let fill = element.message(9), fill.flag(4) {
            if let file = fill.message(3).flatMap(mediaFile) {
                fillsWithMedia = file.kind == .audio ? nil : media.use(file)
            } else if let gradient = fill.message(2) {
                let stops = gradient.messages(4).compactMap { color($0.message(1)) }
                if let first = stops.first, let last = stops.last {
                    style.set("fill_style", .text(gradient.int(1) == 1 ? "radial" : "linear"))
                    style.set("fill_color", .text(first.hex))
                    style.set("fill_color_2", .text(last.hex))
                    style.set("fill_angle", .number(turned(gradient.number(2))))
                    // A Screens gradient has one opacity.
                    style.set("fill_opacity", .number((first.alpha + last.alpha) / 2))
                    if !isText { object.color = first.hex }
                }
            } else if let solid = color(fill.message(1)) {
                style.set("fill_style", .text("solid"))
                style.set("fill_color", .text(solid.hex))
                style.set("fill_opacity", .number(solid.alpha))
                if !isText { object.color = solid.hex }
            }
        }
        let filled = style.text("fill_style") != nil
        if let stroke = element.message(10), stroke.flag(5), stroke.number(2) > 0 {
            style.set("stroke_width", .number((stroke.number(2) * fit.scale).clamped(0, 100)))
            style.set("stroke_color", .text(color(stroke.message(3))?.hex ?? "#FFFFFF"))
        }
        let stroked = style.number("stroke_width") != nil
        if let shadow = element.message(11), shadow.flag(7) { cast(shadow, "shadow", limit: 200, into: &style, scale: fit.scale) }

        if isText {
            object.kind = .text
            if let radius = shape.cornerRadius { style.set("corner_radius", .number(radius)) }
            if let asset = fillsWithMedia {
                style.set("fill_style", .text("media"))
                style.set("fill_media_id", .text(asset.id))
            }
            link?(&style)
        } else {
            guard fillsWithMedia != nil || filled || stroked else { return nil }
            if !filled { style.set("fill_style", .text("none")) }
            switch shape {
            case .rectangle(let radius):
                object.kind = .rectangle
                if let radius { style.set("corner_radius", .number(radius)) }
                if let asset = fillsWithMedia {
                    object.kind = asset.isMovie ? .video : .image
                    object.mediaID = asset.id
                    style.set("fill_style", nil)
                }
            case .ellipse: object.kind = .ellipse
            case .path(let points, let closed):
                object.kind = .path
                object.pathPoints = points
                if !closed { style.set("path_open", .flag(true)) }
            }
            if let asset = fillsWithMedia, object.kind?.showsMedia != true {
                style.set("fill_style", .text("media"))
                style.set("fill_media_id", .text(asset.id))
            }
        }
        if !style.isEmpty { object.style = style }
        return object
    }

    /// ProPresenter measures angles counterclockwise and Screens clockwise.
    private static func turned(_ angle: Double) -> Double {
        let value = (-angle).truncatingRemainder(dividingBy: 360)
        return value > 180 ? value - 360 : value < -180 ? value + 360 : value
    }

    private static func cast(_ shadow: ProtoFields, _ prefix: String, limit: Double, into style: inout ObjectStyle, scale: Double) {
        style.set(prefix + "_enabled", .flag(true))
        style.set(prefix + "_color", .text(color(shadow.message(5))?.hex ?? "#000000"))
        style.set(prefix + "_opacity", .number(shadow.number(6).clamped(0, 1)))
        style.set(prefix + "_angle", .number(turned(shadow.number(2))))
        style.set(prefix + "_distance", .number((shadow.number(3) * scale).clamped(0, limit)))
        style.set(prefix + "_blur", .number((shadow.number(4) * scale).clamped(0, limit)))
    }

    /// The outline of an object. ProPresenter writes every shape as points, whatever tool made it.
    private enum Shape {
        case rectangle(radius: Double?), ellipse, path([PathPoint], closed: Bool)

        var cornerRadius: Double? { if case .rectangle(let radius) = self { return radius }; return nil }

        init(_ path: ProtoFields?, width: Double, height: Double) {
            let kind = path?.message(3)?.int(1) ?? 1
            let points = (path?.messages(2) ?? []).map { point -> PathPoint in
                func pair(_ field: Int) -> (Double, Double) { (point.message(field)?.number(1) ?? 0, point.message(field)?.number(2) ?? 0) }
                let at = pair(1), into = pair(2), out = pair(3)
                var result = PathPoint(x: at.0, y: at.1)
                if point.flag(4) { result.inX = into.0; result.inY = into.1; result.outX = out.0; result.outY = out.1 }
                return result
            }
            let corners = Set(points.map { "\(Int(($0.x * 1000).rounded())),\(Int(($0.y * 1000).rounded()))" })
            if kind == 11, let roundness = path?.message(3)?.message(2)?.number(1) {
                self = .rectangle(radius: roundness > 0 ? (roundness * min(width, height)).clamped(0, 540) : nil)
            } else if points.count < 2 || (corners == ["0,0", "1000,0", "1000,1000", "0,1000"] && !points.contains(where: \.isCurve)) {
                self = .rectangle(radius: nil)
            } else if points.count == 4, points.allSatisfy(\.isCurve), corners == ["500,0", "1000,500", "500,1000", "0,500"] {
                self = .ellipse
            } else if points.count > PathPoint.maximumCount || (try? PathPoint.validate(points)) == nil {
                self = .rectangle(radius: nil)
            } else {
                self = .path(points, closed: path?.flag(1) ?? true)
            }
        }
    }

    /// Live information a box shows, such as a timer or the next slide's words, as a change to the object's style.
    private static func link(_ wrapper: ProtoFields) -> ((inout ObjectStyle) -> Void)? {
        for link in wrapper.messages(6) {
            func shows(_ text: LinkedText) -> (inout ObjectStyle) -> Void { { $0.set("linked_text", .text(text.rawValue)) } }
            if let timer = link.message(3), let id = timer.uuid(1) {
                return { style in
                    style.set("linked_text", .text(LinkedText.timer.rawValue))
                    style.set("linked_timer_id", .text(screensID("timer", id)))
                }
            }
            if link.has(4) { return shows(.time) }
            if let slide = link.message(10) { return shows(slide.int(1) == 1 ? .nextText : .currentText) }
            if link.has(12) { return shows(.videoCountdown) }
        }
        return nil
    }

    // MARK: Words

    /// Sets the object's words and how they look. Returns whether there are any.
    private static func type(_ text: ProtoFields, into object: inout SlideObject, style: inout ObjectStyle, scale: Double) -> Bool {
        let look = text.message(3), font = look?.message(1)
        object.fontSize = ((font?.number(2) ?? 72) * scale).clamped(8, 400)
        object.color = color(look?.message(3))?.hex ?? "#FFFFFF"
        let fontName = font?.text(1) ?? ""
        if let family = font?.text(9) { object.fontFamily = family }
        object.weight = weight(fontName, bold: font?.flag(8) ?? false)
        if font?.flag(4) == true || fontName.localizedCaseInsensitiveContains("italic") || fontName.localizedCaseInsensitiveContains("oblique") { style.set("italic", .flag(true)) }
        if look?.int(2) == 1 { style.set("capitalization", .text(TextCapitalization.allCaps.rawValue)) }
        let paragraph = look?.message(6)
        object.alignment = switch paragraph?.int(1) ?? 0 { case 1: .right; case 2: .center; default: .left }
        if let multiple = paragraph?.number(5), multiple > 0, multiple != 1 { style.set("line_height", .number(multiple.clamped(0.5, 3))) }
        if let kerning = look?.number(7), kerning != 0 { style.set("character_spacing", .number((kerning * scale).clamped(-20, 100))) }
        let vertical: TextVerticalAlignment = switch text.int(6) { case 0: .top; case 2: .bottom; default: .middle }
        let scaling: TextScaling = switch text.int(7) { case 1: .container; case 2: .textDown; case 3: .textUp; case 4: .textUpDown; default: .none }
        style.set("vertical_alignment", .text(vertical.rawValue))
        style.set("scaling", .text(scaling.rawValue))
        if let shadow = text.message(4), shadow.flag(7) { cast(shadow, "text_shadow", limit: 100, into: &style, scale: scale) }

        guard let data = text.data(5), isRTF(data),
              let rich = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) else { return false }
        return format(rich, into: &object, style: &style, scale: scale)
    }

    /// Takes the words from rich text. Its commonest look is the box's, and parts that differ keep their own.
    private static func format(_ rich: NSAttributedString, into object: inout SlideObject, style: inout ObjectStyle, scale: Double) -> Bool {
        struct Run { var text: String, size: Double, color: String?, bold: Bool, italic: Bool, underline: Bool, strike: Bool, stroke: Double }
        var runs: [Run] = [], alignments: [NSTextAlignment: Int] = [:], strokeColor: String?
        let whole = rich.string as NSString
        rich.enumerateAttributes(in: NSRange(location: 0, length: rich.length)) { values, range, _ in
            let words = whole.substring(with: range).replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\r", with: "\n")
                .replacingOccurrences(of: "\u{2029}", with: "\n").replacingOccurrences(of: "\u{FFFC}", with: "")
            guard !words.isEmpty else { return }
            let font = values[.font] as? PlatformFont
            runs.append(Run(text: words, size: Double(font?.pointSize ?? 0), color: (values[.foregroundColor] as? PlatformColor).flatMap(hex),
                            bold: font.map(isBold) ?? false, italic: font.map(isItalic) ?? false,
                            underline: (values[.underlineStyle] as? Int ?? 0) != 0, strike: (values[.strikethroughStyle] as? Int ?? 0) != 0,
                            stroke: values[.strokeWidth] as? Double ?? 0))
            if let paragraph = values[.paragraphStyle] as? NSParagraphStyle { alignments[paragraph.alignment, default: 0] += words.count }
            if let color = values[.strokeColor] as? PlatformColor { strokeColor = hex(color) }
        }
        // Blank ends come off the first and last parts, so the formatting still lines up with the words.
        while let first = runs.first {
            let trimmed = String(first.text.drop(while: \.isWhitespace))
            if trimmed.isEmpty { runs.removeFirst() } else { runs[0].text = trimmed; break }
        }
        while let last = runs.last {
            let trimmed = last.text.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            if trimmed.isEmpty { runs.removeLast() } else { runs[runs.count - 1].text = trimmed; break }
        }
        object.text = runs.map(\.text).joined()
        guard !object.text.isEmpty else { return false }

        func commonest<T: Hashable>(_ value: (Run) -> T) -> T {
            var counts: [T: Int] = [:]
            for run in runs { counts[value(run), default: 0] += run.text.count }
            // Ties go to the part that comes first, so the same file always reads the same way.
            return runs.map(value).max { counts[$0]! < counts[$1]! }!
        }
        let size = commonest(\.size), color = commonest(\.color), bold = commonest(\.bold), italic = commonest(\.italic)
        let underline = commonest(\.underline), strike = commonest(\.strike), stroke = commonest(\.stroke)
        if size > 0 { object.fontSize = (size * scale).clamped(8, 400) }
        if let color { object.color = color }
        if underline { style.set("underline", .flag(true)) }
        if strike { style.set("strikethrough", .flag(true)) }
        if stroke != 0 {
            style.set("text_stroke_width", .number((abs(stroke) / 100 * object.fontSize).clamped(0, 40)))
            style.set("text_stroke_color", .text(strokeColor ?? "#000000"))
        }
        switch alignments.max(by: { $0.value < $1.value })?.key {
        case .center?: object.alignment = .center
        case .right?: object.alignment = .right
        case .left?, .justified?: object.alignment = .left
        default: break
        }
        var spans: [TextSpan] = [], start = 0
        for run in runs {
            var span = TextSpan(start: start, length: run.text.count)
            start += run.text.count
            if run.bold != bold { span.bold = run.bold }
            if run.italic != italic { span.italic = run.italic }
            if run.underline != underline { span.underline = run.underline }
            if run.strike != strike { span.strikethrough = run.strike }
            if run.color != color { span.color = run.color }
            if size > 0, run.size > 0, abs(run.size - size) > 0.5 { span.scale = (run.size / size).clamped(0.25, 4) }
            if !span.isEmpty { spans.append(span) }
        }
        if !spans.isEmpty { object.spans = spans }
        return true
    }

    private static func weight(_ fontName: String, bold: Bool) -> SlideFontWeight {
        let style = (fontName.split(separator: "-").dropFirst().joined()).lowercased()
        if style.contains("black") || style.contains("heavy") || style.contains("extrabold") || style.contains("ultrabold") { return .heavy }
        if style.contains("semibold") || style.contains("demibold") || style.contains("demi") { return .semibold }
        if style.contains("bold") || bold { return .bold }
        return style.contains("medium") ? .medium : .regular
    }

    #if os(macOS)
    private typealias PlatformFont = NSFont
    private typealias PlatformColor = NSColor
    private static func isBold(_ font: NSFont) -> Bool { font.fontDescriptor.symbolicTraits.contains(.bold) }
    private static func isItalic(_ font: NSFont) -> Bool { font.fontDescriptor.symbolicTraits.contains(.italic) }
    private static func hex(_ color: NSColor) -> String? {
        // Rich text without a named color space means plain red, green and blue, which macOS would shift.
        (color.type == .componentBased && color.colorSpace == .genericRGB ? color : color.usingColorSpace(.sRGB)).map { Color(red: $0.redComponent, green: $0.greenComponent, blue: $0.blueComponent, alpha: 1).hex }
    }
    #else
    private typealias PlatformFont = UIFont
    private typealias PlatformColor = UIColor
    private static func isBold(_ font: UIFont) -> Bool { font.fontDescriptor.symbolicTraits.contains(.traitBold) }
    private static func isItalic(_ font: UIFont) -> Bool { font.fontDescriptor.symbolicTraits.contains(.traitItalic) }
    private static func hex(_ color: UIColor) -> String? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        return color.getRed(&r, green: &g, blue: &b, alpha: &a) ? Color(red: r, green: g, blue: b, alpha: 1).hex : nil
    }
    #endif

    struct Color {
        var red: Double, green: Double, blue: Double, alpha: Double
        var hex: String {
            String(format: "#%02X%02X%02X", Int((red.clamped(0, 1) * 255).rounded()), Int((green.clamped(0, 1) * 255).rounded()), Int((blue.clamped(0, 1) * 255).rounded()))
        }
    }

    static func color(_ message: ProtoFields?) -> Color? {
        message.map { Color(red: $0.number(1), green: $0.number(2), blue: $0.number(3), alpha: $0.number(4).clamped(0, 1)) }
    }

    // MARK: Playlists

    /// Every playlist in a library, media or audio playlist file, with the folder it is in.
    static func playlists(_ data: Data) -> [Playlist] {
        guard let root = ProtoFields(data)?.message(3) else { return [] }
        func read(_ node: ProtoFields, folder: String?) -> [Playlist] {
            let name = node.text(2) ?? "Playlist"
            if let children = node.message(12) { return children.messages(1).flatMap { read($0, folder: name) } }
            guard let id = node.uuid(1), let items = node.message(13) else { return [] }
            return [Playlist(id: id, name: name, folder: folder, entries: items.messages(1).flatMap(entries))]
        }
        // The outermost folder is the whole list, not one the church made.
        return (root.message(12)?.messages(1) ?? []).flatMap { read($0, folder: nil) }
    }

    private static func entries(_ item: ProtoFields) -> [Playlist.Entry] {
        let name = item.text(2) ?? "Untitled"
        if item.has(3) { return [.header(name)] }
        if let shown = item.message(4), let place = shown.message(1).flatMap(location) {
            return [.presentation(name: name, path: place.path, relativePath: place.relative, arrangementID: shown.uuid(2))]
        }
        if let cue = item.message(5) {
            let files = cue.messages(10).compactMap { $0.message(20, 5).flatMap(mediaFile) }
            if !files.isEmpty { return files.map { .media(name: name, $0) } }
        }
        return [.other(name)]
    }

    // MARK: Layouts

    /// The layouts of a theme.
    static func themeLayouts(_ data: Data, galleryID: String, media find: @escaping MediaFinder) -> [PresentationTheme] {
        (ProtoFields(data)?.messages(3) ?? []).enumerated().compactMap { index, entry in
            // Copies of a theme share their layouts' IDs, so each ID carries its gallery's.
            entry.message(1).flatMap { layout($0, id: galleryID + "-" + ($0.uuid(7) ?? String(index)), name: entry.text(2) ?? "Layout \(index + 1)", galleryID: galleryID, media: find) }
        }
    }

    /// Stage layouts keep the size they were drawn at.
    static func stageLayouts(_ data: Data, media find: @escaping MediaFinder) -> [PresentationTheme] {
        (ProtoFields(data)?.messages(2) ?? []).compactMap { entry in
            guard let base = entry.message(3) else { return nil }
            let name = entry.text(2) ?? "Stage layout", size = base.message(6)
            let canvas = CanvasSize(width: size?.number(1) ?? 0, height: size?.number(2) ?? 0)
            return layout(base, id: entry.uuid(1) ?? name, name: name, galleryID: ShowGalleries.stage.id,
                          canvas: canvas.width > 0 && canvas.height > 0 ? canvas.clamped() : .standard, media: find)
        }
    }

    /// ProPresenter's props, as overlays and the layouts that draw them.
    static func overlays(_ data: Data, media find: @escaping MediaFinder) -> [(overlay: OverlayDesign, layout: PresentationTheme)] {
        (ProtoFields(data)?.messages(2) ?? []).compactMap { cue in
            guard let id = cue.uuid(1), let base = cue.messages(10).compactMap({ $0.message(23, 3, 1) }).first else { return nil }
            let name = cue.text(2) ?? "Overlay"
            guard let layout = layout(base, id: id, name: name, galleryID: ShowGalleries.overlays.id, media: find) else { return nil }
            return (OverlayDesign(id: screensID("overlay", id), name: name, layoutID: layout.id), layout)
        }
    }

    private static func layout(_ base: ProtoFields, id: String, name: String, galleryID: String, canvas: CanvasSize = .standard, media find: @escaping MediaFinder) -> PresentationTheme? {
        var media = MediaCollector(find: find)
        let fit = Fit(width: base.message(6)?.number(1) ?? 0, height: base.message(6)?.number(2) ?? 0, on: canvas)
        let objects = objects(base, fit: fit, media: &media, keepsEmptyText: true)
        var theme = PresentationTheme(id: screensID("layout", id), name: name, elements: objects, galleryID: galleryID)
        theme.collectImages(from: media.assets)
        if canvas != .standard { theme.canvas = canvas }
        if base.flag(4), let color = color(base.message(5)) { theme.backgroundColor = color.hex; theme.backgroundOpacity = color.alpha }
        return theme
    }

    // MARK: Show setup

    static func timers(_ data: Data) -> [ShowTimer] {
        (ProtoFields(data)?.messages(3) ?? []).compactMap { entry in
            guard let id = entry.uuid(1), let settings = entry.message(10) else { return nil }
            var timer = ShowTimer(id: screensID("timer", id), name: entry.text(2) ?? "Timer")
            if let countdown = settings.message(1) {
                timer.duration = countdown.number(1).clamped(0, 86_400)
            } else if let target = settings.message(2) {
                // Seconds after midnight or noon.
                let seconds = Int(target.number(1)) + (target.int(2) == 1 && target.number(1) < 43_200 ? 43_200 : 0)
                timer.kind = .countdownToTime
                timer.targetTime = String(format: "%02d:%02d", (seconds / 3600) % 24, (seconds / 60) % 60)
            } else if let elapsed = settings.message(3) {
                timer.kind = .elapsed
                timer.duration = max(0, elapsed.number(2) - elapsed.number(1)).clamped(0, 86_400)
            } else { return nil }
            return timer
        }
    }

    /// Messages, with ProPresenter's tokens written as Screens' blanks: {Name}, {timer:Walk in} and {time}.
    static func messages(_ data: Data) -> [MessageTemplate] {
        (ProtoFields(data)?.messages(2) ?? []).compactMap { entry in
            guard let id = entry.uuid(1), var words = entry.text(10) ?? entry.text(2) else { return nil }
            let name = entry.text(2) ?? "Message"
            for token in entry.messages(12) + entry.messages(11) {
                guard let tokenID = token.uuid(1), words.contains(tokenID) else { continue }
                let blank = (token.text(5) ?? "Name").replacingOccurrences(of: "[{}=]", with: "", options: .regularExpression)
                let live = token.has(3) ? "timer:" + blank : token.has(4) ? "time" : blank
                words = words.replacingOccurrences(of: "${\(tokenID)}", with: "{\(live)}")
            }
            return MessageTemplate(id: screensID("message", id), name: name, template: String(words.prefix(2000)))
        }
    }

    static func savedSections(_ data: Data) -> [SavedSection] {
        (ProtoFields(data)?.messages(1) ?? []).compactMap { entry in
            guard let name = entry.text(2) else { return nil }
            let key = entry.message(4)?.int(1) ?? 0
            let letter = (1...26).contains(key) ? String(UnicodeScalar(UInt8(96 + key))) : nil
            return SavedSection(id: screensID("section", entry.uuid(1) ?? name), name: name, color: color(entry.message(3))?.hex ?? SongSection.color(for: name), hotKey: letter)
        }
    }

    static func savedLabels(_ data: Data) -> [SavedLabel] {
        (ProtoFields(data)?.messages(1) ?? []).compactMap { entry in
            guard let name = entry.text(2) else { return nil }
            return SavedLabel(id: screensID("label", name), name: name, color: color(entry.message(3))?.hex ?? "#64748B")
        }
    }
}

private extension Double {
    func clamped(_ low: Double, _ high: Double) -> Double { isFinite ? Swift.min(high, Swift.max(low, self)) : low }
}
