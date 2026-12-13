import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

/// The fill, outline, shadow, typography and build controls shared by the slide editor and the theme editor.
/// Each control sends the same option names the edit commands accept, so manual and chatbot edits match.
struct ObjectStyleControls: View {
    let object: SlideObject
    let sections: Set<StyleOption.Section>
    let showsHeadings: Bool
    /// The other objects on the slide or layout, for visibility conditions about their text.
    let siblings: [SlideObject]
    let apply: (JSONRecord) -> Void

    private let style: ObjectStyle

    init(object: SlideObject, sections: Set<StyleOption.Section> = [.shape, .text, .media, .build],
         showsHeadings: Bool = true, siblings: [SlideObject] = [], apply: @escaping (JSONRecord) -> Void) {
        self.object = object
        self.sections = sections
        self.showsHeadings = showsHeadings
        self.siblings = siblings
        self.apply = apply
        style = object.inspectorStyle
    }
    private var isText: Bool { object.elementKind == .text }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if sections.contains(.shape) { shape }
            if sections.contains(.text) && isText { text }
            if sections.contains(.media) && object.elementKind.showsSource { media }
            if sections.contains(.build) { build }
        }
        .font(Desk.font(size: 11.5, weight: .medium))
    }

    // MARK: Shape

    @ViewBuilder private var shape: some View {
        heading("Shape")
        StyleRow("Align") {
            ForEach(SlideAlignment.allCases, id: \.self) { edge in
                Button { apply(["align_to_canvas": edge.rawValue]) } label: { Image(systemName: edge.symbol) }
                    .buttonStyle(DeskIconButton(size: 24)).deskIcon(edge.title)
                    .disabled(object.isLocked)
            }
        }
        let fill = style.choice("fill_style", ObjectFillKind.none)
        if object.elementKind != .line {
            StyleRow("Fill") {
                choice(ObjectFillKind.allCases.filter { !$0.showsSource || !object.elementKind.showsSource }, fill, label: "Fill", name: Self.fillTitle) {
                    apply(["fill_style": $0.rawValue])
                }
                if fill != .none && !fill.showsSource {
                    color("Fill color", style.text("fill_color") ?? (object.elementKind.isShape ? object.color : "#000000"), "fill_color")
                    if fill != .solid { color("Second color", style.text("fill_color_2") ?? "#000000", "fill_color_2") }
                    if fill == .linear { number("°", "fill_angle", "Gradient angle") }
                }
                if fill != .none { percent("fill_opacity", "Fill opacity") }
            }
            // Like ProPresenter's fill types: the source's own settings sit under the fill.
            switch fill {
            case .media:
                StyleRow("Media") {
                    let library = ScreensSession.store.service.media
                    Picker("Fill media", selection: Binding(get: { style.text("fill_media_id") ?? "" }, set: { apply(["fill_media_id": $0]) })) {
                        Text("Choose…").tag("")
                        ForEach(library) { asset in MenuPictureLabel(asset.name, picture: MenuPicture.media(asset)).tag(asset.id) }
                    }.labelsHidden().fixedSize().accessibilityLabel("Fill media")
                }
                fitRow
                let movie = ScreensSession.store.service.media.first { $0.id == style.text("fill_media_id") }?.isMovie == true
                if movie { videoRows }
            case .videoInput:
                VideoInputControls(style: style, apply: apply)
                fitRow
            case .web:
                WebPageControls(style: style, apply: apply)
            case .screenPreview:
                StyleRow("Display") {
                    Picker("Display shown", selection: Binding(get: { style.text("fill_output_id") ?? "" }, set: { apply(["fill_output_id": $0]) })) {
                        Text("Choose…").tag("")
                        ForEach(ScreensSession.store.ownOutputs) { Text($0.name).tag($0.id) }
                    }.labelsHidden().fixedSize().accessibilityLabel("Display shown in the fill")
                }
            default:
                EmptyView()
            }
        }
        StyleRow(object.elementKind == .line ? "Line" : "Outline") {
            number("W", "stroke_width", "Outline width")
            color("Outline color", style.text("stroke_color") ?? (object.elementKind == .line ? object.color : "#FFFFFF"), "stroke_color")
            choice(OutlineStyle.allCases, style.choice("stroke_style", OutlineStyle.solid), label: "Outline pattern", name: { $0.rawValue.capitalized }) {
                apply(["stroke_style": $0.rawValue])
            }
        }
        StyleRow("Shadow") {
            toggle("Shadow", "shadow_enabled")
            if style.flag("shadow_enabled") {
                color("Shadow color", style.text("shadow_color") ?? "#000000", "shadow_color")
                percent("shadow_opacity", "Shadow opacity")
                number("°", "shadow_angle", "Shadow angle")
                number("D", "shadow_distance", "Shadow distance")
                number("B", "shadow_blur", "Shadow blur")
            }
        }
        StyleRow("Edges") {
            if [.rectangle, .text, .image, .video, .videoInput, .web].contains(object.elementKind) { number("R", "corner_radius", "Corner radius") }
            number("F", "feather", "Feathering")
            if [.polygon, .star].contains(object.elementKind) {
                number(object.elementKind == .star ? "Pts" : "Sides", "polygon_sides", object.elementKind == .star ? "Star points" : "Polygon sides")
                if object.elementKind == .star { percent("star_inner_radius", "Star inner radius") }
            }
        }
        VisibilityControls(object: object, siblings: siblings, apply: apply)
        if object.elementKind == .path {
            StyleRow("Path") {
                toggle("Open path", "path_open")
                Button("Edit Points") {
                    do { try ScreensSession.store.perform("set_path_point_editing", ["object_id": object.id]) }
                    catch { ServiceFiles.shared.issue = error.localizedDescription }
                }.buttonStyle(DeskControl()).help("Show the points to drag them. Right-click a point for more.")
            }
        }
        StyleRow("Arrange") {
            iconToggle("arrow.left.and.right.righttriangle.left.righttriangle.right", "Flip horizontally", "flip_horizontal")
            iconToggle("arrow.up.and.down.righttriangle.up.righttriangle.down", "Flip vertically", "flip_vertical")
            iconToggle(style.flag("locked") ? "lock.fill" : "lock.open", style.flag("locked") ? "Unlock object" : "Lock object", "locked")
            iconToggle(style.flag("keep_proportions") ? "link" : "link.badge.plus", "Keep proportions when resizing", "keep_proportions")
        }
    }

    // MARK: Text

    @ViewBuilder private var text: some View {
        heading("Text")
        StyleRow("Style") {
            iconToggle("italic", "Italic", "italic")
            iconToggle("underline", "Underline", "underline")
            iconToggle("strikethrough", "Strikethrough", "strikethrough")
            choice(TextBaseline.allCases, style.choice("baseline", TextBaseline.normal), label: "Baseline", name: { $0.rawValue.capitalized }) {
                apply(["baseline": $0.rawValue])
            }
        }
        StyleRow("Case") {
            choice(TextCapitalization.allCases, style.choice("capitalization", TextCapitalization.none), label: "Capitalization", name: Self.title) {
                apply(["capitalization": $0.rawValue])
            }
        }
        StyleRow("Scaling") {
            choice(TextScaling.allCases, style.choice("scaling", TextScaling.none), label: "Text scaling", name: Self.scalingTitle) {
                apply(["scaling": $0.rawValue])
            }
        }
        StyleRow("Lines") {
            choice(LineTransform.allCases, style.choice("line_transform", LineTransform.none), label: "Line transform", name: Self.title) {
                apply(["line_transform": $0.rawValue])
            }
            if style.choice("line_transform", LineTransform.none) == .replaceLineReturns {
                EditorWritingField(name: "Between lines", value: style.text("line_return_replacement") ?? " / ") { apply(["line_return_replacement": $0]) }
                    .frame(width: 96)
            }
        }
        StyleRow("Vertical") {
            choice(TextVerticalAlignment.allCases, style.choice("vertical_alignment", TextVerticalAlignment.middle), label: "Vertical alignment", name: { $0.rawValue.capitalized }) {
                apply(["vertical_alignment": $0.rawValue])
            }
        }
        StyleRow("Spacing") {
            number("Chr", "character_spacing", "Character spacing")
            number("×", "line_height", "Line height")
            number("Ln", "line_spacing", "Line spacing")
            number("¶", "paragraph_spacing", "Paragraph spacing")
        }
        StyleRow("Margins") {
            number("L", "margin_left", "Left margin")
            number("T", "margin_top", "Top margin")
            number("R", "margin_right", "Right margin")
            number("B", "margin_bottom", "Bottom margin")
        }
        StyleRow("Highlight") {
            optionalColor("Text background", "text_background_color", "#000000")
            if style.text("text_background_color") != nil { percent("text_background_opacity", "Text background opacity") }
            toggle("Lines only", "lines_only")
        }
        StyleRow("Outline") {
            number("W", "text_stroke_width", "Character outline width")
            color("Character outline color", style.text("text_stroke_color") ?? "#000000", "text_stroke_color")
        }
        StyleRow("Shadow") {
            let state = style.values["text_shadow_enabled"]
            Picker("Text shadow", selection: Binding(get: { state == .flag(true) ? 1 : state == .flag(false) ? 2 : 0 }, set: { choice in
                if choice == 0 { apply(["reset_style": ["text_shadow_enabled"]]) } else { apply(["text_shadow_enabled": choice == 1]) }
            })) {
                Text("Standard").tag(0)
                Text("Custom").tag(1)
                Text("None").tag(2)
            }.labelsHidden().fixedSize()
            if state == .flag(true) {
                color("Text shadow color", style.text("text_shadow_color") ?? "#000000", "text_shadow_color")
                percent("text_shadow_opacity", "Text shadow opacity")
                number("°", "text_shadow_angle", "Text shadow angle")
                number("D", "text_shadow_distance", "Text shadow distance")
                number("B", "text_shadow_blur", "Text shadow blur")
            }
        }
        StyleRow("List") {
            choice(TextListStyle.allCases, style.choice("list_style", TextListStyle.none), label: "List style", name: { $0.rawValue.capitalized }) {
                apply(["list_style": $0.rawValue])
            }
        }
        StyleRow("Scrolling") {
            choice(TextScrollDirection.allCases, style.choice("scroll_direction", TextScrollDirection.none), label: "Scroll direction", name: { $0.rawValue.capitalized }) {
                apply(["scroll_direction": $0.rawValue])
            }
            if style.choice("scroll_direction", TextScrollDirection.none) != .none { number("px/s", "scroll_speed", "Scroll speed") }
        }
        StyleRow("Linked") {
            choice(LinkedText.allCases, style.choice("linked_text", LinkedText.none), label: "Linked text", name: Self.linkTitle) {
                apply(["linked_text": $0.rawValue])
            }
        }
        LinkedSourceControls(style: style, apply: apply)
    }

    // MARK: Media

    /// Like ProPresenter's media fill options: how the picture fits, and for a video its playback.
    @ViewBuilder private var media: some View {
        heading(object.elementKind == .videoInput ? "Live video" : object.elementKind == .web ? "Web page" : "Media")
        if object.elementKind == .videoInput { VideoInputControls(style: style, apply: apply) }
        if object.elementKind == .web { WebPageControls(style: style, apply: apply) } else { fitRow }
        if object.elementKind == .video { videoRows }
    }

    private var fitRow: some View {
        StyleRow("Fit") {
            choice(MediaScaling.allCases, style.choice("media_scaling", MediaScaling.fill), label: "Media scaling", name: { $0.rawValue.capitalized }) {
                apply(["media_scaling": $0.rawValue])
            }
        }
    }

    @ViewBuilder private var videoRows: some View {
        StyleRow("Playback") {
            choice(VideoEnding.allCases, style.choice("video_ending", VideoEnding.loop), label: "At the end",
                   name: { $0 == .loop ? "Loop" : "Stop on last frame" }) { apply(["video_ending": $0.rawValue]) }
            number("×", "video_rate", "Playback speed")
        }
        StyleRow("Trim") {
            number("In", "video_start", "Start point in seconds")
            NumberBox(caption: "Out", value: style.number("video_end") ?? 0, title: "End point in seconds. 0 plays to the end.") { value in
                apply(value > 0 ? ["video_end": value] : ["reset_style": ["video_end"]])
            }
        }
        StyleRow("Sound") {
            toggle("Play sound", "video_sound")
            if style.flag("video_sound") { percent("video_volume", "Volume") }
        }
    }

    private static func fillTitle(_ kind: ObjectFillKind) -> String { kind.title }

    // MARK: Build

    @ViewBuilder private var build: some View {
        heading("Build")
        StyleRow("Delay") { number("s", "build_delay", "Entrance delay") }
        StyleRow("Exit") {
            choice(TextAnimation.allCases, style.choice("exit_animation", TextAnimation.none), label: "Exit effect", name: { $0.rawValue.capitalized }) {
                apply(["exit_animation": $0.rawValue])
            }
            number("s", "exit_duration", "Exit duration")
            NumberBox(caption: "After", value: style.number("exit_after") ?? 0, title: "Seconds before the exit") { value in
                apply(value > 0 ? ["exit_after": value] : ["reset_style": ["exit_after"]])
            }
        }
    }

    // MARK: Pieces

    @ViewBuilder private func heading(_ title: String) -> some View {
        if showsHeadings {
            Text(title).font(Desk.font(size: 12, weight: .semibold)).padding(.top, 4).accessibilityAddTraits(.isHeader)
        }
    }

    private func number(_ caption: String, _ name: String, _ title: String) -> some View {
        NumberBox(caption: caption, value: style.number(name) ?? 0, title: title) { apply([name: $0]) }
    }

    private func percent(_ name: String, _ title: String) -> some View {
        NumberBox(caption: "%", value: (style.number(name) ?? 1) * 100, title: title) { apply([name: min(1, max(0, $0 / 100))]) }
    }

    private func color(_ title: String, _ hex: String, _ name: String) -> some View {
        EditorColorWell(title: title, hex: hex, showsTitle: false) { apply([name: $0]) }.help(title)
    }

    @ViewBuilder private func optionalColor(_ title: String, _ name: String, _ fallback: String) -> some View {
        if let hex = style.text(name) {
            color(title, hex, name)
            Button { apply([name: ""]) } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(DeskIconButton(size: 22)).deskIcon("Remove " + title.lowercased())
        } else {
            Button("Add") { apply([name: fallback]) }.buttonStyle(DeskControl()).deskIcon("Add " + title.lowercased())
        }
    }

    @ViewBuilder private func toggle(_ title: String, _ name: String) -> some View {
        let control = Toggle(title, isOn: Binding(get: { style.flag(name) }, set: { apply([name: $0]) }))
        #if os(macOS)
        control.toggleStyle(.checkbox).fixedSize()
        #else
        control.fixedSize()
        #endif
    }

    private func iconToggle(_ symbol: String, _ title: String, _ name: String) -> some View {
        let on = style.flag(name)
        return Button { apply([name: !on]) } label: { Image(systemName: symbol) }
            .buttonStyle(DeskIconButton(size: 26, active: on)).deskIcon(title)
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func choice<T: Hashable>(_ options: [T], _ current: T, label: String, name: @escaping (T) -> String, choose: @escaping (T) -> Void) -> some View {
        Picker(label, selection: Binding(get: { current }, set: choose)) {
            ForEach(options, id: \.self) { Text(name($0)).tag($0) }
        }.labelsHidden().fixedSize().accessibilityLabel(label)
    }

    private static func title<T: RawRepresentable>(_ value: T) -> String where T.RawValue == String {
        value.rawValue.replacingOccurrences(of: "_", with: " ").capitalized
    }

    private static func scalingTitle(_ value: TextScaling) -> String {
        switch value {
        case .none: "None"
        case .container: "Container up or down"
        case .textUp: "Text up"
        case .textDown: "Text down"
        case .textUpDown: "Text up or down"
        }
    }

    private static func linkTitle(_ value: LinkedText) -> String { value.title }
}

/// A caption beside its controls. Controls that don't fit continue on the next line, so a narrow inspector never overflows.
struct StyleRow<Controls: View>: View {
    let title: String
    @ViewBuilder let controls: () -> Controls

    init(_ title: String, @ViewBuilder controls: @escaping () -> Controls) {
        self.title = title
        self.controls = controls
    }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Text(title).font(Desk.font(size: 11, weight: .semibold)).foregroundStyle(Desk.secondary)
                .lineLimit(1).minimumScaleFactor(0.85)
                .frame(width: 72, alignment: .leading).frame(minHeight: 26)
            FlowRow(spacing: 6) { controls() }
            Spacer(minLength: 0)
        }
    }
}

/// Places views left to right and starts a new line when the next one would not fit.
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: rows.map(\.width).max() ?? 0, height: rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), anchor: .topLeading, proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty, rows[rows.count - 1].width + spacing + size.width > width { rows.append(Row()) }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}

/// Copy Style, Paste Style and Reset, available for slide and layout objects alike.
struct ObjectStyleClipboard: View {
    let store: StudioStore
    let target: JSONRecord
    let run: DeskRun

    var body: some View {
        HStack(spacing: 6) {
            Button("Copy Style") { run("copy_object_style", target) }
            Button("Paste Style") { run("paste_object_style", target) }.disabled(store.copiedObjectStyle == nil)
            Button("Reset Style") {
                var fields = target
                fields["reset_style"] = ["all"]
                run(target["object_id"] != nil ? "edit_slide_object" : "edit_theme_element", fields)
            }
        }
        .buttonStyle(DeskControl())
    }
}

extension SlideElementKind {
    var editorSymbol: String {
        switch self {
        case .text: "textformat"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .image: "photo"
        case .video: "film"
        case .videoInput: "video"
        case .web: "globe"
        case .path: "pencil.and.outline"
        case .triangle: "triangle"
        case .rightTriangle: "righttriangle"
        case .rhombus: "rhombus"
        case .polygon: "pentagon"
        case .star: "star"
        case .arrow: "arrow.right"
        case .doubleArrow: "arrow.left.and.right"
        case .line: "line.diagonal"
        }
    }
}

extension ObjectArrangement {
    var symbol: String {
        switch self {
        case .alignX: "align.horizontal.center"
        case .alignY: "align.vertical.center"
        case .distributeX: "distribute.horizontal.center"
        case .distributeY: "distribute.vertical.center"
        case .centerX: "arrow.left.and.right.square"
        case .centerY: "arrow.up.and.down.square"
        case .alignLeft: "align.horizontal.left"
        case .alignRight: "align.horizontal.right"
        case .alignTop: "align.vertical.top"
        case .alignBottom: "align.vertical.bottom"
        }
    }
}

extension SlideAlignment {
    var title: String {
        switch self {
        case .left: "Align to left edge"
        case .center: "Center horizontally"
        case .right: "Align to right edge"
        case .top: "Align to top edge"
        case .middle: "Center vertically"
        case .bottom: "Align to bottom edge"
        }
    }
    var symbol: String {
        switch self {
        case .left: "align.horizontal.left"
        case .center: "align.horizontal.center"
        case .right: "align.horizontal.right"
        case .top: "align.vertical.top"
        case .middle: "align.vertical.center"
        case .bottom: "align.vertical.bottom"
        }
    }
}

/// Which camera a live video object shows, whether it is mirrored, and the camera permission it needs.
struct VideoInputControls: View {
    let style: ObjectStyle
    let apply: (JSONRecord) -> Void
    @ObservedObject private var inputs = VideoInputs.shared

    var body: some View {
        let current = style.text("video_input_id") ?? ""
        StyleRow("Input") {
            Picker("Input", selection: Binding(get: { current }, set: { apply(["video_input_id": $0]) })) {
                Text("Default camera").tag("")
                ForEach(inputs.devices) { device in Text(device.name).tag(device.id) }
                if !current.isEmpty && !inputs.devices.contains(where: { $0.id == current }) {
                    Text("Disconnected input").tag(current)
                }
            }.labelsHidden().fixedSize().accessibilityLabel("Live video input")
            .onAppear { inputs.refresh() }
            let mirrored = style.flag("video_input_mirror")
            Button { apply(["video_input_mirror": !mirrored]) } label: { Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
                .buttonStyle(DeskIconButton(size: 26, active: mirrored)).deskIcon("Mirror the live video")
        }
        if inputs.access != "authorized" {
            StyleRow("Access") {
                if inputs.access == "not_determined" {
                    Button("Allow Camera Access") {
                        Task { try? await ScreensSession.store.performAsync("request_video_input_access") }
                    }.buttonStyle(DeskControl())
                } else {
                    #if os(macOS)
                    Button("Open Privacy Settings") { _ = try? ScreensSession.store.perform("open_privacy_settings", ["kind": "camera"]) }
                        .buttonStyle(DeskControl()).help("Camera access is off. Turn on Screens in System Settings to see this input.")
                    #else
                    Text("Camera access is off. Turn it on in Settings › Privacy & Security › Camera.")
                        .font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true)
                    #endif
                }
            }
        }
    }
}

/// A web object's address, zoom and automatic reload, with a button that reloads it now.
/// What a timer or ticker box reads from: the timer it counts, or the feed or text file it scrolls.
struct LinkedSourceControls: View {
    let style: ObjectStyle
    let apply: (JSONRecord) -> Void

    var body: some View {
        switch style.choice("linked_text", LinkedText.none) {
        case .timer:
            let timers = ScreensSessionAccess.store?.showSetup.timers ?? []
            StyleRow("Timer") {
                Picker("Timer", selection: Binding(get: { style.text("linked_timer_id") ?? "" }, set: { apply(["linked_timer_id": $0]) })) {
                    Text("Choose a timer").tag("")
                    ForEach(timers) { Text($0.name).tag($0.id) }
                }.labelsHidden().frame(maxWidth: 200).disabled(timers.isEmpty)
                .help(timers.isEmpty ? "Make a timer in the Controls drawer's Timers tab first." : "The timer this box counts")
            }
        case .ticker:
            let source = style.text("ticker_source") ?? ""
            StyleRow("Feed") {
                EditorWritingField(name: "Ticker feed", value: source, emptyHint: "RSS address or text file") { apply(["ticker_source": $0]) }
                    .frame(minWidth: 180, maxWidth: 260)
                #if os(macOS)
                Button {
                    do { try ScreensSession.store.perform("open_file_chooser", ["purpose": "ticker_file"]) }
                    catch { ServiceFiles.shared.issue = error.localizedDescription }
                } label: { Image(systemName: "doc.text") }
                    .buttonStyle(DeskIconButton(size: 26)).deskIcon("Choose a text file to scroll, one item per line")
                #endif
            }
            if style.choice("scroll_direction", TextScrollDirection.none) == .none {
                StyleRow("") {
                    Button("Scroll it") { apply(["scroll_direction": TextScrollDirection.left.rawValue]) }.buttonStyle(DeskControl())
                        .help("Scroll the ticker from right to left")
                }
            }
        case .currentSlideElement, .nextSlideElement:
            // Names given to slide objects in this service, so the box can be pointed at one without typing.
            let names = Array(Set((ScreensSessionAccess.store?.service.items ?? []).flatMap(\.slides).flatMap(\.objects).compactMap(\.name))).sorted()
            let name = style.text("linked_element_name") ?? ""
            StyleRow("Box name") {
                EditorWritingField(name: "Slide box name", value: name, emptyHint: "Such as Translation") { apply(["linked_element_name": $0]) }
                    .frame(minWidth: 140, maxWidth: 200)
                Menu {
                    ForEach(names, id: \.self) { choice in
                        Toggle(choice, isOn: Binding(get: { choice == name }, set: { if $0 { apply(["linked_element_name": choice]) } }))
                    }
                } label: { Image(systemName: "list.bullet") }
                .menuStyle(.borderlessButton).fixedSize().disabled(names.isEmpty)
                .help(names.isEmpty ? "Name a slide's text box in the slide editor's Name field first." : "Choose a name used on this service's slides")
            }
        default: EmptyView()
        }
    }

}

struct WebPageControls: View {
    let style: ObjectStyle
    let apply: (JSONRecord) -> Void
    var body: some View {
        let address = style.text("web_url") ?? ""
        StyleRow("Address") {
            EditorWritingField(name: "Web address", value: address, emptyHint: "https://") { apply(["web_url": $0]) }
                .frame(minWidth: 180, maxWidth: 260)
            Button {
                do { try ScreensSession.store.perform("reload_web_page", ["url": address]) }
                catch { ServiceFiles.shared.issue = error.localizedDescription }
            } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(DeskIconButton(size: 26)).deskIcon("Reload the page").disabled(address.isEmpty)
        }
        StyleRow("Zoom") {
            NumberBox(caption: "%", value: (style.number("web_zoom") ?? 1) * 100, title: "Page zoom") { apply(["web_zoom": min(4, max(0.25, $0 / 100))]) }
        }
        StyleRow("Reload") {
            NumberBox(caption: "s", value: style.number("web_refresh") ?? 0, title: "Reload every this many seconds. 0 never reloads.") { value in
                apply(value > 0 ? ["web_refresh": value] : ["reset_style": ["web_refresh"]])
            }
        }
    }
}

/// Show an object only when conditions are met, like ProPresenter's Visibility section. Every change sends the whole
/// rule with the visibility option of the edit commands; turning it off sends an empty list of conditions.
struct VisibilityControls: View {
    let object: SlideObject
    /// The other objects on the slide or layout, for conditions about their text.
    let siblings: [SlideObject]
    let apply: (JSONRecord) -> Void
    @ObservedObject private var inputs = VideoInputs.shared

    private var rule: ObjectVisibility? { object.visibility }
    private var hasOtherObject: Bool { siblings.contains { $0.id != object.id } }

    var body: some View {
        StyleRow("Visibility") {
            Toggle("Only when", isOn: Binding(get: { rule != nil }, set: { on in
                send(on ? ObjectVisibility(conditions: [defaultCondition(.broadcast)]) : nil)
            }))
            #if os(macOS)
            .toggleStyle(.checkbox)
            #endif
            .fixedSize()
            if let rule {
                Picker("Match", selection: Binding(get: { rule.match }, set: { match in
                    var next = rule; next.match = match; send(next)
                })) {
                    Text("All are met").tag(ObjectVisibility.Match.all)
                    Text("Any is met").tag(ObjectVisibility.Match.any)
                }.labelsHidden().fixedSize().accessibilityLabel("Visibility match")
            }
        }
        if let rule {
            ForEach(rule.conditions.indices, id: \.self) { index in
                StyleRow("") { conditionRow(rule, index) }
            }
            StyleRow("") {
                Button("Add Condition") {
                    var next = rule
                    next.conditions.append(defaultCondition(hasOtherObject ? .objectText : .broadcast))
                    send(next)
                }
                .buttonStyle(DeskControl()).disabled(rule.conditions.count >= ObjectVisibility.maximumConditions)
            }
        }
    }

    @ViewBuilder private func conditionRow(_ rule: ObjectVisibility, _ index: Int) -> some View {
        let condition = rule.conditions[index]
        Picker("Condition", selection: Binding(get: { condition.kind }, set: { kind in
            var next = rule; next.conditions[index] = defaultCondition(kind); send(next)
        })) {
            ForEach(VisibilityCondition.Kind.allCases, id: \.self) { kind in
                Text(Self.title(kind)).tag(kind).disabled(kind == .objectText && !hasOtherObject)
            }
        }.labelsHidden().fixedSize().accessibilityLabel("Condition type")
        switch condition.kind {
        case .objectText:
            Picker("Object", selection: Binding(get: { condition.objectID ?? "" }, set: { id in
                var next = rule; next.conditions[index].objectID = id; send(next)
            })) {
                ForEach(siblings.filter { $0.id != object.id }) { other in Text(other.editorName(media: [])).tag(other.id) }
            }.labelsHidden().fixedSize().accessibilityLabel("Object to check")
        case .videoInput:
            Picker("Input", selection: Binding(get: { condition.inputID ?? "" }, set: { id in
                var next = rule; next.conditions[index].inputID = id.isEmpty ? nil : id; send(next)
            })) {
                Text("Any camera").tag("")
                ForEach(inputs.devices) { Text($0.name).tag($0.id) }
            }.labelsHidden().fixedSize().accessibilityLabel("Camera to check").onAppear { inputs.refresh() }
        case .display:
            Picker("Display", selection: Binding(get: { condition.outputIDs?.first ?? "" }, set: { id in
                var next = rule; next.conditions[index].outputIDs = [id]; send(next)
            })) {
                ForEach(ScreensSession.store.ownOutputs) { Text($0.name).tag($0.id) }
            }.labelsHidden().fixedSize().accessibilityLabel("Display to check")
        default:
            EmptyView()
        }
        Picker("State", selection: Binding(get: { condition.state }, set: { state in
            var next = rule; next.conditions[index].state = state; send(next)
        })) {
            ForEach(condition.kind.states, id: \.self) { Text(Self.stateTitle($0)).tag($0) }
        }.labelsHidden().fixedSize().accessibilityLabel("Condition state")
        Button {
            var next = rule
            next.conditions.remove(at: index)
            send(next.conditions.isEmpty ? nil : next)
        } label: { Image(systemName: "minus.circle") }
            .buttonStyle(DeskIconButton(size: 22)).deskIcon("Remove condition")
    }

    private func defaultCondition(_ kind: VisibilityCondition.Kind) -> VisibilityCondition {
        var condition = VisibilityCondition(kind: kind, state: kind.states[0])
        switch kind {
        case .objectText: condition.objectID = siblings.first { $0.id != object.id && $0.elementKind == .text }?.id ?? siblings.first { $0.id != object.id }?.id
        case .display: condition.outputIDs = ScreensSession.store.ownOutputs.first.map { [$0.id] }
        default: break
        }
        return condition
    }

    private func send(_ rule: ObjectVisibility?) {
        apply(["visibility": rule?.record ?? ["conditions": [JSONRecord]()]])
    }

    static func title(_ kind: VisibilityCondition.Kind) -> String {
        switch kind {
        case .objectText: "Slide object"
        case .broadcast: "Broadcast"
        case .media: "Media"
        case .videoInput: "Live video input"
        case .display: "Display"
        }
    }

    static func stateTitle(_ state: String) -> String {
        switch state {
        case "has_text": "has text"
        case "no_text": "has no text"
        case "is_not": "is not"
        default: state.replacingOccurrences(of: "_", with: " ")
        }
    }
}
