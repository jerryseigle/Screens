import SwiftUI

/// Where the Book pop-up on the Bible page is: every book, then the chosen book's chapters, then that chapter's verses.
/// Choosing a first verse and then a last one previews that passage; Whole chapter previews the chapter.
struct BookPicker: Equatable {
    enum Step: String, CaseIterable { case books, chapters, verses }
    var step = Step.books
    /// The book chosen, numbered from 1 in the Bible's order.
    var bookID: Int?
    var chapter: Int?
    /// The first verse, once chosen, waiting for the last.
    var firstVerse: Int?

    var record: JSONRecord {
        var record: JSONRecord = ["visible": true, "step": step.rawValue]
        record["book_number"] = bookID
        record["chapter"] = chapter
        record["first_verse"] = firstVerse
        return record
    }
}

extension ScriptureBrowser {
    /// The Book pop-up's command. Every tap in it runs this, so a chatbot can open it, step through it and choose.
    func registerBookPicker(in store: StudioStore) {
        let state = CommandField.structure([
            CommandField("visible", "boolean", "The pop-up is open."),
            CommandField("step", "string", "What it shows: books, a book's chapters, or a chapter's verses.", required: false, choices: BookPicker.Step.allCases.map(\.rawValue)),
            CommandField("book_number", "integer", "The book chosen, 1 to 66 in the Bible's order.", required: false),
            CommandField("chapter", "integer", "The chapter chosen.", required: false),
            CommandField("first_verse", "integer", "The first verse chosen, waiting for the last.", required: false)])
        store.registerNativeTool(name: "set_bible_book_picker", description: "Work the Book pop-up on the Bible page, as tapping in it does. visible opens or closes it at the book that is open. book_number chooses a book and shows its chapters (a book with one chapter goes straight to its verses), chapter shows that chapter's verses, step goes back to books or chapters, whole_chapter previews the chapter, and verse chooses the first verse, then the last, which previews the passage and closes the pop-up. Read the books and their chapter and verse counts with list_bible_books.",
                                 inputs: CommandField.structure([
                                    CommandField("visible", "boolean", "Open or close the pop-up.", required: false),
                                    CommandField("step", "string", "Go back to the books or the chapters.", required: false, choices: ["books", "chapters"]),
                                    CommandField("book_number", "integer", "Choose a book, 1 to 66.", required: false, min: 1),
                                    CommandField("chapter", "integer", "Choose a chapter of the chosen book.", required: false, min: 1),
                                    CommandField("verse", "integer", "Choose the first verse, then the last.", required: false, min: 1),
                                    CommandField("whole_chapter", "boolean", "Preview the whole chosen chapter.", required: false)]),
                                 outputSchema: state) { [self, weak store] args in
            guard let store else { throw StudioError("The Bible workspace has closed.") }
            if args["visible"] as? Bool == true { biblesOpen = false; options = nil }
            return try pickBook(args, in: store)?.record ?? ["visible": false]
        }
        registerBiblePicker(in: store)
    }

    /// The Bible pop-up's command.
    func registerBiblePicker(in store: StudioStore) {
        store.registerNativeTool(name: "show_bible_choices", description: "Open or close the Bible pop-up on the Bible page, as its Bible button does. It lists every Bible: those on this Mac to choose (set_bible_setup translation), the rest to download (download_bible) or buy (buy_bible), Refresh List (refresh_bibles), and Remove from This Mac on each downloaded one (remove_bible). get_bibles reads the list.",
                                 inputs: CommandField.structure([CommandField("visible", "boolean", "Open the pop-up.")]),
                                 outputSchema: CommandField.structure([CommandField("visible", "boolean", "The pop-up is open.")])) { [self] args in
            biblesOpen = args["visible"] as? Bool ?? true
            if biblesOpen { picker = nil; options = nil }
            return ["visible": biblesOpen]
        }
    }

    private func pickBook(_ args: JSONRecord, in store: StudioStore) throws -> BookPicker? {
        if let visible = args["visible"] as? Bool {
            guard visible else { picker = nil; return nil }
            // It opens at the book and chapter that are open, so a nearby chapter is one tap away.
            if picker == nil { picker = location.map { BookPicker(step: .chapters, bookID: $0.bookID, chapter: $0.chapter) } ?? BookPicker() }
        }
        guard var next = picker else { throw StudioError("Open the Book pop-up first, with visible.") }
        guard let translation = BibleLibrary.shared.inUse(store.showSetup.bible.translation) else {
            throw StudioError("No Bible is on this Mac yet. Download one from the Bible menu.")
        }
        let books = try Bibles.text(translation).books
        func book(_ id: Int?) throws -> ScriptureText.Book {
            guard let id, let found = books.first(where: { $0.id == id }) else { throw StudioError("Choose a book from 1 to \(books.count).") }
            return found
        }
        if let step = (args["step"] as? String).flatMap(BookPicker.Step.init(rawValue:)) {
            next.step = step
            next.firstVerse = nil
            if step == .books { next.chapter = nil }
        }
        if let id = args["book_number"] as? Int {
            let chosen = try book(id)
            next = BookPicker(step: chosen.verseCounts.count == 1 ? .verses : .chapters, bookID: id, chapter: chosen.verseCounts.count == 1 ? 1 : nil)
        }
        if let chapter = args["chapter"] as? Int {
            guard (1...max(1, try book(next.bookID).verseCounts.count)).contains(chapter) else { throw StudioError("That book has no chapter \(chapter).") }
            next.step = .verses; next.chapter = chapter; next.firstVerse = nil
        }
        let chosen = try? book(next.bookID)
        if args["whole_chapter"] as? Bool == true {
            guard let chosen, let chapter = next.chapter else { throw StudioError("Choose a book and a chapter first.") }
            try open("\(chosen.referenceName) \(chapter)", in: store)
            return nil
        }
        if let verse = args["verse"] as? Int {
            guard let chosen, let chapter = next.chapter, chosen.verseCounts.indices.contains(chapter - 1), (1...chosen.verseCounts[chapter - 1]).contains(verse) else {
                throw StudioError("Choose a verse of the chosen chapter.")
            }
            guard let first = next.firstVerse else { next.firstVerse = verse; picker = next; return next }
            let (from, to) = (min(first, verse), max(first, verse))
            try open("\(chosen.referenceName) \(chapter):\(from)" + (to > from ? "–\(to)" : ""), in: store)
            return nil
        }
        picker = next
        return next
    }

    /// Previews the passage and closes the pop-up.
    private func open(_ reference: String, in store: StudioStore) throws {
        try store.perform("set_scripture_browser", ["action": "preview", "reference": reference])
        picker = nil
    }
}

/// The Book pop-up on the Bible page, drawn like the Themes pop-up: a title with Back, then every book in a grid under
/// Old Testament and New Testament, then the chosen book's chapters, then that chapter's verses. Every tap runs
/// set_bible_book_picker.
struct BibleBookPicker: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var browser = ScriptureBrowser.shared

    static let size = CGSize(width: 468, height: 540)

    private var picker: BookPicker { browser.picker ?? BookPicker() }
    private var books: [ScriptureText.Book] {
        BibleLibrary.shared.inUse(store.showSetup.bible.translation).flatMap { try? Bibles.text($0) }?.books ?? []
    }
    private var book: ScriptureText.Book? { books.first { $0.id == picker.bookID } }

    var body: some View {
        VStack(spacing: 0) {
            header
            DeskRule()
            ScrollView {
                Group {
                    switch picker.step {
                    case .books: bookGrid
                    case .chapters: chapterGrid
                    case .verses: verseGrid
                    }
                }
                .padding(14)
            }
        }
        .foregroundStyle(Desk.primary).tint(Desk.accent)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bible-book-picker")
    }

    private var title: String {
        guard let book else { return "Books" }
        guard picker.step == .verses, let chapter = picker.chapter else { return book.name }
        return "\(book.referenceName) \(chapter)"
    }

    private var header: some View {
        ZStack {
            Text(title).font(Desk.font(size: 14, weight: .semibold)).lineLimit(1).padding(.horizontal, 76).accessibilityAddTraits(.isHeader)
            HStack {
                if picker.step != .books {
                    // Back goes to the chapters from the verses, unless the book has only one chapter.
                    let back = picker.step == .verses && (book?.verseCounts.count ?? 1) > 1 ? "chapters" : "books"
                    Button { run(["step": back]) } label: { Image(systemName: "chevron.backward") }
                        .buttonStyle(DeskIconButton(size: 30, tint: Desk.primary)).deskIcon(back == "books" ? "All books" : "Chapters")
                }
                Spacer()
            }
        }
        .padding(.horizontal, 10).frame(height: 46)
    }

    private var bookGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach([("Old Testament", books.prefix(39)), ("New Testament", books.dropFirst(39))], id: \.0) { part in
                SectionCaption(label: part.0)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 98), spacing: 6)], spacing: 6) {
                    ForEach(Array(part.1)) { choice in
                        cell(choice.name, on: choice.id == browser.location?.bookID) { run(["book_number": choice.id]) }
                    }
                }
                .padding(.bottom, 8)
            }
        }
    }

    private var chapterGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionCaption(label: "Chapter")
            numbers(book?.verseCounts.count ?? 0, on: { browser.location?.bookID == picker.bookID && browser.location?.chapter == $0 }) { run(["chapter": $0]) }
        }
    }

    private var verseGrid: some View {
        let count = book.flatMap { book in picker.chapter.flatMap { book.verseCounts.indices.contains($0 - 1) ? book.verseCounts[$0 - 1] : nil } } ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            if let first = picker.firstVerse {
                Text("From verse \(first). Choose the last verse, or show just this one.").font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary)
                Button("Only verse \(first)") { run(["verse": first]) }.buttonStyle(DeskControl(primary: true))
            } else {
                SectionCaption(label: "First verse")
                Button("Whole chapter") { run(["whole_chapter": true]) }.buttonStyle(DeskControl())
            }
            numbers(count, on: { $0 == picker.firstVerse }) { run(["verse": $0]) }
        }
    }

    private func numbers(_ count: Int, on: @escaping (Int) -> Bool, choose: @escaping (Int) -> Void) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 6) {
            ForEach(Array(1...max(1, count)), id: \.self) { number in
                cell(String(number), on: on(number)) { choose(number) }.opacity(count == 0 ? 0 : 1)
            }
        }
    }

    private func cell(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Desk.font(size: 12.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(on ? Desk.selected : Color.white.opacity(0.06), in: Desk.controlShape)
                .overlay { Desk.controlShape.strokeBorder(on ? Desk.accent.opacity(0.7) : Desk.edge, lineWidth: 1) }
                .contentShape(Desk.controlShape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func run(_ fields: JSONRecord) {
        do { try store.perform("set_bible_book_picker", fields) } catch { browser.issue = error.localizedDescription }
    }
}

/// The Bible pop-up on the Bible page, drawn like the Book pop-up: the Bibles on this Mac to choose, then the others from
/// Screens Cloud to download or buy. Each runs the command its row names.
struct BibleChoicesPicker: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var library = BibleLibrary.shared
    @ObservedObject private var browser = ScriptureBrowser.shared
    @ObservedObject private var account = CloudAccount.shared

    static let size = CGSize(width: 400, height: 440)

    private var inUse: String? { library.inUse(store.showSetup.bible.translation)?.id }
    private var all: [BibleLibrary.Entry] { library.entries + library.keptEntries }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Bibles").font(Desk.font(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
                HStack {
                    Spacer()
                    Button { runAsync("refresh_bibles") } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(DeskIconButton(size: 30, tint: Desk.primary)).deskIcon("Refresh List")
                        .disabled(!account.isSignedIn)
                }
            }
            .padding(.horizontal, 10).frame(height: 46)
            DeskRule()
            if account.isSignedIn { bibles } else { signIn }
        }
        .foregroundStyle(Desk.primary).tint(Desk.accent)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bible-choices")
    }

    /// Every Bible comes from Screens Cloud, so signing in is one button here, in place of a trip to Settings.
    private var signIn: some View {
        VStack(spacing: 14) {
            Image(systemName: "book.closed").font(.system(size: 34)).foregroundStyle(Desk.secondary)
            Text(account.signingIn ? "Finish signing in with your browser." : "Sign in to get your Bibles.")
                .font(Desk.font(size: 14, weight: .semibold)).multilineTextAlignment(.center)
            if account.signingIn {
                ProgressView().controlSize(.small)
                Button("Cancel") { runAsync("cancel_cloud_sign_in") }.buttonStyle(DeskControl())
            } else {
                Button("Sign In") {
                    if account.problem != nil { runAsync("dismiss_cloud_problem") }
                    runAsync("sign_in_to_cloud")
                }.buttonStyle(.bordered).controlSize(.large).tint(Desk.primary)
                if let problem = account.problem {
                    Text(problem.message).font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary).multilineTextAlignment(.center)
                }
            }
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bibles: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                let here = all.filter { library.isDownloaded($0.id) }, others = all.filter { !library.isDownloaded($0.id) }
                if all.isEmpty {
                    Text("No Bibles yet.")
                        .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary).frame(maxWidth: .infinity).padding(.vertical, 24)
                }
                if !here.isEmpty {
                    SectionCaption(label: "On this Mac")
                    ForEach(here) { entry in row(entry) }
                }
                if !others.isEmpty {
                    SectionCaption(label: "More Bibles").padding(.top, here.isEmpty ? 0 : 10)
                    ForEach(others) { entry in row(entry) }
                }
            }
            .padding(14)
        }
    }

    @ViewBuilder private func row(_ entry: BibleLibrary.Entry) -> some View {
        let here = library.isDownloaded(entry.id), on = here && entry.id == inUse
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(Desk.font(size: 12.5, weight: .medium)).lineLimit(1)
                Text(entry.abbreviation).font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary)
            }
            Spacer()
            if here {
                if on { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Desk.accent) }
                Menu {
                    Button("Remove from This Mac") { runAsync("remove_bible", ["bible_id": entry.id]) }
                } label: { Image(systemName: "ellipsis") }
                    .macMenuStyle().menuIndicator(.hidden).fixedSize().help("More for \(entry.name)")
            } else if library.downloading.contains(entry.id) {
                ProgressView().controlSize(.small)
            } else if entry.owned || entry.price == 0 {
                Button("Download") { runAsync("download_bible", ["bible_id": entry.id]) }.buttonStyle(DeskControl())
            } else {
                Button("Buy for \(entry.priceText)…") { runAsync("buy_bible", ["bible_id": entry.id]) }.buttonStyle(DeskControl())
            }
        }
        .padding(.horizontal, 10).frame(minHeight: 44)
        .background(on ? Desk.selected : Color.white.opacity(0.04), in: Desk.controlShape)
        .contentShape(Desk.controlShape)
        .onTapGesture { if here { choose(entry.id) } }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func choose(_ id: String) {
        do {
            try store.perform("set_bible_setup", ["translation": id])
            try store.perform("show_bible_choices", ["visible": false])
        } catch { browser.issue = error.localizedDescription }
    }

    private func runAsync(_ name: String, _ fields: JSONRecord = [:]) {
        store.dispatch(name, fields) { error in browser.issue = error.localizedDescription }
    }
}
