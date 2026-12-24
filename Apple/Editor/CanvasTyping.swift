import SwiftUI
#if os(macOS)
import AppKit
typealias WordsFont = NSFont
typealias WordsColor = NSColor
typealias WordsFontDescriptor = NSFontDescriptor
#else
import UIKit
typealias WordsFont = UIFont
typealias WordsColor = UIColor
typealias WordsFontDescriptor = UIFontDescriptor
#endif

/// Typing right in a text box on the canvas, in the slide editor and in the editor for themes, stage layouts and
/// overlays. Double-clicking a text box starts it; clicking elsewhere or pressing Escape finishes it. The words are
/// saved by the same commands as the Text field, so a chatbot changes them with edit_slide_object or edit_theme_element.
@MainActor
final class CanvasTyping: ObservableObject {
    static let shared = CanvasTyping()
    /// The text box being typed in.
    @Published private(set) var objectID: String?
    /// Whether the words start selected, so typing replaces a new box's stand-in words.
    private(set) var selectsAll = false
    /// Saves words typed a moment ago. Set by the text view on the canvas.
    var save: (() -> Void)?
    /// A box double-clicking an empty place just made, taken away again when nothing is typed in it.
    private var newBox: (id: String, target: JSONRecord, undoMark: Int)?
    private weak var store: StudioStore?

    /// A box whose words come from the show, such as a clock or the current lyrics, has none of its own to type.
    static func canType(in object: SlideObject) -> Bool {
        object.elementKind == .text && object.hidden != true && object.styling.choice("linked_text", LinkedText.none) == .none
    }

    func stop() {
        guard objectID != nil else { return }
        let finish = save
        save = nil
        objectID = nil
        finish?()
        discardUnusedBox()
    }

    /// A stray double-click leaves nothing on the slide, and nothing on the Undo list.
    private func discardUnusedBox() {
        guard let box = newBox, let store else { return }
        newBox = nil
        let theme = box.target["theme_id"] as? String
        let objects = theme.map { id in store.presentationThemes.first { $0.id == id }?.elements ?? [] }
            ?? store.service.items.flatMap(\.slides).first { $0.id == box.target["slide_id"] as? String }?.objects ?? []
        guard let object = objects.first(where: { $0.id == box.id }),
              Self.isStandIn(object.text) || object.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let wasSelected = EditorObjects.selected(in: store)?.ids == [box.id]
        guard (try? store.perform("delete_editor_objects", box.target.merging(["object_ids": [box.id]]) { _, new in new })) != nil else { return }
        store.forgetSteps(since: box.undoMark, expecting: 2)
        if wasSelected, theme == nil { _ = try? store.perform("set_slide_editor", ["object_id": ""]) }
    }

    /// Words a new box holds until something is typed.
    static func isStandIn(_ words: String) -> Bool { words == "New text" || words.wholeMatch(of: /Text \d+/) != nil }

    /// Adds a text box centered at a place on the open slide or layout and puts the cursor in it.
    private func addBox(x: Double, y: Double, in store: StudioStore) throws {
        guard let target = EditorObjects.canvas(in: store) else { throw StudioError("Open the slide, theme, stage layout or overlay editor first.") }
        stop()
        let mark = store.undoMark
        // The box stays on the canvas and keeps its words where the pointer was.
        let width = max(0.15, min(0.4, 2 * min(x, 1 - x)))
        let fields = target.merging(["kind": "text", "x": x, "y": y, "width": width]) { _, new in new }
        let made = try store.perform(target["theme_id"] == nil ? "insert_slide_object" : "add_theme_element", fields)
        guard let id = (made["object_id"] ?? made["element_id"]) as? String else { return }
        try start(id, in: store)
        newBox = (id, target, mark)
    }

    /// Clicking the canvas or a list of objects takes the keyboard from a field typed in before, so keys such as
    /// Delete act on the object that was clicked.
    static func releaseKeyboard() {
        EditorKeys.shared.slideHasKeys = false
        #if os(macOS)
        for window in NSApp.windows where window.identifier?.rawValue.hasPrefix("operator") == true && window.firstResponder is NSText || window.firstResponder is NSControl {
            window.makeFirstResponder(nil)
        }
        #else
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }

    private func start(_ id: String, in store: StudioStore) throws {
        let theme = DeskNavigation.shared.destination == .themes
        let objects = theme ? store.selectedPresentationTheme?.elements : store.selectedSlide?.objects
        guard let object = objects?.first(where: { $0.id == id }) else { throw StudioError("Choose a text box on the slide or layout being edited.") }
        guard Self.canType(in: object) else {
            throw StudioError("Choose a visible text box with words of its own. Boxes linked to live information fill themselves in.")
        }
        if theme, store.themeEditorPreview { throw StudioError("Return to Layout to type in a text box.") }
        if objectID != id { stop() }
        // A new box holds stand-in words, which typing replaces. Otherwise the cursor starts after the last word.
        selectsAll = Self.isStandIn(object.text)
        let count = object.text.count
        if theme, let layout = store.selectedPresentationTheme {
            try store.perform("select_presentation_theme", ["theme_id": layout.id, "element_id": id])
        } else {
            try store.perform("set_slide_editor", ["object_id": id])
            try store.perform("set_slide_editor", ["object_id": id, "text_start": selectsAll ? 0 : count, "text_length": selectsAll ? count : 0])
        }
        PenTool.shared.cancel()
        objectID = id
    }

    func register(in store: StudioStore) {
        self.store = store
        let state = CommandField.structure([
            CommandField("typing", "boolean", "Whether a text box on the canvas is being typed in."),
            CommandField("object_id", "string", "The text box being typed in.", required: false)
        ])
        let report = { [self] () -> JSONRecord in
            var result: JSONRecord = ["typing": objectID != nil]
            result["object_id"] = objectID
            return result
        }
        store.registerNativeTool(name: "get_canvas_typing", description: "Read whether the operator is typing right in a text box on the canvas, and in which one.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { _ in report() }
        store.registerNativeTool(name: "start_canvas_typing", description: "Put the cursor in a text box on the slide, theme, stage layout or overlay being edited, ready to type, as double-clicking it does. To change the words directly, use edit_slide_object or edit_theme_element with text.",
                                 inputs: CommandField.structure([CommandField("object_id", "string", "A visible text box on the slide or layout being edited.")]),
                                 outputSchema: state) { [self, weak store] args in
            guard let store else { throw StudioError("The editor is unavailable.") }
            try start(args["object_id"] as? String ?? "", in: store)
            return report()
        }
        store.registerNativeTool(name: "add_canvas_text", description: "Add a text box centered at a point of the slide, theme, stage layout or overlay being edited, ready to type in, as double-clicking an empty place on the canvas does. When typing stops with nothing typed, the box is taken away again. To add a box with its words in one step, use insert_slide_object or add_theme_element.",
                                 inputs: CommandField.structure([CommandField("x", "number", "Horizontal center as a fraction of the width.", min: 0, max: 1),
                                                                 CommandField("y", "number", "Vertical center as a fraction of the height.", min: 0, max: 1)]),
                                 outputSchema: state) { [self, weak store] args in
            guard let store else { throw StudioError("The editor is unavailable.") }
            try addBox(x: (args["x"] as? NSNumber)?.doubleValue ?? 0.5, y: (args["y"] as? NSNumber)?.doubleValue ?? 0.5, in: store)
            return report()
        }
        store.registerNativeTool(name: "stop_canvas_typing", description: "Finish typing in a text box on the canvas and save its words, as pressing Escape or clicking elsewhere does.",
                                 inputs: CommandField.structure([]), outputSchema: state) { [self] _ in
            stop()
            return report()
        }
    }
}

/// How words typed on the canvas look: the box's own font, color, spacing and alignment at the canvas's zoom.
@MainActor
struct CanvasWords: @MainActor Equatable {
    let object: SlideObject
    /// Points per canvas pixel.
    let scale: CGFloat
    let pixels: CGFloat
    /// Room for the words, inside the box's margins.
    let width: CGFloat
    let grew: (CGFloat) -> Void

    init(object: SlideObject, scale: CGFloat, size: CGSize, grew: @escaping (CGFloat) -> Void) {
        self.object = object
        self.scale = scale
        width = size.width
        self.grew = grew
        pixels = Self.fitted(object, scale: scale, size: size)
    }

    static func == (a: CanvasWords, b: CanvasWords) -> Bool {
        a.object == b.object && a.scale == b.scale && a.pixels == b.pixels && a.width == b.width
    }

    var base: [NSAttributedString.Key: Any] { Self.base(object, pixels: pixels, scale: scale) }
    var attributed: NSAttributedString { Self.attributed(object, pixels: pixels, scale: scale) }
    var caret: WordsColor { WordsColor(Color(slideHex: object.color)) }

    /// Text that shrinks or grows to fit its box is typed at the size that fits now.
    private static func fitted(_ object: SlideObject, scale: CGFloat, size: CGSize) -> CGFloat {
        let own = object.fontSize * scale
        let range: ClosedRange<CGFloat>
        switch object.styling.choice("scaling", TextScaling.none) {
        case .none, .container: return own
        case .textDown: range = own * 0.05...own
        case .textUp: range = min(own, 400 * scale)...400 * scale
        case .textUpDown: range = 8 * scale...400 * scale
        }
        guard !object.text.isEmpty else { return min(own, range.upperBound) }
        var low = range.lowerBound, high = range.upperBound
        for _ in 0..<10 {
            let middle = (low + high) / 2
            let needed = attributed(object, pixels: middle, scale: scale)
                .boundingRect(with: CGSize(width: max(1, size.width), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            if needed.height <= size.height { low = middle } else { high = middle }
        }
        return low
    }

    private static func base(_ object: SlideObject, pixels: CGFloat, scale: CGFloat) -> [NSAttributedString.Key: Any] {
        let style = object.styling
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = switch object.alignment ?? .center { case .left: .left; case .center: .center; case .right: .right }
        paragraph.lineSpacing = max(0, ((style.number("line_height") ?? 1) - 1) * pixels + CGFloat(style.number("line_spacing") ?? 0) * scale)
        paragraph.paragraphSpacing = CGFloat(style.number("paragraph_spacing") ?? 0) * scale
        var result: [NSAttributedString.Key: Any] = [
            .font: SlideFonts.platformFont(for: object, size: pixels, italic: style.flag("italic")),
            .foregroundColor: WordsColor(Color(slideHex: object.color)),
            .paragraphStyle: paragraph
        ]
        if style.flag("underline") { result[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if style.flag("strikethrough") { result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let spacing = style.number("character_spacing"), spacing != 0 { result[.kern] = spacing * scale }
        if style.flag("lines_only"), let fill = style.text("fill_color") {
            result[.backgroundColor] = WordsColor(Color(slideHex: fill).opacity(style.number("fill_opacity") ?? 1))
        } else if let highlight = style.text("text_background_color") {
            result[.backgroundColor] = WordsColor(Color(slideHex: highlight).opacity(style.number("text_background_opacity") ?? 1))
        }
        return result
    }

    private static func attributed(_ object: SlideObject, pixels: CGFloat, scale: CGFloat) -> NSAttributedString {
        let result = NSMutableAttributedString(string: object.text, attributes: base(object, pixels: pixels, scale: scale))
        for span in TextSpan.resolved(object.spans ?? [], count: object.text.count) {
            let range = RichWords.utf16Range(object.text, start: span.start, length: span.length)
            var shape = object
            if let family = span.fontFamily { shape.fontFamily = family }
            if span.bold == true { shape.weight = .bold } else if span.bold == false { shape.weight = .regular }
            result.addAttribute(.font, value: SlideFonts.platformFont(for: shape, size: pixels * CGFloat(span.scale ?? 1),
                                                                      italic: span.italic ?? object.styling.flag("italic")), range: range)
            if let color = span.color { result.addAttribute(.foregroundColor, value: WordsColor(Color(slideHex: color)), range: range) }
            if let highlight = span.highlight { result.addAttribute(.backgroundColor, value: WordsColor(Color(slideHex: highlight)), range: range) }
            if let underline = span.underline { result.addAttribute(.underlineStyle, value: underline ? NSUnderlineStyle.single.rawValue : 0, range: range) }
            if let strike = span.strikethrough { result.addAttribute(.strikethroughStyle, value: strike ? NSUnderlineStyle.single.rawValue : 0, range: range) }
        }
        return result
    }
}

extension SlideFonts {
    /// The font a text view uses for an object's words, matching the one its slide is drawn with.
    @MainActor static func platformFont(for object: SlideObject, size: CGFloat, italic: Bool) -> WordsFont {
        let weight: WordsFont.Weight = switch object.effectiveWeight {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        }
        var font = WordsFont.systemFont(ofSize: size, weight: weight)
        if let family = object.fontFamily, resolves(family) {
            #if os(macOS)
            let strength = switch object.effectiveWeight { case .regular: 5; case .medium: 6; case .semibold: 8; case .bold: 9; case .heavy: 11 }
            font = NSFontManager.shared.font(withFamily: family, traits: [], weight: strength, size: size) ?? NSFont(name: family, size: size) ?? font
            #else
            let look = UIFontDescriptor(fontAttributes: [.family: family, .traits: [UIFontDescriptor.TraitKey.weight: weight]])
            font = UIFont(descriptor: look, size: size)
            #endif
        } else {
            let design: WordsFontDescriptor.SystemDesign = switch object.typeface ?? .sans {
            case .sans: .default
            case .serif: .serif
            case .rounded: .rounded
            case .monospaced: .monospaced
            }
            #if os(macOS)
            if let look = font.fontDescriptor.withDesign(design) { font = NSFont(descriptor: look, size: size) ?? font }
            #else
            if let look = font.fontDescriptor.withDesign(design) { font = UIFont(descriptor: look, size: size) }
            #endif
        }
        guard italic else { return font }
        #if os(macOS)
        return NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        #else
        return font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic)).map { UIFont(descriptor: $0, size: size) } ?? font
        #endif
    }
}

/// The text box while it is typed in: its own fill and outline, with an editable copy of the words over them.
struct CanvasTypingBox: View {
    let store: StudioStore
    let object: SlideObject
    let stage: CGSize
    /// The box's height in points before typing began to change it.
    let height: CGFloat
    let run: (String, JSONRecord) -> Void
    /// The command that saves the words, with the slide or layout they are on.
    let commit: (String) -> Void
    /// Slides keep which words are selected, for the format bar. Layouts format the whole box.
    let onSlide: Bool
    @State private var wordsHeight: CGFloat?
    @ObservedObject private var editor = EditorWorkspaceState.shared
    @State private var layoutSelection = (start: 0, length: 0)

    private var scale: CGFloat { stage.width / CanvasAlignment.width }
    private var style: ObjectStyle { object.styling }
    private func margin(_ name: String) -> CGFloat { CGFloat(style.number(name) ?? 0) * scale }

    private var selection: (start: Int, length: Int) {
        guard onSlide else { return layoutSelection }
        let current = editor.selection(in: store)
        return current.objectID == object.id ? (current.textStart, current.textLength) : (0, 0)
    }

    var body: some View {
        let margins = EdgeInsets(top: margin("margin_top"), leading: margin("margin_left"), bottom: margin("margin_bottom"), trailing: margin("margin_right"))
        let width = object.boxWidth * stage.width
        let room = CGSize(width: max(8, width - margins.leading - margins.trailing), height: max(8, height - margins.top - margins.bottom))
        let words = CanvasWords(object: object, scale: scale, size: room) { if wordsHeight != $0 { wordsHeight = $0 } }
        // A box that fits its words grows as they are typed; one with a set height keeps it.
        let needed = (wordsHeight ?? room.height) + margins.top + margins.bottom
        let box = object.usesNaturalCanvasHeight ? (wordsHeight == nil ? height : needed) : height
        let vertical: VerticalAlignment = switch style.choice("vertical_alignment", TextVerticalAlignment.middle) {
        case .top: .top
        case .middle: .center
        case .bottom: .bottom
        }
        SlideObjectArtwork(object: shell(height: box), size: stage)
            .overlay(alignment: Alignment(horizontal: .center, vertical: object.usesNaturalCanvasHeight ? .center : vertical)) {
                RichWordsView(text: object.text, spans: object.spans ?? [], selection: selection,
                              select: select, commit: commit, shortcut: format, canvas: words)
                    .frame(width: room.width, height: max(wordsHeight ?? room.height, words.pixels))
                    .padding(margins)
                    .accessibilityLabel("Text")
            }
            .overlay { Rectangle().strokeBorder(Desk.accent, lineWidth: 1.5).allowsHitTesting(false) }
            .onAppear {
                let count = object.text.count
                layoutSelection = CanvasTyping.shared.selectsAll ? (0, count) : (count, 0)
            }
    }

    /// The box without its words.
    private func shell(height: CGFloat) -> SlideObject {
        var shell = object
        shell.text = " "
        shell.spans = nil
        shell.height = Double(height / stage.height)
        var look = shell.styling
        look.set("scaling", nil)
        look.set("scroll_direction", nil)
        look.set("list_style", nil)
        look.set("text_background_color", nil)
        shell.style = look
        return shell
    }

    private func select(_ start: Int, _ length: Int) {
        guard onSlide else {
            if layoutSelection != (start, length) { layoutSelection = (start, length) }
            return
        }
        // Words saved as another object is chosen must not choose this box again.
        guard CanvasTyping.shared.objectID == object.id, editor.selection(in: store).objectID == object.id else { return }
        let current = selection
        guard current.start != start || current.length != length else { return }
        run("set_slide_editor", ["object_id": object.id, "text_start": start, "text_length": length])
    }

    private func format(_ field: String) {
        guard onSlide, selection.length > 0 else { return }
        run("format_selected_words", ["style": field])
    }
}
