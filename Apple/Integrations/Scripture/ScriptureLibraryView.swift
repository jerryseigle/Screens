import SwiftUI
#if os(iOS)
import GameController
#endif

/// The Bible page: choose a passage with the menus or by typing it, and its whole chapter fills the page as slides. Click
/// one to show it. The bar above chooses the template and which of its text boxes take the verse and the reference.
struct ScriptureLibraryView: View {
    @ObservedObject var store: StudioStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.deskClose) private var deskClose
    @Environment(\.operatorMotionEnabled) private var motionEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private func finish() { if let deskClose { deskClose() } else { dismiss() } }
    @ObservedObject private var browser = ScriptureBrowser.shared
    @ObservedObject private var library = BibleLibrary.shared

    private var setup: BibleSetup { store.showSetup.bible }
    private var translation: BibleTranslation? { library.inUse(setup.translation) }

    var body: some View {
        VStack(spacing: 0) {
            DeskHeading(title: "Bible", symbol: "book", detail: translation?.name ?? "Download a Bible from the Bible menu", done: finish)
            passageBar
            templateBar
            if let problem = browser.issue ?? library.problem {
                Text(problem).font(Desk.font(size: 12)).foregroundStyle(Desk.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.bottom, 8)
            }
            DeskRule().padding(.horizontal, 20)
            if browser.state.showsMatches { found } else { chapterGrid }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) { actionBar }
        .focusable().focusEffectDisabled()
        .onKeyPress(.rightArrow) { run("step_scripture", ["action": "next"]); return .handled }
        .onKeyPress(.leftArrow) { run("step_scripture", ["action": "previous"]); return .handled }
        .onAppear {
            library.refreshQuietly()
            browser.refresh(in: store)
            if browser.state.reference == nil && !browser.state.searched && browser.state.mode == .reference && !browser.state.query.isEmpty { search() }
        }
        .onChange(of: setup.translation) { browser.refresh(in: store) }
        // A Bible that finishes downloading opens the passage typed before it arrived.
        .onChange(of: library.usable.map(\.id)) {
            browser.refresh(in: store)
            if browser.state.reference == nil && browser.state.mode == .reference && !browser.state.query.isEmpty { search() }
        }
    }

    // MARK: Choosing the passage

    private var passageBar: some View {
        let state = browser.state, place = browser.location
        let books = translation.flatMap { try? Bibles.text($0) }?.books ?? []
        let book = books.first { $0.id == place?.bookID }
        return HStack(spacing: 8) {
            pill(translation?.abbreviation ?? "Bible", help: "Bible", disabled: false) { run("show_bible_choices", ["visible": !browser.biblesOpen]) }
                .popover(isPresented: Binding(get: { browser.biblesOpen }, set: { if !$0, browser.biblesOpen { run("show_bible_choices", ["visible": false]) } }),
                         arrowEdge: .bottom) {
                    BibleChoicesPicker(store: store).frame(width: BibleChoicesPicker.size.width, height: BibleChoicesPicker.size.height).preferredColorScheme(.dark)
                }
            bookButton(book?.name ?? "Book", disabled: books.isEmpty)
            if let book, let place {
                menu(String(place.chapter), help: "Chapter") {
                    ForEach(1...book.verseCounts.count, id: \.self) { chapter in
                        Button(String(chapter)) { preview("\(book.referenceName) \(chapter):1") }
                    }
                }
                let count = book.verseCounts.indices.contains(place.chapter - 1) ? book.verseCounts[place.chapter - 1] : 1
                let first = place.verse ?? 1, last = place.endChapter == place.chapter ? place.endVerse ?? count : count
                menu(place.verse.map(String.init) ?? "All", help: "First verse") {
                    Button("Whole chapter") { preview("\(book.referenceName) \(place.chapter)") }
                    Divider()
                    ForEach(1...count, id: \.self) { verse in
                        Button(String(verse)) { preview(reference(book, place.chapter, verse, max(verse, verse == first ? last : verse))) }
                    }
                }
                Text("to").font(Desk.font(size: 12)).foregroundStyle(Desk.secondary)
                menu(String(last), help: "Last verse") {
                    ForEach(first...max(first, count), id: \.self) { verse in
                        Button(String(verse)) { preview(reference(book, place.chapter, first, verse)) }
                    }
                }
            }
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(Desk.quiet)
                TextField(state.mode == .reference ? "John 3:16–18" : "Word or phrase", text: Binding(get: { state.query }, set: { edit(["query": $0]) }))
                    .textFieldStyle(.plain).onSubmit { search() }
                Picker("Search by", selection: Binding(get: { state.mode }, set: { edit(["mode": $0.rawValue]) })) {
                    Text("Passage").tag(ScriptureBrowser.Mode.reference)
                    Text("Words").tag(ScriptureBrowser.Mode.words)
                }.labelsHidden().macPopUpPicker().buttonStyle(.borderless).fixedSize().accessibilityLabel("Search by")
            }
            .font(Desk.font(size: 13)).padding(.leading, 12).padding(.trailing, 4).frame(height: 32).frame(minWidth: 190)
            .background(.white.opacity(0.07), in: Capsule())
            .overlay { Capsule().strokeBorder(Desk.edge.opacity(0.8), lineWidth: 1).allowsHitTesting(false) }
            Button("Search") { search() }.buttonStyle(DeskControl(primary: true)).disabled(!state.canSearch)
        }
        .padding(.horizontal, 20).padding(.bottom, 8)
    }


    /// Runs a command that waits, such as a download, showing what went wrong on the page.
    private func runAsync(_ name: String, _ fields: JSONRecord = [:]) {
        store.dispatch(name, fields) { error in browser.issue = error.localizedDescription }
    }

    private func reference(_ book: ScriptureText.Book, _ chapter: Int, _ first: Int, _ last: Int) -> String {
        "\(book.referenceName) \(chapter):\(first)" + (last > first ? "–\(last)" : "")
    }

    /// The Book button. It opens the pop-up of books, chapters and verses, as the Themes button opens its pop-up.
    private func bookButton(_ title: String, disabled: Bool) -> some View {
        pill(title, help: "Book", disabled: disabled) { run("set_bible_book_picker", ["visible": browser.picker == nil]) }
            .popover(isPresented: Binding(get: { browser.picker != nil }, set: { if !$0, browser.picker != nil { run("set_bible_book_picker", ["visible": false]) } }),
                     arrowEdge: .bottom) {
                BibleBookPicker(store: store).frame(width: BibleBookPicker.size.width, height: BibleBookPicker.size.height).preferredColorScheme(.dark)
            }
    }

    /// A button in the passage bar that opens a pop-up, with the bar's menus' look.
    private func pill(_ title: String, help: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).font(Desk.font(size: 12.5, weight: .medium)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(.white.opacity(0.07), in: Capsule())
            .overlay { Capsule().strokeBorder(Desk.edge.opacity(0.8), lineWidth: 1).allowsHitTesting(false) }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).foregroundStyle(Desk.accent).disabled(disabled).fixedSize()
        .help(help).accessibilityLabel(help + ": " + title)
    }

    private func menu(_ title: String, help: String, @ViewBuilder _ content: () -> some View) -> some View {
        Menu(content: content) { Text(title).font(Desk.font(size: 12.5, weight: .medium)).lineLimit(1) }
            .macMenuStyle().fixedSize().padding(.horizontal, 10).frame(height: 30)
            .background(.white.opacity(0.07), in: Capsule())
            .overlay { Capsule().strokeBorder(Desk.edge.opacity(0.8), lineWidth: 1).allowsHitTesting(false) }
            .help(help).accessibilityLabel(help + ": " + title)
    }

    // MARK: The template

    private var templateBar: some View {
        let template = store.session.bibleTemplate, boxes = BibleSetup.boxes(in: template)
        let verse = setup.verseBox(in: template), place = setup.referenceBox(in: template)
        let sample = browser.slides(in: store).first
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                caption("Template")
                menu(template.name, help: "Template") {
                    Toggle("Screens' design", isOn: Binding(get: { setup.themeID == nil }, set: { _ in run("set_bible_setup", ["theme_id": ""]) }))
                    Divider()
                    ThemeGalleryMenus(store: store) { theme in
                        Button { run("set_bible_setup", ["theme_id": theme.id]) } label: {
                            Label { Text(theme.name) } icon: {
                                if let picture = ThemeMenuArtwork.picture(of: theme, on: sample, in: store) { picture } else { Image(systemName: "rectangle.dashed") }
                            }.labelStyle(.titleAndIcon)
                        }
                    }
                    Divider()
                    Menu("New template") {
                        ForEach(BibleTemplates.designs, id: \.self) { design in
                            Button(BibleTemplates.title(design)) { run("create_bible_template", ["design": design]); run("open_workspace_view", ["view": "themes"]) }
                        }
                    }
                    Button("Edit template…") {
                        guard let id = setup.themeID else { return }
                        run("open_workspace_view", ["view": "themes"])
                        run("select_presentation_theme", ["theme_id": id])
                    }.disabled(setup.themeID == nil)
                }
                caption("Verse")
                menu(boxes.first { $0.id == verse }?.name ?? "No text box", help: "The text box the verse goes in") {
                    ForEach(boxes, id: \.id) { box in
                        Toggle(box.name, isOn: Binding(get: { box.id == verse }, set: { _ in run("set_bible_setup", ["verse_box": box.id]) }))
                    }
                }
                caption("Reference")
                menu(place == BibleSetup.withVerse ? "With verse" : boxes.first { $0.id == place }?.name ?? "With verse", help: "The text box the reference goes in") {
                    Toggle("With verse", isOn: Binding(get: { place == BibleSetup.withVerse }, set: { _ in run("set_bible_setup", ["reference_box": BibleSetup.withVerse]) }))
                    Divider()
                    ForEach(boxes.filter { $0.id != verse }, id: \.id) { box in
                        Toggle(box.name, isOn: Binding(get: { box.id == place }, set: { _ in run("set_bible_setup", ["reference_box": box.id]) }))
                    }
                }
                menu(setup.reference.title, help: "What the reference names and where it shows") {
                    ForEach(BibleSetup.ReferenceStyle.allCases, id: \.self) { style in
                        Toggle(style.title, isOn: Binding(get: { setup.reference == style }, set: { _ in run("set_bible_setup", ["reference": style.rawValue]) }))
                    }
                }
                menu("Options", help: "How verses are divided into slides") {
                    Toggle("New slide for each verse", isOn: Binding(get: { setup.breaksOnVerse }, set: { run("set_bible_setup", ["break_on_verse": $0]) }))
                    Toggle("Show verse numbers", isOn: Binding(get: { setup.showsVerseNumbers }, set: { run("set_bible_setup", ["verse_numbers": $0]) }))
                    Toggle("Show translation", isOn: Binding(get: { setup.showsTranslation }, set: { run("set_bible_setup", ["show_translation": $0]) }))
                }
            }.padding(.horizontal, 20)
        }.padding(.bottom, 10)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary).fixedSize()
    }

    // MARK: Words found

    private static let columns = [GridItem(.adaptive(minimum: 250), spacing: 14, alignment: .top)]

    /// The verses a word search found. Choosing one opens its chapter there, where a click shows it.
    private var found: some View {
        let state = browser.state
        return VStack(spacing: 0) {
            ScrollView {
                if state.matches.isEmpty {
                    DeskEmpty(icon: "magnifyingglass", title: "No verses have those words. Try fewer words, or another spelling.").padding(.top, 60)
                } else {
                    LazyVGrid(columns: Self.columns, spacing: 14) {
                        ForEach(state.matches) { verse in
                            Button { preview(verse.reference) } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(verse.reference).font(Desk.font(size: 12.5, weight: .semibold)).foregroundStyle(Desk.accent)
                                    Text(verbatim: verse.text).font(Desk.font(size: 12.5)).foregroundStyle(Desk.primary).multilineTextAlignment(.leading).lineLimit(5)
                                    Spacer(minLength: 0)
                                }.frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading).deskCard(padding: 12).contentShape(Rectangle())
                            }.buttonStyle(DeskTileButton()).help("Open \(verse.reference)")
                        }
                    }.padding(20)
                }
            }
            if state.offset > 0 || state.hasMore {
                HStack {
                    Button("Previous results") { search(startingAt: max(0, state.offset - browser.pageSize)) }.disabled(state.offset == 0)
                    Spacer()
                    Button("More results") { search(startingAt: state.offset + browser.pageSize) }.disabled(!state.hasMore)
                }.buttonStyle(DeskControl()).padding(.horizontal, 20).padding(.vertical, 8)
            }
        }
    }

    // MARK: Slides

    /// Every slide of the chapter, with the chosen passage ringed in blue and the live slide in red.
    private var chapterGrid: some View {
        let chapter = browser.chapter(in: store), live = browser.liveSlideID(in: store)
        let template = store.session.bibleTemplate
        // With the whole chapter chosen there is nothing to tell apart.
        let rings = chapter.chosen.count < chapter.slides.count
        return VStack(spacing: 0) {
            if browser.state.searched {
                Button { edit(["action": "back_to_matches"]) } label: { Label("Back to results", systemImage: "chevron.left") }
                    .buttonStyle(DeskControl()).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 10)
            }
            ScrollViewReader { reader in
                ScrollView {
                    if chapter.slides.isEmpty {
                        DeskEmpty(icon: "book", title: "Choose a passage above, then click a slide to show it.").padding(.top, 60)
                    } else {
                        LazyVGrid(columns: Self.columns, spacing: 14) {
                            ForEach(Array(chapter.slides.enumerated()), id: \.element.id) { index, slide in
                                let isLive = slide.id == live, isChosen = rings && chapter.chosen.contains(index)
                                Button { choose(slide) } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        SlideCanvas(slide: slide, media: template.media.first { $0.id == slide.backgroundMediaID }, showTransparency: true)
                                            .environment(\.slideObjectMedia, template.media + store.service.media)
                                            .aspectRatio(16 / 9, contentMode: .fit)
                                            .deskPreviewFrame(ring: isLive ? Desk.live : isChosen ? Desk.accent : nil, emphasized: isLive || isChosen)
                                            .overlay(alignment: .topLeading) { if isLive { DeskPill(text: "LIVE", color: Desk.live).padding(6) } }
                                        Text(slide.label).font(Desk.font(size: 12, weight: .medium)).foregroundStyle(Desk.primary).lineLimit(1)
                                    }.contentShape(Rectangle())
                                }
                                .buttonStyle(DeskTileButton()).help("Show \(slide.label). Shift-click to choose everything up to it.")
                                .accessibilityLabel("Show \(slide.label)").accessibilityAddTraits(isChosen ? .isSelected : [])
                                .id(slide.id)
                            }
                        }.padding(20)
                    }
                }
                .onChange(of: browser.jumps) { scroll(reader, anchor: .center) }
                // Next and Previous move on without the pointer, so the grid follows them only when it has to.
                .onChange(of: live) { if let live { withAnimation(motionEnabled && !reduceMotion ? .easeInOut(duration: 0.2) : nil) { reader.scrollTo(live) } } }
                .onAppear { scroll(reader, anchor: .center) }
            }
        }
    }

    private func scroll(_ reader: ScrollViewProxy, anchor: UnitPoint) {
        if let first = browser.chosenSlides(in: store).first { reader.scrollTo(first.id, anchor: anchor) }
    }

    /// Shows a slide, or with Shift chooses everything from the first chosen verse to it without showing anything.
    private func choose(_ slide: StudioSlide) {
        if Self.shiftHeld, let translation, let text = try? Bibles.text(translation), let place = browser.location, let picked = try? text.locate(slide.label),
           let book = text.books.first(where: { $0.id == place.bookID }), place.chapter == place.endChapter, picked.chapter == place.chapter,
           let first = place.verse, let verse = picked.verse {
            let last = place.endVerse ?? first
            preview(reference(book, place.chapter, min(first, verse), verse < first ? last : picked.endVerse ?? verse))
            return
        }
        run("show_scripture", ["slide_id": slide.id])
    }

    /// Whether Shift is held on the Mac's keyboard or one connected to the iPad.
    private static var shiftHeld: Bool {
        #if os(macOS)
        NSEvent.modifierFlags.contains(.shift)
        #else
        [GCKeyCode.leftShift, .rightShift].contains { GCKeyboard.coalesced?.keyboardInput?.button(forKeyCode: $0)?.isPressed == true }
        #endif
    }

    private var actionBar: some View {
        let state = browser.state
        return HStack(spacing: 8) {
            Button { run("step_scripture", ["action": "previous"]) } label: { Label("Previous", systemImage: "chevron.left") }.buttonStyle(DeskControl())
            Button { run("step_scripture", ["action": "next"]) } label: { Label("Next", systemImage: "chevron.right") }.buttonStyle(DeskControl())
            Spacer(minLength: 8)
            Text("Add to section").font(Desk.font(size: 11.5, weight: .medium)).foregroundStyle(Desk.secondary).fixedSize()
            TextField("Service section", text: Binding(get: { state.section }, set: { edit(["section": $0]) }))
                .textFieldStyle(.plain).font(Desk.font(size: 12.5)).deskField().frame(maxWidth: 160)
            Menu {
                ForEach(browser.sectionNames(in: store), id: \.self) { name in Button(name) { edit(["section": name]) } }
            } label: { Image(systemName: "list.bullet") }.macMenuStyle().fixedSize().accessibilityLabel("Choose service section")
            Button("Add to service") { run("add_previewed_scripture") }.buttonStyle(DeskControl(primary: true)).disabled(!state.canAdd)
        }
        .disabled(state.reference == nil)
        .padding(.leading, 10).padding(.trailing, 8).frame(height: 46)
        .deskGlass(in: Capsule())
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, Desk.panelInset)
    }

    // MARK: Commands

    private func run(_ name: String, _ fields: JSONRecord = [:]) {
        do { try store.perform(name, fields) } catch { browser.issue = error.localizedDescription }
    }

    private func edit(_ fields: JSONRecord) { run("set_scripture_browser", fields) }

    private func preview(_ reference: String) { edit(["action": "preview", "reference": reference]) }

    private func search(startingAt offset: Int = 0) { edit(["action": "search", "offset": offset]) }
}
