import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A slide's words with their formatting showing. Select words with the mouse and format them with the bar
/// underneath, or with Command-B, Command-I and Command-U. The selection is the slide editor's text selection
/// (set_slide_editor text_start and text_length), and every button runs format_text or clear_text_formatting on it,
/// so a chatbot selects and formats the same words the operator does.
extension SlideObject {
    /// Whether every part of the words has a style, counting the box's own bold and italic.
    func hasStyle(_ field: String, throughout parts: [TextSpan]) -> Bool {
        guard !parts.isEmpty else { return false }
        return parts.allSatisfy { part in
            switch field {
            case "bold": part.bold ?? (effectiveWeight == .bold)
            case "italic": part.italic ?? styling.flag("italic")
            case "underline": part.underline == true
            default: part.strikethrough == true
            }
        }
    }
}

struct EditorRichTextField: View {
    let store: StudioStore
    let object: SlideObject
    let run: DeskRun
    let commit: (String) -> Void
    @ObservedObject private var editor = EditorWorkspaceState.shared

    private var selection: (start: Int, length: Int) {
        let current = editor.selection(in: store)
        return current.objectID == object.id ? (current.textStart, current.textLength) : (0, 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Text").font(Desk.font(size: 11, weight: .semibold)).foregroundStyle(Desk.secondary)
            RichWordsView(text: object.text, spans: object.spans ?? [], selection: selection,
                          select: { start, length in select(start, length) },
                          commit: commit,
                          shortcut: { toggle($0) })
                .frame(minHeight: 68)
                .background(.white.opacity(0.06), in: Desk.rounded(8))
                .overlay { Desk.rounded(8).strokeBorder(Desk.edge.opacity(0.7), lineWidth: 1).allowsHitTesting(false) }
                .accessibilityLabel("Text")
            formatBar
        }
    }

    // MARK: Format bar

    private var look: [TextSpan] {
        let range = selection
        guard range.length > 0 else { return [] }
        return TextSpan.look(of: object.spans ?? [], start: range.start, length: range.length, count: object.text.count)
    }

    private var formatBar: some View {
        let parts = look
        let active = !parts.isEmpty
        let scale = parts.first?.scale ?? 1
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                trait("bold", symbol: "bold", label: "Bold (Command-B)", on: isOn("bold", parts))
                trait("italic", symbol: "italic", label: "Italic (Command-I)", on: isOn("italic", parts))
                trait("underline", symbol: "underline", label: "Underline (Command-U)", on: isOn("underline", parts))
                trait("strikethrough", symbol: "strikethrough", label: "Strike through", on: isOn("strikethrough", parts))
                Divider().frame(height: 16)
                Button { format(["scale": Self.step(scale, by: -1)]) } label: { Image(systemName: "textformat.size.smaller") }
                    .buttonStyle(DeskIconButton()).deskIcon("Smaller").disabled(!active || scale <= Self.sizes.first!)
                Text(active ? "\(Int((scale * 100).rounded()))%" : "–").font(Desk.font(size: 10.5).monospacedDigit()).foregroundStyle(Desk.secondary).frame(width: 34)
                Button { format(["scale": Self.step(scale, by: 1)]) } label: { Image(systemName: "textformat.size.larger") }
                    .buttonStyle(DeskIconButton()).deskIcon("Larger").disabled(!active || scale >= Self.sizes.last!)
                Spacer(minLength: 4)
                Button { run("clear_text_formatting", ["object_id": object.id, "start": selection.start, "length": selection.length]) } label: { Image(systemName: "eraser") }
                    .buttonStyle(DeskIconButton()).deskIcon("Clear formatting on the selected words").disabled(!active || parts.allSatisfy(\.isEmpty))
            }
            HStack(spacing: 8) {
                colorRow(title: "Color", field: "color", current: parts.first?.color, colors: ["#FFFFFF", "#FFD60A", "#FF9F0A", "#FF453A", "#30D158", "#64D2FF", "#BF5AF2"])
                Divider().frame(height: 16)
                colorRow(title: "Highlight", field: "highlight", current: parts.first?.highlight, colors: ["#FFD60A", "#30D158", "#64D2FF", "#FF453A"])
            }.disabled(!active)
            HStack(spacing: 6) {
                Menu {
                    Button("Box font") { format(["font_family": ""]) }
                    Divider()
                    ForEach(SlideFonts.families, id: \.self) { family in Button(family) { format(["font_family": family]) } }
                } label: { Label(parts.first?.fontFamily ?? "Box font", systemImage: "textformat").lineLimit(1) }
                    .macMenuStyle().fixedSize().disabled(!active)
                Spacer()
                Text(active ? "\(selection.length) characters selected" : "Select words to format them")
                    .font(Desk.font(size: 10.5)).foregroundStyle(Desk.quiet)
            }
        }
    }

    private func trait(_ field: String, symbol: String, label: String, on: Bool) -> some View {
        Button { toggle(field) } label: { Image(systemName: symbol).frame(width: 18) }
            .buttonStyle(DeskIconButton(active: on)).deskIcon(label)
            .accessibilityValue(on ? "On" : "Off")
            .disabled(selection.length == 0)
    }

    private func colorRow(title: String, field: String, current: String?, colors: [String]) -> some View {
        HStack(spacing: 5) {
            Text(title).font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary)
            ForEach(colors, id: \.self) { color in
                Button { format([field: current?.uppercased() == color ? "" : color]) } label: {
                    Circle().fill(Color(slideHex: color)).frame(width: 14, height: 14)
                        .overlay { Circle().strokeBorder(current?.uppercased() == color ? Desk.accent : .white.opacity(0.25), lineWidth: current?.uppercased() == color ? 2 : 1) }
                }.buttonStyle(.plain).deskIcon(title + " " + color)
            }
            EditorColorWell(title: title, hex: current ?? "#FFFFFF", showsTitle: false) { format([field: $0]) }
            if current != nil {
                Button { format([field: ""]) } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain).foregroundStyle(Desk.secondary).deskIcon("Remove " + title.lowercased())
            }
        }
    }

    static let sizes: [Double] = [0.5, 0.65, 0.8, 1, 1.25, 1.5, 2, 2.5, 3]
    static func step(_ scale: Double, by direction: Int) -> Double {
        if direction > 0 { return sizes.first { $0 > scale + 0.001 } ?? sizes.last! }
        return sizes.last { $0 < scale - 0.001 } ?? sizes.first!
    }

    private func format(_ fields: JSONRecord) {
        let range = selection
        guard range.length > 0 else { return }
        run("format_text", fields.merging(["object_id": object.id, "start": range.start, "length": range.length]) { _, value in value })
    }

    private func isOn(_ field: String, _ parts: [TextSpan]) -> Bool { object.hasStyle(field, throughout: parts) }

    /// Bold, italic, underline and strikethrough switch through format_selected_words, the same command the Format
    /// menu, Command-B, I and U and a chatbot use.
    private func toggle(_ field: String) {
        guard selection.length > 0 else { return }
        run("format_selected_words", ["style": field])
    }

    private func select(_ start: Int, _ length: Int) {
        let current = selection
        guard current.start != start || current.length != length else { return }
        run("set_slide_editor", ["object_id": object.id, "text_start": start, "text_length": length])
    }
}

/// Formatted words for the text views that edit them, in the slide editor and the Flow Editor: the words drawn with
/// their spans, and conversions between the characters spans count and the UTF-16 units text views count.
enum RichWords {
    #if os(macOS)
    static func base(size: CGFloat = 13) -> [NSAttributedString.Key: Any] { [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.white.withAlphaComponent(0.92)] }

    /// The words with their resolved formatting, at the field's own size.
    static func attributed(_ text: String, spans: [TextSpan], size: CGFloat = 13) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: base(size: size))
        for run in TextSpan.resolved(spans, count: text.count) {
            let range = utf16Range(text, start: run.start, length: run.length)
            var font = NSFont.systemFont(ofSize: size * CGFloat(min(2, max(0.6, run.scale ?? 1))))
            if let family = run.fontFamily, let chosen = NSFont(name: family, size: font.pointSize) ?? NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: font.pointSize) { font = chosen }
            var traits: NSFontTraitMask = []
            if run.bold == true { traits.insert(.boldFontMask) }
            if run.italic == true { traits.insert(.italicFontMask) }
            if !traits.isEmpty { font = NSFontManager.shared.convert(font, toHaveTrait: traits) }
            result.addAttribute(.font, value: font, range: range)
            if let color = run.color { result.addAttribute(.foregroundColor, value: NSColor(Color(slideHex: color)), range: range) }
            if let highlight = run.highlight { result.addAttribute(.backgroundColor, value: NSColor(Color(slideHex: highlight)).withAlphaComponent(0.55), range: range) }
            if run.underline == true { result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
            if run.strikethrough == true { result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
        }
        return result
    }
    #else
    static func base(size: CGFloat = 13) -> [NSAttributedString.Key: Any] { [.font: UIFont.systemFont(ofSize: size), .foregroundColor: UIColor.white.withAlphaComponent(0.92)] }

    /// The words with their resolved formatting, at the field's own size.
    static func attributed(_ text: String, spans: [TextSpan], size: CGFloat = 13) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: base(size: size))
        for run in TextSpan.resolved(spans, count: text.count) {
            let range = utf16Range(text, start: run.start, length: run.length)
            var font = UIFont.systemFont(ofSize: size * CGFloat(min(2, max(0.6, run.scale ?? 1))))
            if let family = run.fontFamily,
               let chosen = UIFont(name: family, size: font.pointSize) ?? UIFont.fontNames(forFamilyName: family).first.flatMap({ UIFont(name: $0, size: font.pointSize) }) {
                font = chosen
            }
            var traits: UIFontDescriptor.SymbolicTraits = []
            if run.bold == true { traits.insert(.traitBold) }
            if run.italic == true { traits.insert(.traitItalic) }
            if !traits.isEmpty, let styled = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(traits)) {
                font = UIFont(descriptor: styled, size: font.pointSize)
            }
            result.addAttribute(.font, value: font, range: range)
            if let color = run.color { result.addAttribute(.foregroundColor, value: UIColor(Color(slideHex: color)), range: range) }
            if let highlight = run.highlight { result.addAttribute(.backgroundColor, value: UIColor(Color(slideHex: highlight)).withAlphaComponent(0.55), range: range) }
            if run.underline == true { result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
            if run.strikethrough == true { result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
        }
        return result
    }
    #endif

    /// Spans count characters as a person sees them; the text view counts UTF-16 units.
    static func utf16Range(_ text: String, start: Int, length: Int) -> NSRange {
        let count = text.count
        let lower = text.index(text.startIndex, offsetBy: max(0, min(start, count)))
        let upper = text.index(lower, offsetBy: max(0, min(length, count - max(0, min(start, count)))))
        return NSRange(lower..<upper, in: text)
    }

    static func characters(_ text: String, range: NSRange) -> (start: Int, length: Int) {
        let words = text as NSString
        let location = min(range.location, words.length)
        // A cursor with nothing selected stays a cursor: widening it to the character beside it would make typing
        // replace that character.
        if range.length == 0 {
            let start = location < words.length ? words.rangeOfComposedCharacterSequence(at: location).location : location
            return (text.distance(from: text.startIndex, to: String.Index(utf16Offset: start, in: text)), 0)
        }
        let whole = words.rangeOfComposedCharacterSequences(for: NSRange(location: location, length: min(range.length, words.length - location)))
        guard let bounds = Range(whole, in: text) else { return (0, 0) }
        return (text.distance(from: text.startIndex, to: bounds.lowerBound), text.distance(from: bounds.lowerBound, to: bounds.upperBound))
    }
}

#if os(macOS)
/// The text view itself. Typing saves plain words after a short pause, as the other fields do; formatting lives
/// in spans that follow the words, so pasting brings in words only.
private struct RichWordsView: NSViewRepresentable {
    let text: String
    let spans: [TextSpan]
    let selection: (start: Int, length: Int)
    let select: (Int, Int) -> Void
    let commit: (String) -> Void
    let shortcut: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let view = WordsTextView()
        view.coordinator = context.coordinator
        view.delegate = context.coordinator
        view.isRichText = true
        view.importsGraphics = false
        view.usesFontPanel = false
        // Undo belongs to the app's history, which already covers saved words and formatting.
        view.allowsUndo = false
        view.drawsBackground = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.textContainerInset = NSSize(width: 4, height: 6)
        // Selected words keep their own colors under a see-through tint, so the field matches the slide while
        // words are being formatted.
        view.selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor.withAlphaComponent(0.35)]
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        let scroll = NSScrollView()
        scroll.documentView = view
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        context.coordinator.view = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let view = coordinator.view else { return }
        if !coordinator.dirty, coordinator.shown != text || coordinator.shownSpans != spans {
            let keep = view.selectedRange()
            coordinator.applying = true
            view.textStorage?.setAttributedString(RichWords.attributed(text, spans: spans))
            view.typingAttributes = RichWords.base()
            view.setSelectedRange(NSRange(location: min(keep.location, (text as NSString).length), length: 0))
            coordinator.applying = false
            coordinator.shown = text
            coordinator.shownSpans = spans
        }
        if !coordinator.dirty {
            let wanted = RichWords.utf16Range(text, start: selection.start, length: selection.length)
            if view.selectedRange() != wanted {
                coordinator.applying = true
                view.setSelectedRange(wanted)
                coordinator.applying = false
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RichWordsView?
        weak var view: NSTextView?
        var shown: String?
        var shownSpans: [TextSpan] = []
        var dirty = false
        var applying = false
        private var pending: Task<Void, Never>?

        func textDidChange(_ notification: Notification) {
            guard !applying, let view else { return }
            dirty = true
            let words = view.string
            pending?.cancel()
            pending = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(430))
                guard !Task.isCancelled else { return }
                self?.save(words)
            }
        }

        func textDidEndEditing(_ notification: Notification) { saveNow() }

        func saveNow() {
            guard dirty, let view else { return }
            pending?.cancel()
            save(view.string)
        }

        private func save(_ words: String) {
            guard dirty, let parent else { return }
            dirty = false
            if words != parent.text { parent.commit(words) }
            reportSelection()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !applying, !dirty else { return }
            reportSelection()
        }

        private func reportSelection() {
            guard let view, let parent else { return }
            let words = view.string
            let range = RichWords.characters(words, range: view.selectedRange())
            parent.select(range.start, range.length)
        }

        /// Command-B, Command-I and Command-U act on the selected words; typing in progress is saved first so the
        /// selection counts the saved words.
        func shortcut(_ field: String) {
            saveNow()
            parent?.shortcut(field)
        }
    }
}

private final class WordsTextView: NSTextView {
    weak var coordinator: RichWordsView.Coordinator?

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, formatShortcut(event) else { return super.performKeyEquivalent(with: event) }
        return true
    }

    /// The same shortcuts when the key arrives here directly rather than as a menu equivalent.
    override func keyDown(with event: NSEvent) {
        if !formatShortcut(event) { super.keyDown(with: event) }
    }

    private func formatShortcut(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return false }
        let field: String
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "b": field = "bold"
        case "i": field = "italic"
        case "u": field = "underline"
        default: return false
        }
        coordinator?.shortcut(field)
        return true
    }
}
#else
/// The text view itself, as on Mac: typing saves plain words after a short pause, and formatting lives in spans that
/// follow the words, so pasting brings in words only.
private struct RichWordsView: UIViewRepresentable {
    let text: String
    let spans: [TextSpan]
    let selection: (start: Int, length: Int)
    let select: (Int, Int) -> Void
    let commit: (String) -> Void
    let shortcut: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WordsTextView {
        let view = WordsTextView()
        view.coordinator = context.coordinator
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.smartQuotesType = .no
        view.textContainerInset = UIEdgeInsets(top: 6, left: 4, bottom: 6, right: 4)
        view.typingAttributes = RichWords.base()
        context.coordinator.view = view
        return view
    }

    func updateUIView(_ view: WordsTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if !coordinator.dirty, coordinator.shown != text || coordinator.shownSpans != spans {
            let keep = view.selectedRange
            coordinator.applying = true
            view.textStorage.setAttributedString(RichWords.attributed(text, spans: spans))
            view.typingAttributes = RichWords.base()
            view.selectedRange = NSRange(location: min(keep.location, (text as NSString).length), length: 0)
            coordinator.applying = false
            coordinator.shown = text
            coordinator.shownSpans = spans
        }
        if !coordinator.dirty {
            let wanted = RichWords.utf16Range(text, start: selection.start, length: selection.length)
            if view.selectedRange != wanted {
                coordinator.applying = true
                view.selectedRange = wanted
                coordinator.applying = false
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: RichWordsView?
        weak var view: UITextView?
        var shown: String?
        var shownSpans: [TextSpan] = []
        var dirty = false
        var applying = false
        private var pending: Task<Void, Never>?

        func textViewDidChange(_ textView: UITextView) {
            guard !applying else { return }
            dirty = true
            let words = textView.text ?? ""
            pending?.cancel()
            pending = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(430))
                guard !Task.isCancelled else { return }
                self?.save(words)
            }
        }

        func textViewDidEndEditing(_ textView: UITextView) { saveNow() }

        func saveNow() {
            guard dirty, let view else { return }
            pending?.cancel()
            save(view.text ?? "")
        }

        private func save(_ words: String) {
            guard dirty, let parent else { return }
            dirty = false
            if words != parent.text { parent.commit(words) }
            reportSelection()
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !applying, !dirty else { return }
            reportSelection()
        }

        private func reportSelection() {
            guard let view, let parent else { return }
            let range = RichWords.characters(view.text ?? "", range: view.selectedRange)
            parent.select(range.start, range.length)
        }

        /// Command-B, Command-I and Command-U act on the selected words; typing in progress is saved first.
        func shortcut(_ field: String) {
            saveNow()
            parent?.shortcut(field)
        }
    }
}

private final class WordsTextView: UITextView {
    weak var coordinator: RichWordsView.Coordinator?

    // Undo belongs to the app's history, which already covers saved words and formatting.
    override var undoManager: UndoManager? { nil }

    override func paste(_ sender: Any?) {
        if let words = UIPasteboard.general.string { insertText(words) }
    }

    override var keyCommands: [UIKeyCommand]? {
        ["b", "i", "u"].map { key in
            let command = UIKeyCommand(input: key, modifierFlags: .command, action: #selector(formatKey(_:)))
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
    }

    @objc private func formatKey(_ command: UIKeyCommand) {
        switch command.input {
        case "b": coordinator?.shortcut("bold")
        case "i": coordinator?.shortcut("italic")
        default: coordinator?.shortcut("underline")
        }
    }
}
#endif
