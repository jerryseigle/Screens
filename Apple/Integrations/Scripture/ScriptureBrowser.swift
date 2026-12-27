import Foundation

/// What the Bible page shows: the passage, the word search, and the slides made from them.
@MainActor
final class ScriptureBrowser: ObservableObject {
    static let shared = ScriptureBrowser()
    enum Mode: String { case reference, words }
    let pageSize = 25
    struct ViewState {
        var mode = Mode.reference
        var query = "John 3:16"
        var section = "Word"
        var reference: String?
        var preview: [ScriptureVerse] = []
        var matches: [ScriptureVerse] = []
        var offset = 0
        var hasMore = false
        var searched = false
        /// The page shows the verses a word search found, until one is opened.
        var showsMatches = false
        /// The Bible the preview was read from.
        var translation: BibleTranslation?

        var canSearch: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var canAdd: Bool {
            reference != nil && !section.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && preview.contains { !$0.text.isEmpty }
        }

        var fields: JSONRecord {
            var result: JSONRecord = ["mode": mode.rawValue, "query": query, "section": section, "offset": offset,
                                      "has_more": hasMore, "searched": searched, "shows_matches": showsMatches, "can_search": canSearch, "can_add": canAdd, "matches": matches.map(verse), "preview": preview.map(verse)]
            if let reference { result["reference"] = reference }
            return result
        }

        private func verse(_ verse: ScriptureVerse) -> JSONRecord { ["reference": verse.reference, "text": verse.text] }
    }
    @Published private(set) var state = ViewState()
    @Published var issue: String?
    /// The pop-up the Book button opens, while it is open: every book, then a book's chapters, then a chapter's verses.
    @Published var picker: BookPicker?
    /// The pop-up the Bible button opens, listing every Bible to choose, download or buy.
    @Published var biblesOpen = false
    /// The pop-up the Options button opens, while it is open.
    @Published var options: BibleOptionsPage?
    /// Counts the passages chosen by name, so the page brings them into view. A clicked slide is in view already.
    @Published private(set) var jumps = 0
    typealias Chapter = (slides: [StudioSlide], chosen: Range<Int>)
    /// The slides of the chapter, kept until the passage, the setup or the template changes.
    private var made: (reference: String, setup: BibleSetup, template: PresentationTheme, startsMedia: Bool, chapter: Chapter)?

    func sectionNames(in store: StudioStore) -> [String] {
        Set(store.service.items.map(\.section)).union(["Word"]).sorted()
    }

    private func report(_ action: () throws -> Void) rethrows -> JSONRecord {
        try reported { try action(); return ["ok": true] }
    }

    private func reported(_ action: () throws -> JSONRecord) rethrows -> JSONRecord {
        do {
            let result = try action()
            issue = nil
            return result
        } catch {
            issue = error.localizedDescription
            throw error
        }
    }

    func register(in store: StudioStore) {
        let mode = CommandField("mode", "string", "Look up a reference or search for words.", required: false, choices: ["reference", "words"])
        let query = CommandField("query", "string", "Text in the operator's Bible search field.", required: false)
        let section = CommandField("section", "string", "Destination service section.", required: false)
        let offset = CommandField("offset", "integer", "Starting index for a word-search page. Defaults to zero.", required: false, min: 0)
        let reference = CommandField("reference", "string", "Verse or passage to preview.", required: false)
        let verse = CommandField.structure([CommandField("reference", "string", "Verse reference."), CommandField("text", "string", "Published verse text.")])
        let result = CommandField.structure([mode, query, section, offset, reference, CommandField("has_more", "boolean", "Another word-search page is available."),
                                            CommandField("page_size", "integer", "Number of matches per page."),
                                            CommandField("previous_offset", "integer", "Offset for the previous results page.", required: false),
                                            CommandField("next_offset", "integer", "Offset for the next results page.", required: false),
                                            CommandField("can_search", "boolean", "The current query enables Search."),
                                            CommandField("can_add", "boolean", "The preview can be added to its destination."),
                                            CommandField("sections", "array", "The destination choices shown in the Bible workspace.", items: ["type": "string"]),
                                            CommandField("issue", "string", "The message shown in the Bible workspace.", required: false),
                                            CommandField("searched", "boolean", "A word search has run."),
                                            CommandField("shows_matches", "boolean", "The page shows the verses the word search found instead of a chapter."), CommandField("matches", "array", "Current page of matches.", items: verse),
                                            CommandField("preview", "array", "Verses in the preview.", items: verse),
                                            CommandField("chapter", "array", "Every verse of the chapters the passage is in.", required: false, items: verse),
                                            CommandField("slides", "array", "Every slide of the chapter in order, with slide_id, label, text, whether it is in the chosen passage (chosen) and live.", items: ["type": "object"])])
        store.registerNativeTool(name: "get_scripture_browser", description: "Read the Bible page: search mode, typed query, results, selected passage, the slides of its whole chapter made with the Bible template, which are in the passage, which one is live, and the destination section.",
                                 inputs: CommandField.structure([]), outputSchema: result, readOnly: true) { [self, weak store] _ in
            guard let store else { throw StudioError("The Bible workspace has closed.") }
            refresh(in: store)
            var fields = state.fields
            let live = liveSlideID(in: store)
            let chapter = chapter(in: store)
            fields["slides"] = chapter.slides.enumerated().map { index, slide in
                ["slide_id": slide.id, "label": slide.label, "text": slide.text, "chosen": chapter.chosen.contains(index), "live": slide.id == live] as JSONRecord
            }
            fields["chapter"] = verses().map { ["reference": $0.reference, "text": $0.text] }
            fields["page_size"] = pageSize
            if state.offset > 0 { fields["previous_offset"] = max(0, state.offset - pageSize) }
            if state.hasMore { fields["next_offset"] = state.offset + pageSize }
            fields["sections"] = sectionNames(in: store)
            fields["issue"] = issue
            return fields
        }
        store.registerNativeTool(name: "set_scripture_browser", description: "Update the operator's Bible workspace. Use search to run the query, preview with a reference to open its chapter with the passage chosen, or back_to_matches to return to the verses a word search found. Open the bible workspace to show it.",
                                 inputs: CommandField.structure([mode, query, section, offset, reference, CommandField("action", "string", "Optional browser action.", required: false,
                                                                                                                   choices: ["search", "preview", "back_to_matches"])]),
                                 outputSchema: PresentationCommands.ack) { [self, weak store] args in
            guard let store else { throw StudioError("The Bible workspace has closed.") }
            return try report { try update(args, in: store) }
        }
        registerBookPicker(in: store)
        registerBibleOptions(in: store)
        store.registerNativeTool(name: "add_previewed_scripture", description: "Add the Bible passage currently previewed by the operator to its chosen service section and return to Run. Live outputs continue playing.",
                                 inputs: CommandField.structure([]), outputSchema: PresentationCommands.ack) { [self, weak store] _ in
            try report {
                guard let store, let reference = state.reference else { throw StudioError("Preview a Bible passage first.") }
                refresh(in: store)
                guard state.canAdd else { throw StudioError("Choose a service section and a passage that contains text.") }
                try store.perform("add_scripture_passage", ["reference": reference, "section": state.section.trimmingCharacters(in: .whitespacesAndNewlines)])
                try store.perform("open_workspace_view", ["view": "run"])
            }
        }
        let output = CommandField("output_id", "string", "One display. Leave out to follow Send to: every following display, or only the selected one.", required: false)
        let shown = CommandField.structure([CommandField("reference", "string", "The passage."), CommandField("index", "integer", "The slide that is live."),
                                            CommandField("label", "string", "The slide's verses."), CommandField("output_ids", "array", "Displays showing it.", items: ["type": "string"])])
        store.registerNativeTool(name: "show_scripture", description: "Show a Bible verse live without adding it to the service, as clicking a slide on the Bible page does. A slide outside the chosen passage becomes the passage. The slide is made with the Bible template (set_bible_setup). The service keeps its place, so Next carries on from there.",
                                 inputs: CommandField.structure([CommandField("reference", "string", "Passage to open first, such as John 3:16–18. Leave out for the one on the Bible page.", required: false),
                                                                 CommandField("index", "integer", "Slide of the chosen passage, starting at 0. Defaults to the first.", required: false, min: 0),
                                                                 CommandField("slide_id", "string", "Any slide of the chapter, from get_scripture_browser, instead of an index.", required: false), output]),
                                 outputSchema: shown) { [self, weak store] args in
            guard let store else { throw StudioError("The Bible workspace has closed.") }
            return try reported {
                if let reference = args["reference"] as? String { try update(["action": "preview", "reference": reference], in: store) }
                let outputID = args["output_id"] as? String, chapter = chapter(in: store)
                if let id = args["slide_id"] as? String {
                    guard let place = chapter.slides.firstIndex(where: { $0.id == id }) else { throw StudioError("That verse is no longer on the Bible page. Choose it again.") }
                    return try show(place, outputID: outputID, in: store)
                }
                let index = args["index"] as? Int ?? 0
                guard chapter.chosen.isEmpty || index < chapter.chosen.count else {
                    throw StudioError("This passage has \(chapter.chosen.count) slide\(chapter.chosen.count == 1 ? "" : "s").")
                }
                return try show(chapter.chosen.isEmpty ? nil : chapter.chosen.lowerBound + index, outputID: outputID, in: store)
            }
        }
        store.registerNativeTool(name: "step_scripture", description: "Show the next or previous slide on the Bible page, as its Next and Previous buttons do, going on into the next or previous chapter when this one ends. When the verse that is live isn't in the chosen passage, next shows the passage's first slide.",
                                 inputs: CommandField.structure([CommandField("action", "string", "Which way.", choices: ["next", "previous"]), output]),
                                 outputSchema: shown) { [self, weak store] args in
            guard let store else { throw StudioError("The Bible workspace has closed.") }
            return try reported { try step(forward: args["action"] as? String != "previous", outputID: args["output_id"] as? String, in: store) }
        }
    }

    // MARK: Slides

    /// The slides of the chapter the passage is in, made with the Bible template, and which of them are the passage.
    func chapter(in store: StudioStore) -> Chapter {
        guard let reference = state.reference, !state.preview.isEmpty else { return ([], 0..<0) }
        let setup = store.showSetup.bible, template = store.session.bibleTemplate, startsMedia = store.session.appliesThemeMediaActions ?? true
        if let made, made.reference == reference, made.setup == setup, made.template == template, made.startsMedia == startsMedia { return made.chapter }
        let verses = verses(), first = verses.firstIndex { $0.reference == state.preview.first?.reference } ?? 0
        let last = verses.lastIndex { $0.reference == state.preview.last?.reference } ?? verses.count - 1
        let chapter = BibleSlides.chapter(before: Array(verses.prefix(first)), ScripturePassage(reference: reference, verses: state.preview),
                                          after: Array(verses.dropFirst(last + 1)), setup: setup, template: template, startsMedia: startsMedia)
        made = (reference, setup, template, startsMedia, chapter)
        return chapter
    }

    func slides(in store: StudioStore) -> [StudioSlide] { chapter(in: store).slides }

    /// The slides made from the chosen passage.
    func chosenSlides(in store: StudioStore) -> [StudioSlide] { let chapter = chapter(in: store); return Array(chapter.slides[chapter.chosen]) }

    /// The Bible slide on the displays now, if one is.
    func liveSlideID(in store: StudioStore) -> String? {
        store.outputs.lazy.compactMap { $0.visibleForeground?.slide.id }.first { $0.hasPrefix(BibleSlides.idPrefix) }
    }

    /// Where the passage is, for the Book, Chapter and Verse menus.
    var location: ScriptureLocation? { state.reference.flatMap { try? openText().locate($0) } }

    /// The Bible the page reads, opened.
    private func openText() throws -> ScriptureText {
        guard let translation = state.translation else { throw StudioError("No Bible is on this Mac yet. Download one from the Bible menu.") }
        return try Bibles.text(translation)
    }

    /// Every verse of the chapter, or chapters, the passage is in.
    func verses() -> [ScriptureVerse] {
        guard let place = location, let text = try? openText() else { return state.preview }
        let whole = ScriptureLocation(bookID: place.bookID, chapter: place.chapter, verse: nil, endChapter: place.endChapter, endVerse: nil)
        return (try? text.passage(whole).verses) ?? state.preview
    }

    /// Reads the passage again when another translation was chosen.
    func refresh(in store: StudioStore) {
        let wanted = BibleLibrary.shared.inUse(store.showSetup.bible.translation)
        guard wanted != state.translation else { return }
        // A Bible arriving, such as the first download, answers a message saying there was none.
        if wanted != nil { issue = nil }
        var next = state
        next.translation = wanted
        next.matches = []; next.searched = false; next.showsMatches = false; next.hasMore = false; next.offset = 0
        do {
            guard let reference = state.reference, let wanted else { throw StudioError("") }
            next.preview = try Bibles.text(wanted).passage(reference).verses
        } catch {
            next.reference = nil; next.preview = []
        }
        state = next
        made = nil
    }

    /// Shows a slide by its place in the chapter. One outside the chosen passage becomes the passage.
    private func show(_ place: Int?, outputID: String?, in store: StudioStore) throws -> JSONRecord {
        refresh(in: store)
        guard state.reference != nil else { throw StudioError("Choose a Bible passage first.") }
        var chapter = chapter(in: store)
        guard var place, chapter.slides.indices.contains(place) else { throw StudioError("There are no words at that verse in this edition, or the template has no text box.") }
        if !chapter.chosen.contains(place) {
            let slide = chapter.slides[place]
            try choose(slide.label, in: store)
            chapter = self.chapter(in: store)
            place = chapter.slides.firstIndex { $0.id == slide.id } ?? chapter.chosen.lowerBound
        }
        let reference = state.reference ?? "", slide = chapter.slides[place]
        var call: JSONRecord = ["slide": try StudioJSON.dictionary(slide), "title": reference]
        call["output_id"] = outputID ?? (PlaybackButtonSettings.shared.scope == .selectedOutput ? store.selectedOutput?.id : nil)
        let result = try store.perform("show_bible_slide", call)
        return ["reference": reference, "index": place - chapter.chosen.lowerBound, "label": slide.label, "output_ids": result["output_ids"] ?? []]
    }

    private func step(forward: Bool, outputID: String?, in store: StudioStore) throws -> JSONRecord {
        refresh(in: store)
        guard state.reference != nil, let location else { throw StudioError("Choose a Bible passage first.") }
        let chapter = chapter(in: store), live = liveSlideID(in: store)
        let target: Int
        if let current = chapter.slides.firstIndex(where: { $0.id == live }), chapter.chosen.contains(current) {
            target = current + (forward ? 1 : -1)
        } else if !chapter.chosen.isEmpty {
            target = forward ? chapter.chosen.lowerBound : chapter.chosen.upperBound - 1
        } else {
            throw StudioError("There are no words at that verse in this edition, or the template has no text box.")
        }
        if chapter.slides.indices.contains(target) { return try show(target, outputID: outputID, in: store) }
        // On into the chapter beside this one.
        let whole = ScriptureLocation(bookID: location.bookID, chapter: location.chapter, verse: nil, endChapter: location.endChapter, endVerse: nil)
        let text = try openText()
        guard let beside = text.verse(beside: whole, forward: forward) else { throw StudioError("That is the \(forward ? "end" : "beginning") of the Bible.") }
        try choose(text.passage(ScriptureLocation(bookID: beside.bookID, chapter: beside.chapter, verse: nil, endChapter: beside.chapter, endVerse: nil)).reference, in: store)
        guard let slide = forward ? slides(in: store).first : slides(in: store).last else { throw StudioError("There are no words at that verse in this edition.") }
        try choose(slide.label, in: store)
        jumps += 1
        return try show(slides(in: store).firstIndex { $0.id == slide.id }, outputID: outputID, in: store)
    }

    /// Makes a passage the chosen one without bringing it into view.
    private func choose(_ reference: String, in store: StudioStore) throws {
        let result = try store.perform("get_scripture_passage", ["reference": reference])
        var next = state
        next.preview = try StudioJSON.decode([ScriptureVerse].self, from: result["verses"] ?? [])
        next.reference = result["reference"] as? String
        next.showsMatches = false
        state = next
    }

    private func update(_ args: JSONRecord, in store: StudioStore) throws {
        refresh(in: store)
        var next = state
        let mode = (args["mode"] as? String).flatMap(Mode.init(rawValue:)) ?? state.mode
        let query = args["query"] as? String ?? (mode == state.mode ? state.query : "")
        if mode != state.mode || query != state.query {
            next = ViewState(mode: mode, query: query, section: state.section, translation: state.translation)
            // Typing and searching leave the passage that is open alone until another is chosen.
            if state.reference != nil { next.reference = state.reference; next.preview = state.preview }
        }
        if let section = args["section"] as? String { next.section = section }
        switch args["action"] as? String {
        case "search" where mode == .words:
            let offset = args["offset"] as? Int ?? 0
            let result = try store.perform("search_scripture", ["query": query, "limit": pageSize, "offset": offset])
            next.matches = try StudioJSON.decode([ScriptureVerse].self, from: result["verses"] ?? [])
            next.hasMore = result["has_more"] as? Bool == true
            next.offset = offset
            next.searched = true
            next.showsMatches = true
        case "preview", "search":
            let selected = args["action"] as? String == "preview" ? args["reference"] as? String : query
            guard let selected else { throw StudioError("Specify the Bible reference to preview.") }
            let result = try store.perform("get_scripture_passage", ["reference": selected])
            next.preview = try StudioJSON.decode([ScriptureVerse].self, from: result["verses"] ?? [])
            next.reference = result["reference"] as? String
            next.showsMatches = false
            state = next
            jumps += 1
            return
        case "back_to_matches":
            guard next.searched else { throw StudioError("Search for words first.") }
            next.showsMatches = true
        default: break
        }
        state = next
    }
}

