import Foundation

/// What the Flow Editor does to a presentation's words: a slide's words change in place, a slide splits in two at a
/// point in its words, and a slide joins the one before it. Every kind of presentation works the same way, so a
/// song, a sermon or a Scripture reading flows across its slides the same way.
extension StudioSlide {
    /// The text box the Flow Editor shows and changes: the biggest visible one, so a slide's lyrics rather than a
    /// small caption. Its size, not its words, decides, so the choice never changes while someone types.
    var flowTextIndex: Int? {
        objects.indices.filter { objects[$0].elementKind == .text && objects[$0].hidden != true }
            .max { objects[$0].boxWidth * objects[$0].boxHeight < objects[$1].boxWidth * objects[$1].boxHeight }
    }

    /// The words the Flow Editor shows for this slide.
    var flowWords: String { flowTextIndex.map { objects[$0].text } ?? "" }
}

extension TextSpan {
    /// The formatting over the words from `start` to `end`, counted again from `start`.
    static func slice(_ spans: [TextSpan], from start: Int, to end: Int) -> [TextSpan] {
        spans.compactMap { span in
            let lower = max(span.start, start), upper = min(span.end, end)
            guard lower < upper else { return nil }
            var part = span
            part.start = lower - start
            part.length = upper - lower
            return part
        }
    }
}

extension ServiceItem {
    /// Why a slide cannot join the one before it, or nil when it can.
    func joinProblem(at index: Int) -> String? {
        guard slides.indices.contains(index), index > 0 else { return "The first slide has no slide before it to join." }
        guard slides[index - 1].groupID == slides[index].groupID else {
            return "These slides are in different sections. Put them in the same section first."
        }
        guard slides[index - 1].flowTextIndex != nil, slides[index].flowTextIndex != nil else {
            return "Both slides need words to join them."
        }
        return nil
    }

    /// Splits a slide in two at a point in its words, as the Flow Editor's Split slide does. The new slide comes
    /// right after it, as a copy of the slide with the rest of the words, in the same section. A line break at the
    /// cut is dropped. Chords split at the same line; the slide's actions and stage notes stay with the first half.
    mutating func splitSlide(at index: Int, offset: Int) throws -> StudioSlide {
        var first = slides[index]
        guard let box = first.flowTextIndex else { throw StudioError("This slide has no words to split.") }
        let object = first.objects[box]
        let characters = Array(object.text)
        guard (0...characters.count).contains(offset) else { throw StudioError("Choose a place inside the words: they have \(characters.count) characters.") }
        var firstEnd = offset, secondStart = offset
        if firstEnd > 0, characters[firstEnd - 1] == "\n" { firstEnd -= 1 }
        else if secondStart < characters.count, characters[secondStart] == "\n" { secondStart += 1 }
        let spans = object.spans ?? []
        var second = first.independentCopy()
        let firstSpans = TextSpan.slice(spans, from: 0, to: firstEnd)
        let secondSpans = TextSpan.slice(spans, from: secondStart, to: characters.count)
        first.objects[box].text = String(characters[..<firstEnd])
        first.objects[box].spans = firstSpans.isEmpty ? nil : firstSpans
        second.objects[box].text = String(characters[secondStart...])
        second.objects[box].spans = secondSpans.isEmpty ? nil : secondSpans
        if let chords = first.chords {
            // Chords follow the words line by line; a line cut in the middle keeps its chords on both slides.
            let lines = chords.components(separatedBy: "\n")
            let kept = first.objects[box].text.isEmpty ? 0 : first.objects[box].text.components(separatedBy: "\n").count
            let resume = firstEnd == secondStart && offset > 0 && offset < characters.count ? max(0, kept - 1) : kept
            let head = lines.prefix(kept).joined(separator: "\n"), tail = lines.dropFirst(resume).joined(separator: "\n")
            first.chords = head.isEmpty ? nil : head
            second.chords = tail.isEmpty ? nil : tail
        }
        second.label = plainLabel(of: first)
        second.stageNotes = nil
        second.actions = nil
        slides[index] = first
        slides.insert(second, at: index + 1)
        return second
    }

    /// Joins a slide to the one before it, as Delete at the start of a slide's words does in the Flow Editor: its
    /// words, formatting, chords and stage notes go on the end of the slide before, which keeps its own settings, and
    /// the slide is removed. Returns the slide before and where its added words start.
    mutating func joinSlide(at index: Int) throws -> (slideID: String, offset: Int) {
        if let problem = joinProblem(at: index) { throw StudioError(problem) }
        var previous = slides[index - 1]
        let joining = slides[index]
        let a = previous.flowTextIndex!, b = joining.flowTextIndex!
        let before = previous.objects[a].text, after = joining.objects[b].text
        let separator = before.isEmpty || after.isEmpty ? "" : "\n"
        let shift = before.count + separator.count
        let moved = (joining.objects[b].spans ?? []).map { span in var span = span; span.start += shift; return span }
        let spans = (previous.objects[a].spans ?? []) + moved
        previous.objects[a].text = before + separator + after
        previous.objects[a].spans = spans.isEmpty ? nil : spans
        if previous.chords != nil || joining.chords != nil {
            let head = previous.chords ?? before, tail = joining.chords ?? after
            previous.chords = [head, tail].filter { !$0.isEmpty }.joined(separator: "\n")
        }
        let notes = [previous.stageNotes, joining.stageNotes].compactMap { $0 }.filter { !$0.isEmpty }
        previous.stageNotes = notes.isEmpty ? nil : notes.joined(separator: "\n")
        slides[index - 1] = previous
        slides.remove(at: index)
        return (previous.id, shift)
    }
}

extension ShowCommands {
    static let flowCommands: [CommandDefinition] = [
        CommandDefinition("set_slide_words", "Change a slide's words, as typing in the Flow Editor does: the words of its biggest text box, keeping the formatting on the words that stay. A slide with no words gets a text box. Line breaks are new lines on the same slide; use split_slide to start a new slide.",
                          [PresentationCommands.slideID, CommandField("text", "string", "All of the slide's words.")],
                          result: CommandField.structure([PresentationCommands.objectID]), draftEdit: true) { state, args in
            let location = try state.session.slideLocation(args.string("slide_id"))
            var slide = state.session.service.items[location.item].slides[location.slide]
            let text = args.string("text")
            if let box = slide.flowTextIndex {
                try slide.objects[box].applyEditorValues(CommandValues(raw: ["text": text]))
            } else {
                slide.objects.append(TextObject(text: text))
            }
            let id = slide.objects[slide.flowTextIndex ?? slide.objects.count - 1].id
            state.session.service.items[location.item].slides[location.slide] = slide
            return ["object_id": id]
        },
        CommandDefinition("split_slide", "Split a slide in two at a point in its words, in any kind of presentation, as Split slide and Shift-Return do in the Flow Editor. The new slide comes right after it, a copy of the slide with the words from that point on, in the same section; a line break at the cut is dropped. Chords split at the same line, and the slide's actions and stage notes stay with the first half.",
                          [PresentationCommands.slideID,
                           CommandField("at", "integer", "Where to split, counted in characters from the start of the slide's words (get_flow_editor shows them).", min: 0)],
                          result: CommandField.structure([CommandField("slide_id", "string", "The slide that was split."),
                                                          CommandField("new_slide_id", "string", "The new slide after it, with the rest of the words.")]),
                          draftEdit: true) { state, args in
            let location = try state.session.slideLocation(args.string("slide_id"))
            var item = state.session.service.items[location.item]
            let added = try item.splitSlide(at: location.slide, offset: args.integer("at", default: 0))
            state.session.service.items[location.item] = item
            return ["slide_id": args.string("slide_id"), "new_slide_id": added.id]
        },
        CommandDefinition("join_slide_to_previous", "Join a slide to the slide before it, as Delete at the start of a slide's words does in the Flow Editor: its words, formatting, chords and stage notes go on the end of the slide before, which keeps its own theme, actions and timing, and the slide is removed. Both slides need words and must be in the same section.",
                          [PresentationCommands.slideID],
                          result: CommandField.structure([CommandField("slide_id", "string", "The slide before, which now has the words."),
                                                          CommandField("at", "integer", "Where the joined words start in its words.")]),
                          draftEdit: true) { state, args in
            let location = try state.session.slideLocation(args.string("slide_id"))
            var item = state.session.service.items[location.item]
            let joined = try item.joinSlide(at: location.slide)
            state.session.service.items[location.item] = item
            if state.session.selectedSlideID == args.string("slide_id") { state.session.selectedSlideID = joined.slideID }
            return ["slide_id": joined.slideID, "at": joined.offset]
        }
    ]
}
