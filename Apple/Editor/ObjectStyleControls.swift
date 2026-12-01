import SwiftUI

/// The fill, outline, shadow, typography and build controls shared by the slide editor and the theme editor.
/// Each control sends the same option names the edit commands accept, so manual and chatbot edits match.
struct ObjectStyleControls: View {
    let object: SlideObject
    var sections: Set<StyleOption.Section> = [.shape, .text, .build]
    var showsHeadings = true
    let apply: (JSONRecord) -> Void

    private var style: ObjectStyle { object.styling }
    private var isText: Bool { object.elementKind == .text }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if sections.contains(.shape) { shape }
            if sections.contains(.text) && isText { text }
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
        let fill = style.choice("fill_style", style.text("fill_color") != nil || object.elementKind.isShape ? ObjectFillKind.solid : .none)
        if object.elementKind != .line {
            StyleRow("Fill") {
                choice(ObjectFillKind.allCases, fill, label: "Fill", name: { $0.rawValue.capitalized }) { apply(["fill_style": $0.rawValue]) }
                if fill != .none {
                    color("Fill color", style.text("fill_color") ?? (object.elementKind.isShape ? object.color : "#000000"), "fill_color")
                    if fill != .solid { color("Second color", style.text("fill_color_2") ?? "#000000", "fill_color_2") }
                    if fill == .linear { number("°", "fill_angle", 0, "Gradient angle") }
                    percent("fill_opacity", "Fill opacity")
                }
            }
        }
        StyleRow(object.elementKind == .line ? "Line" : "Outline") {
            number("W", "stroke_width", object.elementKind == .line ? 6 : 0, "Outline width")
            color("Outline color", style.text("stroke_color") ?? (object.elementKind == .line ? object.color : "#FFFFFF"), "stroke_color")
            choice(OutlineStyle.allCases, style.choice("stroke_style", OutlineStyle.solid), label: "Outline pattern", name: { $0.rawValue.capitalized }) {
                apply(["stroke_style": $0.rawValue])
            }
        }
        StyleRow("Shadow") {
            toggle("Shadow", "shadow_enabled")
            if style.flag("shadow_enabled") {
                color("Shadow color", style.text("shadow_color") ?? "#000000", "shadow_color")
                percent("shadow_opacity", "Shadow opacity", fallback: 0.5)
                number("°", "shadow_angle", 90, "Shadow angle")
                number("D", "shadow_distance", 8, "Shadow distance")
                number("B", "shadow_blur", 12, "Shadow blur")
            }
        }
        StyleRow("Edges") {
            if [.rectangle, .text, .image].contains(object.elementKind) { number("R", "corner_radius", 0, "Corner radius") }
            number("F", "feather", 0, "Feathering")
            if [.polygon, .star].contains(object.elementKind) {
                number(object.elementKind == .star ? "Pts" : "Sides", "polygon_sides", 5, object.elementKind == .star ? "Star points" : "Polygon sides")
                if object.elementKind == .star { percent("star_inner_radius", "Star inner radius", fallback: 0.45) }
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
            number("Chr", "character_spacing", 0, "Character spacing")
            number("×", "line_height", 1, "Line height")
            number("Ln", "line_spacing", 0, "Line spacing")
            number("¶", "paragraph_spacing", 0, "Paragraph spacing")
        }
        StyleRow("Margins") {
            number("L", "margin_left", 0, "Left margin")
            number("T", "margin_top", 0, "Top margin")
            number("R", "margin_right", 0, "Right margin")
            number("B", "margin_bottom", 0, "Bottom margin")
        }
        StyleRow("Highlight") {
            optionalColor("Text background", "text_background_color", "#000000")
            if style.text("text_background_color") != nil { percent("text_background_opacity", "Text background opacity") }
            toggle("Lines only", "lines_only")
        }
        StyleRow("Outline") {
            number("W", "text_stroke_width", 0, "Character outline width")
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
                percent("text_shadow_opacity", "Text shadow opacity", fallback: 0.65)
                number("°", "text_shadow_angle", 90, "Text shadow angle")
                number("D", "text_shadow_distance", 2, "Text shadow distance")
                number("B", "text_shadow_blur", 3, "Text shadow blur")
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
            if style.choice("scroll_direction", TextScrollDirection.none) != .none { number("px/s", "scroll_speed", 120, "Scroll speed") }
        }
        StyleRow("Linked") {
            choice(LinkedText.allCases, style.choice("linked_text", LinkedText.none), label: "Linked text", name: Self.linkTitle) {
                apply(["linked_text": $0.rawValue])
            }
        }
    }

    // MARK: Build

    @ViewBuilder private var build: some View {
        heading("Build")
        StyleRow("Delay") { number("s", "build_delay", 0, "Entrance delay") }
        StyleRow("Exit") {
            choice(TextAnimation.allCases, style.choice("exit_animation", TextAnimation.none), label: "Exit effect", name: { $0.rawValue.capitalized }) {
                apply(["exit_animation": $0.rawValue])
            }
            number("s", "exit_duration", 0.5, "Exit duration")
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

    private func number(_ caption: String, _ name: String, _ fallback: Double, _ title: String) -> some View {
        NumberBox(caption: caption, value: style.number(name) ?? fallback, title: title) { apply([name: $0]) }
    }

    private func percent(_ name: String, _ title: String, fallback: Double = 1) -> some View {
        NumberBox(caption: "%", value: (style.number(name) ?? fallback) * 100, title: title) { apply([name: min(1, max(0, $0 / 100))]) }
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

    private static func linkTitle(_ value: LinkedText) -> String {
        switch value {
        case .none: "None"
        case .time: "Time"
        case .timeSeconds: "Time with seconds"
        case .time24: "24-hour time"
        case .date: "Date"
        case .dateLong: "Full date"
        case .weekday: "Day of the week"
        case .slideLabel: "Slide label"
        case .presentationTitle: "Presentation title"
        case .serviceTitle: "Service title"
        case .songCredits: "Song credits"
        }
    }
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

/// The shapes offered by both editors' Shape menus. A rounded rectangle is a rectangle with a corner radius.
enum ShapeChoice: CaseIterable, Identifiable {
    case roundedRectangle, rectangle, ellipse, triangle, rightTriangle, rhombus, polygon, star, doubleArrow, arrow, line

    var id: Self { self }
    var kind: SlideElementKind {
        switch self {
        case .roundedRectangle, .rectangle: .rectangle
        case .ellipse: .ellipse
        case .triangle: .triangle
        case .rightTriangle: .rightTriangle
        case .rhombus: .rhombus
        case .polygon: .polygon
        case .star: .star
        case .doubleArrow: .doubleArrow
        case .arrow: .arrow
        case .line: .line
        }
    }
    var title: String { self == .roundedRectangle ? "Rounded rectangle" : kind.displayName }
    var symbol: String { self == .roundedRectangle ? "app" : kind.editorSymbol }
    /// The command fields that insert this shape.
    var fields: JSONRecord {
        var fields: JSONRecord = ["kind": kind.rawValue]
        if self == .roundedRectangle { fields["corner_radius"] = 40 }
        if self == .line { fields["height"] = 0.02 }
        return fields
    }
}

extension SlideElementKind {
    var editorSymbol: String {
        switch self {
        case .text: "textformat"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .image: "photo"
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
