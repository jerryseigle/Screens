import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The Flow Editor: every slide's words of the selected presentation in one column beside the slides, in the order
/// they are written, with each section's color down the left edge. Typing changes a slide's words. Split slide or
/// Shift-Return splits a slide at the cursor, and Delete at the start of a slide's words joins it to the slide
/// before. Clicking in a slide's words selects that slide without changing any display.
struct FlowEditorColumn: View {
    @ObservedObject var store: StudioStore
    let item: ServiceItem
    let run: DeskRun
    let show: ShowDeskSheet
    let enterCustomTiming: (SlideTimingTarget, Double?) -> Void
    @ObservedObject private var flow = FlowEditorState.shared
    @Environment(\.operatorMotionEnabled) private var motionEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Slides that follow one another in the same section, drawn together under one colored edge.
    private struct SectionRun: Identifiable {
        let section: SongSection?
        var slides: [(index: Int, slide: StudioSlide)]
        var id: String { slides.first?.slide.id ?? "" }
    }

    private var runs: [SectionRun] {
        var result: [SectionRun] = []
        for (index, slide) in item.slides.enumerated() {
            if let last = result.last, last.slides.last?.slide.groupID == slide.groupID {
                result[result.count - 1].slides.append((index, slide))
            } else {
                result.append(SectionRun(section: item.section(of: slide), slides: [(index, slide)]))
            }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(runs) { run in sectionRun(run) }
                        if item.slides.isEmpty {
                            Text("This presentation has no slides yet.").font(Desk.font(size: 11.5)).foregroundStyle(Desk.quiet)
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 10)
                }
                // The column follows a slide chosen in the grid; while typing, the words already show it.
                .onChange(of: store.selectedSlide?.id, initial: true) { _, id in
                    guard let id, flow.slideID != id else { return }
                    withAnimation(motionEnabled && !reduceMotion ? .easeInOut(duration: 0.25) : nil) { proxy.scrollTo(id) }
                }
            }
            DeskRule()
            footer
        }
        .background(Desk.inset.opacity(0.55), in: Desk.cardShape)
        .overlay { Desk.cardShape.strokeBorder(Desk.edge, lineWidth: 1).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Flow Editor")
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.justify.left").foregroundStyle(Desk.secondary)
            Text("Flow Editor").font(Desk.font(size: 13, weight: .semibold)).foregroundStyle(Desk.primary)
            Spacer(minLength: 4)
            CommitSlider(value: flow.textSize, range: FlowEditorState.sizes, step: 1, width: 70,
                         font: Desk.font(size: 10.5).monospacedDigit(),
                         lowSymbol: "textformat.size.smaller", highSymbol: "textformat.size.larger",
                         format: { "\(Int($0)) pt" }, commit: { run("set_flow_editor", ["text_size": $0]) })
                .accessibilityLabel("Text size")
        }
        .padding(.horizontal, 12).frame(height: 36)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button { splitAtCursor() } label: { Label("Split slide", systemImage: "rectangle.split.1x2") }
                .buttonStyle(DeskControl())
                .disabled(flow.cursor(in: item) == nil)
                .help("Split the slide at the cursor into two slides (Shift-Return)")
            Spacer(minLength: 4)
            Text("Delete at the start of a slide joins it to the one before.")
                .font(Desk.font(size: 10.5)).foregroundStyle(Desk.quiet).lineLimit(2).multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
    }

    private func sectionRun(_ run: SectionRun) -> some View {
        let color = run.section.map { Color(slideHex: $0.color) } ?? Desk.edge
        return VStack(alignment: .leading, spacing: 6) {
            if let section = run.section {
                Text(section.name).font(Desk.font(size: 11, weight: .semibold)).foregroundStyle(color).lineLimit(1)
            }
            ForEach(run.slides, id: \.slide.id) { entry in box(entry.slide, index: entry.index) }
        }
        .padding(.leading, 11)
        .background(alignment: .leading) { Capsule().fill(color).frame(width: 4) }
    }

    private func box(_ slide: StudioSlide, index: Int) -> some View {
        let selected = store.selectedSlide?.id == slide.id
        let cursor = flow.cursor(in: item)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("\(index + 1)").font(Desk.font(size: 10.5, weight: .semibold)).monospacedDigit().foregroundStyle(Desk.secondary)
                if let label = item.ownLabel(of: slide) {
                    SlideLabelTag(text: label, hex: store.showSetup.sectionsAndLabels.label(named: label)?.color)
                }
                SlideStateMarks(slide: slide, size: 10.5)
                if slide.flowTextIndex == nil {
                    Text("No words: type to add them").font(Desk.font(size: 10.5)).foregroundStyle(Desk.quiet).lineLimit(1)
                }
                Spacer(minLength: 4)
                Menu { boxMenu(slide, index: index, cursor: cursor) } label: {
                    Image(systemName: "chevron.down").font(Desk.font(size: 9, weight: .semibold)).frame(width: 18, height: 16)
                }
                .macMenuStyle().menuIndicator(.hidden).fixedSize()
                .deskIcon("Slide \(index + 1) menu")
            }
            .contentShape(Rectangle())
            .onTapGesture { run("select_slide", ["slide_id": slide.id]) }
            FlowWordsView(text: slide.flowWords,
                          spans: slide.flowTextIndex.flatMap { slide.objects[$0].spans } ?? [],
                          size: flow.textSize,
                          cursor: cursor?.slideID == slide.id ? (cursor!.start, cursor!.length) : nil,
                          focusRequested: flow.focusSlideID == slide.id,
                          actions: actions(for: slide.id))
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Slide \(index + 1) words")
                .opacity(slide.isDisabled ? 0.5 : 1)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(.white.opacity(selected ? 0.08 : 0.04), in: Desk.controlShape)
        .overlay { Desk.controlShape.strokeBorder(selected ? Desk.accent : Desk.edge, lineWidth: selected ? 1.5 : 1).allowsHitTesting(false) }
        .id(slide.id)
    }

    /// The slide's own menu, as its right-click menu in the grid has it, then splitting and joining.
    @ViewBuilder
    private func boxMenu(_ slide: StudioSlide, index: Int, cursor: (slideID: String, start: Int, length: Int)?) -> some View {
        SlideMenuItems(store: store, item: item, slide: slide, run: run, show: show, enterCustomTiming: enterCustomTiming)
        Divider()
        Button("Split at cursor") { splitAtCursor() }.disabled(cursor?.slideID != slide.id)
        Button("Join to previous slide") { join(slide.id) }.disabled(item.joinProblem(at: index) != nil)
    }

    // MARK: Actions

    private func actions(for slideID: String) -> FlowWordsActions {
        FlowWordsActions(
            commit: { words in run("set_slide_words", ["slide_id": slideID, "text": words]) },
            select: { start, length in run("set_flow_editor", ["slide_id": slideID, "text_start": start, "text_length": length]) },
            split: { offset in split(slideID, at: offset) },
            joinPrevious: { join(slideID) },
            joinNext: {
                guard let slides = store.selectedItem?.slides, let index = slides.firstIndex(where: { $0.id == slideID }),
                      index + 1 < slides.count else { return false }
                join(slides[index + 1].id)
                return true
            },
            move: { direction in move(from: slideID, by: direction) },
            format: { style in run("format_selected_words", ["style": style]) },
            focused: { FlowEditorState.shared.focusTaken(slideID) })
    }

    private func splitAtCursor() {
        FlowEditorState.shared.saveTyping()
        guard let cursor = flow.cursor(in: store.selectedItem) else { return }
        split(cursor.slideID, at: cursor.start)
    }

    /// Splits the slide and puts the cursor at the start of the new slide, ready to keep typing.
    private func split(_ slideID: String, at offset: Int) {
        let before = store.selectedItem?.slides.count ?? 0
        run("split_slide", ["slide_id": slideID, "at": offset])
        guard let slides = store.selectedItem?.slides, slides.count > before,
              let index = slides.firstIndex(where: { $0.id == slideID }), index + 1 < slides.count else { return }
        run("set_flow_editor", ["slide_id": slides[index + 1].id, "text_start": 0])
    }

    /// Joins the slide to the one before and puts the cursor where its words now start. A join that is refused
    /// reports why, as every command does.
    private func join(_ slideID: String) {
        guard let slides = store.selectedItem?.slides, let index = slides.firstIndex(where: { $0.id == slideID }), index > 0 else { return }
        let previous = slides[index - 1]
        let words = previous.flowWords, joining = slides[index].flowWords
        run("join_slide_to_previous", ["slide_id": slideID])
        guard store.selectedItem?.slides.contains(where: { $0.id == slideID }) == false else { return }
        run("set_flow_editor", ["slide_id": previous.id, "text_start": words.count + (words.isEmpty || joining.isEmpty ? 0 : 1)])
    }

    /// The arrow keys carry on into the slide before or after once the cursor reaches the start or end of a slide.
    private func move(from slideID: String, by direction: Int) {
        guard let slides = store.selectedItem?.slides, let index = slides.firstIndex(where: { $0.id == slideID }),
              slides.indices.contains(index + direction) else { return }
        let target = slides[index + direction]
        run("set_flow_editor", ["slide_id": target.id, "text_start": direction < 0 ? target.flowWords.count : 0])
    }
}

/// What a slide's words in the Flow Editor can ask the column to do.
struct FlowWordsActions {
    let commit: (String) -> Void
    let select: (Int, Int) -> Void
    let split: (Int) -> Void
    let joinPrevious: () -> Void
    /// Joins the next slide to this one; false when there is no next slide.
    let joinNext: () -> Bool
    let move: (Int) -> Void
    let format: (String) -> Void
    let focused: () -> Void
}

#if os(macOS)

/// One slide's words, growing to fit them. Typing saves after a short pause, so a burst of typing is one undo step.
private struct FlowWordsView: NSViewRepresentable {
    let text: String
    let spans: [TextSpan]
    let size: Double
    let cursor: (start: Int, length: Int)?
    let focusRequested: Bool
    let actions: FlowWordsActions

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> FlowTextView {
        let view = FlowTextView()
        view.coordinator = context.coordinator
        view.delegate = context.coordinator
        view.isRichText = true
        view.importsGraphics = false
        view.usesFontPanel = false
        // Undo belongs to the app's history, which already covers saved words.
        view.allowsUndo = false
        view.drawsBackground = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.textContainerInset = NSSize(width: 0, height: 2)
        view.textContainer?.lineFragmentPadding = 2
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor.withAlphaComponent(0.35)]
        context.coordinator.view = view
        return view
    }

    func updateNSView(_ view: FlowTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard !coordinator.dirty else { return }
        if coordinator.shown != text || coordinator.shownSpans != spans || coordinator.shownSize != size {
            let keep = view.selectedRange()
            coordinator.applying = true
            view.textStorage?.setAttributedString(RichWords.attributed(text, spans: spans, size: CGFloat(size)))
            view.typingAttributes = RichWords.base(size: CGFloat(size))
            view.setSelectedRange(NSRange(location: min(keep.location, (text as NSString).length), length: 0))
            coordinator.applying = false
            coordinator.shown = text
            coordinator.shownSpans = spans
            coordinator.shownSize = size
            view.invalidateIntrinsicContentSize()
        }
        if let cursor, view.window?.firstResponder === view || focusRequested {
            let wanted = RichWords.utf16Range(text, start: cursor.start, length: cursor.length)
            if view.selectedRange() != wanted {
                coordinator.applying = true
                view.setSelectedRange(wanted)
                coordinator.applying = false
            }
        }
        if focusRequested {
            // Taking the keyboard waits for the view to be in its window, as a slide made by Split slide is not yet.
            DispatchQueue.main.async {
                if view.window?.firstResponder !== view { view.window?.makeFirstResponder(view) }
                view.scrollRangeToVisible(view.selectedRange())
                actions.focused()
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, FlowTyping {
        var parent: FlowWordsView?
        weak var view: NSTextView?
        var shown: String?
        var shownSpans: [TextSpan] = []
        var shownSize: Double = 0
        var dirty = false
        var applying = false
        private var pending: Task<Void, Never>?

        func textDidBeginEditing(_ notification: Notification) { FlowEditorState.shared.typing = self }

        func textDidChange(_ notification: Notification) {
            guard !applying, let view else { return }
            dirty = true
            FlowEditorState.shared.typing = self
            (view as? FlowTextView)?.invalidateIntrinsicContentSize()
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
            if words != parent.text { parent.actions.commit(words) }
            reportSelection()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !applying, !dirty, view?.window?.firstResponder === view else { return }
            reportSelection()
        }

        private func reportSelection() {
            guard let view, let parent else { return }
            let range = RichWords.characters(view.string, range: view.selectedRange())
            if parent.cursor?.start != range.start || parent.cursor?.length != range.length { parent.actions.select(range.start, range.length) }
        }

        /// Where the cursor is, in characters, with typing in progress saved first.
        func savedCursor() -> (start: Int, length: Int) {
            saveNow()
            guard let view else { return (0, 0) }
            return RichWords.characters(view.string, range: view.selectedRange())
        }

        func split() { parent?.actions.split(savedCursor().start) }

        func joinPrevious() {
            saveNow()
            parent?.actions.joinPrevious()
        }

        func joinNext() -> Bool {
            saveNow()
            return parent?.actions.joinNext() ?? false
        }

        func move(_ direction: Int) {
            saveNow()
            parent?.actions.move(direction)
        }

        /// Command-B, I and U format the selected words, as the Edit menu does, after saving any typing.
        func format(_ style: String) {
            let range = savedCursor()
            guard range.length > 0 else { return }
            parent?.actions.select(range.start, range.length)
            parent?.actions.format(style)
        }
    }
}

/// The text view for one slide's words: plain-text pasting, a height that fits the words, and the keys that split,
/// join and move between slides.
final class FlowTextView: NSTextView {
    fileprivate weak var coordinator: FlowWordsView.Coordinator?

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }

    override var intrinsicContentSize: NSSize {
        guard let manager = layoutManager, let container = textContainer else { return super.intrinsicContentSize }
        manager.ensureLayout(for: container)
        let used = manager.usedRect(for: container).height
        let line = manager.defaultLineHeight(for: font ?? .systemFont(ofSize: 15))
        return NSSize(width: NSView.noIntrinsicMetric, height: ceil(max(used, line) + textContainerInset.height * 2))
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        if widthChanged { invalidateIntrinsicContentSize() }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        if formatShortcut(event) { return true }
        // Option and Command with an arrow move the cursor by word or line here, as in any text, rather than
        // stepping the live slide as they do from the Presentation menu.
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
        if [123, 124, 125, 126].contains(event.keyCode), !flags.isEmpty, flags.isSubset(of: [.option, .command, .shift]) {
            super.keyDown(with: event)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
        // Shift-Return splits the slide at the cursor; Return alone starts a new line on the same slide.
        if flags == .shift, event.keyCode == 36 || event.keyCode == 76 {
            coordinator?.split()
            return
        }
        let before = selectedRange()
        // Delete at the very start joins this slide to the one before; forward delete at the end joins the next one.
        if flags.isEmpty, before.length == 0 {
            if event.keyCode == 51, before.location == 0 { coordinator?.joinPrevious(); return }
            if event.keyCode == 117, before.location == (string as NSString).length, coordinator?.joinNext() == true { return }
        }
        super.keyDown(with: event)
        // Up at the start or down at the end carries on into the next slide's words.
        if flags.isEmpty, before.length == 0, selectedRange() == before {
            if event.keyCode == 126 { coordinator?.move(-1) }
            if event.keyCode == 125 { coordinator?.move(1) }
        }
    }

    /// Command-B, I and U format the selected words.
    private func formatShortcut(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
        guard flags == .command else { return false }
        let style: String
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "b": style = "bold"
        case "i": style = "italic"
        case "u": style = "underline"
        default: return false
        }
        coordinator?.format(style)
        return true
    }
}
#else
/// One slide's words, growing to fit them, as on Mac. Typing saves after a short pause, so a burst of typing is one
/// undo step.
private struct FlowWordsView: UIViewRepresentable {
    let text: String
    let spans: [TextSpan]
    let size: Double
    let cursor: (start: Int, length: Int)?
    let focusRequested: Bool
    let actions: FlowWordsActions

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> FlowTextView {
        let view = FlowTextView()
        view.coordinator = context.coordinator
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.textContainerInset = UIEdgeInsets(top: 2, left: 0, bottom: 2, right: 0)
        view.textContainer.lineFragmentPadding = 2
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        context.coordinator.view = view
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: FlowTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 320
        let fit = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(fit.height))
    }

    func updateUIView(_ view: FlowTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard !coordinator.dirty else { return }
        if coordinator.shown != text || coordinator.shownSpans != spans || coordinator.shownSize != size {
            let keep = view.selectedRange
            coordinator.applying = true
            view.textStorage.setAttributedString(RichWords.attributed(text, spans: spans, size: CGFloat(size)))
            view.typingAttributes = RichWords.base(size: CGFloat(size))
            view.selectedRange = NSRange(location: min(keep.location, (text as NSString).length), length: 0)
            coordinator.applying = false
            coordinator.shown = text
            coordinator.shownSpans = spans
            coordinator.shownSize = size
            view.invalidateIntrinsicContentSize()
        }
        if let cursor, view.isFirstResponder || focusRequested {
            let wanted = RichWords.utf16Range(text, start: cursor.start, length: cursor.length)
            if view.selectedRange != wanted {
                coordinator.applying = true
                view.selectedRange = wanted
                coordinator.applying = false
            }
        }
        if focusRequested {
            // Taking the keyboard waits for the view to be in its window, as a slide made by Split slide is not yet.
            DispatchQueue.main.async {
                if !view.isFirstResponder { view.becomeFirstResponder() }
                view.scrollRangeToVisible(view.selectedRange)
                actions.focused()
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate, FlowTyping {
        var parent: FlowWordsView?
        weak var view: UITextView?
        var shown: String?
        var shownSpans: [TextSpan] = []
        var shownSize: Double = 0
        var dirty = false
        var applying = false
        private var pending: Task<Void, Never>?

        func textViewDidBeginEditing(_ textView: UITextView) { FlowEditorState.shared.typing = self }

        func textViewDidChange(_ textView: UITextView) {
            guard !applying else { return }
            dirty = true
            FlowEditorState.shared.typing = self
            textView.invalidateIntrinsicContentSize()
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
            if words != parent.text { parent.actions.commit(words) }
            reportSelection()
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !applying, !dirty, textView.isFirstResponder else { return }
            reportSelection()
        }

        private func reportSelection() {
            guard let view, let parent else { return }
            let range = RichWords.characters(view.text ?? "", range: view.selectedRange)
            if parent.cursor?.start != range.start || parent.cursor?.length != range.length { parent.actions.select(range.start, range.length) }
        }

        /// Where the cursor is, in characters, with typing in progress saved first.
        func savedCursor() -> (start: Int, length: Int) {
            saveNow()
            guard let view else { return (0, 0) }
            return RichWords.characters(view.text ?? "", range: view.selectedRange)
        }

        func split() { parent?.actions.split(savedCursor().start) }

        func joinPrevious() {
            saveNow()
            parent?.actions.joinPrevious()
        }

        func joinNext() -> Bool {
            saveNow()
            return parent?.actions.joinNext() ?? false
        }

        func move(_ direction: Int) {
            saveNow()
            parent?.actions.move(direction)
        }

        /// Command-B, I and U format the selected words, as the Edit menu does, after saving any typing.
        func format(_ style: String) {
            let range = savedCursor()
            guard range.length > 0 else { return }
            parent?.actions.select(range.start, range.length)
            parent?.actions.format(style)
        }
    }
}

/// The text view for one slide's words: plain-text pasting, a height that fits the words, and the keys that split,
/// join and move between slides, as on Mac.
final class FlowTextView: UITextView {
    fileprivate weak var coordinator: FlowWordsView.Coordinator?

    // Undo belongs to the app's history, which already covers saved words.
    override var undoManager: UndoManager? { nil }

    override func paste(_ sender: Any?) {
        if let words = UIPasteboard.general.string { insertText(words) }
    }

    /// Delete at the very start joins this slide to the one before, from a hardware keyboard or the on-screen one.
    override func deleteBackward() {
        if selectedRange == NSRange(location: 0, length: 0) { coordinator?.joinPrevious(); return }
        super.deleteBackward()
    }

    override var keyCommands: [UIKeyCommand]? {
        var commands: [UIKeyCommand] = []
        func add(_ input: String, _ flags: UIKeyModifierFlags, _ action: Selector) {
            let command = UIKeyCommand(input: input, modifierFlags: flags, action: action)
            command.wantsPriorityOverSystemBehavior = true
            commands.append(command)
        }
        // Shift-Return splits the slide at the cursor; Return alone starts a new line on the same slide.
        add("\r", .shift, #selector(splitKey))
        for key in ["b", "i", "u"] { add(key, .command, #selector(formatKey(_:))) }
        // Option and Command with an arrow move the cursor by word or line here, as in any text, rather than
        // stepping the live slide as they do from the Presentation menu.
        for arrow in [UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow, UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow] {
            for flags: UIKeyModifierFlags in [.alternate, .command, [.alternate, .shift], [.command, .shift]] {
                add(arrow, flags, #selector(moveCursor(_:)))
            }
        }
        return commands
    }

    @objc private func splitKey() { coordinator?.split() }

    @objc private func formatKey(_ command: UIKeyCommand) {
        switch command.input {
        case "b": coordinator?.format("bold")
        case "i": coordinator?.format("italic")
        default: coordinator?.format("underline")
        }
    }

    @objc private func moveCursor(_ command: UIKeyCommand) {
        guard let range = selectedTextRange else { return }
        let horizontal = command.input == UIKeyCommand.inputLeftArrow || command.input == UIKeyCommand.inputRightArrow
        let forward = command.input == UIKeyCommand.inputRightArrow || command.input == UIKeyCommand.inputDownArrow
        let extend = command.modifierFlags.contains(.shift)
        let unit: UITextGranularity = command.modifierFlags.contains(.alternate) ? (horizontal ? .word : .paragraph) : (horizontal ? .line : .document)
        let from = forward ? range.end : range.start
        let moved = tokenizer.position(from: from, toBoundary: unit, inDirection: forward ? .storage(.forward) : .storage(.backward))
            ?? (forward ? endOfDocument : beginningOfDocument)
        let anchor = forward ? range.start : range.end
        selectedTextRange = extend ? textRange(from: forward ? anchor : moved, to: forward ? moved : anchor) : textRange(from: moved, to: moved)
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard presses.count == 1, let key = presses.first?.key, key.modifierFlags.subtracting([.numericPad]).isEmpty,
              selectedRange.length == 0 else { return super.pressesBegan(presses, with: event) }
        let end = (text as NSString).length
        switch key.keyCode {
        // Forward delete at the end joins the next slide to this one.
        case .keyboardDeleteForward where selectedRange.location == end:
            if coordinator?.joinNext() == true { return }
        // Up at the start or down at the end carries on into the next slide's words.
        case .keyboardUpArrow where selectedRange.location == 0:
            coordinator?.move(-1); return
        case .keyboardDownArrow where selectedRange.location == end:
            coordinator?.move(1); return
        default: break
        }
        super.pressesBegan(presses, with: event)
    }
}
#endif
