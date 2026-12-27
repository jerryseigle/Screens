#if os(iOS)
import SwiftUI

/// The Bible tab: choose a passage by typing it or from the books, and its chapter opens as slides. A tap shows one.
/// It is the same Bible page as the Mac's, with the same commands.
struct PhoneBible: View {
    @ObservedObject var store: StudioStore
    /// The iPhone is sideways.
    let wide: Bool
    @ObservedObject private var browser = ScriptureBrowser.shared
    @ObservedObject private var library = BibleLibrary.shared
    @FocusState private var typing: Bool

    private var translation: BibleTranslation? { library.inUse(store.showSetup.bible.translation) }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                search
                choices
                FindScriptureResult { run($0, $1) }
                if translation != nil, let problem = browser.issue ?? library.problem {
                    Text(problem).font(Desk.font(size: 13)).foregroundStyle(Desk.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 10)
            if browser.state.showsMatches { found } else { chapter }
        }
        .onAppear {
            library.refreshQuietly()
            openTyped()
        }
        .onChange(of: store.showSetup.bible.translation) { browser.refresh(in: store) }
        // A Bible that finishes downloading opens the passage typed before it arrived.
        .onChange(of: library.usable.map(\.id)) { openTyped() }
        .sheet(isPresented: Binding(get: { browser.biblesOpen }, set: { if !$0, browser.biblesOpen { run("show_bible_choices", ["visible": false]) } })) {
            BibleChoicesPicker(store: store).padding(.top, 8).presentationDragIndicator(.visible).presentationBackground(Desk.panel).preferredColorScheme(.dark)
        }
        .sheet(isPresented: Binding(get: { browser.picker != nil }, set: { if !$0, browser.picker != nil { run("set_bible_book_picker", ["visible": false]) } })) {
            BibleBookPicker(store: store).padding(.top, 8).presentationDragIndicator(.visible).presentationBackground(Desk.panel).preferredColorScheme(.dark)
        }
    }

    // MARK: Choosing the passage

    private var search: some View {
        let state = browser.state
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Desk.secondary)
            TextField(state.mode == .reference ? "John 3:16–18" : "Word or phrase", text: Binding(get: { state.query }, set: { edit(["query": $0]) }))
                .textFieldStyle(.plain).focused($typing).submitLabel(.search).autocorrectionDisabled()
                .onSubmit { edit(["action": "search", "offset": 0]) }
            Menu {
                Picker("Search by", selection: Binding(get: { state.mode }, set: { edit(["mode": $0.rawValue]) })) {
                    Text("Passage").tag(ScriptureBrowser.Mode.reference)
                    Text("Words").tag(ScriptureBrowser.Mode.words)
                }
            } label: {
                HStack(spacing: 4) {
                    Text(state.mode == .reference ? "Passage" : "Words")
                    Image(systemName: "chevron.up.chevron.down").font(Desk.font(size: 9, weight: .bold))
                }
                .font(Desk.font(size: 13, weight: .semibold)).foregroundStyle(Desk.accent).frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Search by")
        }
        .font(Desk.font(size: 16)).padding(.horizontal, 14).frame(minHeight: 46)
        .background(.white.opacity(0.07), in: Capsule())
        .overlay { Capsule().strokeBorder(Desk.edge.opacity(0.8), lineWidth: 1).allowsHitTesting(false) }
    }

    private var choices: some View {
        HStack(spacing: 8) {
            choice(translation?.abbreviation ?? "Get a Bible", symbol: "book.closed", help: "Bible") { run("show_bible_choices", ["visible": true]) }
            choice(browser.state.reference ?? "Books", symbol: "list.bullet", help: "Passage") { run("set_bible_book_picker", ["visible": true]) }
                .disabled(translation == nil)
            FindScriptureButton(icon: true) { run($0, $1) }
            Spacer(minLength: 0)
            Button { run("add_previewed_scripture") } label: { Label("Add", systemImage: "plus").frame(minHeight: 30) }
                .buttonStyle(DeskControl()).disabled(!browser.state.canAdd).accessibilityLabel("Add to service")
        }
    }

    private func choice(_ title: String, symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(Desk.font(size: 12, weight: .semibold))
                Text(title).font(Desk.font(size: 14, weight: .semibold)).lineLimit(1)
                Image(systemName: "chevron.down").font(Desk.font(size: 9, weight: .bold))
            }
            .foregroundStyle(Desk.accent).padding(.horizontal, 14).frame(height: 38)
            .background(Desk.accent.opacity(0.13), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityLabel(help + ": " + title)
    }

    // MARK: Verses

    /// The verses a word search found. Choosing one opens its chapter there.
    private var found: some View {
        let state = browser.state
        return ScrollView {
            LazyVStack(spacing: 8) {
                if state.matches.isEmpty {
                    DeskEmpty(icon: "magnifyingglass", title: "No verses have those words. Try fewer words, or another spelling.")
                }
                ForEach(state.matches) { verse in
                    Button { edit(["action": "preview", "reference": verse.reference]) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verse.reference).font(Desk.font(size: 14, weight: .semibold)).foregroundStyle(Desk.accent)
                            Text(verbatim: verse.text).font(Desk.font(size: 14.5)).foregroundStyle(Desk.primary).multilineTextAlignment(.leading).lineLimit(4)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).deskCard(padding: 14).contentShape(Rectangle())
                    }
                    .buttonStyle(PhonePressStyle())
                }
                if state.offset > 0 || state.hasMore {
                    HStack {
                        Button("Previous results") { edit(["action": "search", "offset": max(0, state.offset - browser.pageSize)]) }.disabled(state.offset == 0)
                        Spacer()
                        Button("More results") { edit(["action": "search", "offset": state.offset + browser.pageSize]) }.disabled(!state.hasMore)
                    }.buttonStyle(DeskControl()).padding(.top, 4)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    /// The whole chapter, with the chosen verses ringed in blue and the live one in red.
    private var chapter: some View {
        let chapter = browser.chapter(in: store), live = browser.liveSlideID(in: store)
        let template = store.session.bibleTemplate
        let rings = chapter.chosen.count < chapter.slides.count
        return ScrollViewReader { reader in
            ScrollView {
                if browser.state.searched {
                    Button { edit(["action": "back_to_matches"]) } label: { Label("Back to results", systemImage: "chevron.left") }
                        .buttonStyle(DeskControl()).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 10)
                }
                if translation == nil {
                    DeskEmpty(icon: "book", title: "Download a Bible to show verses. The King James Version is free.", action: "Get a Bible") {
                        run("show_bible_choices", ["visible": true])
                    }
                } else if chapter.slides.isEmpty {
                    DeskEmpty(icon: "book", title: "Type a passage or choose it from the books, then tap a verse to show it.")
                } else {
                    LazyVGrid(columns: PhoneLayout.slideColumns(wide: wide), spacing: 14) {
                        ForEach(Array(chapter.slides.enumerated()), id: \.element.id) { index, slide in
                            let isLive = slide.id == live, isChosen = rings && chapter.chosen.contains(index)
                            Button { run("show_scripture", ["slide_id": slide.id]) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Color.black.aspectRatio(16 / 9, contentMode: .fit)
                                        .overlay {
                                            SlideCanvas(slide: slide, media: template.media.first { $0.id == slide.backgroundMediaID })
                                                .environment(\.slideObjectMedia, template.media + store.service.media).allowsHitTesting(false)
                                        }
                                        .deskPreviewFrame(ring: isLive ? Desk.live : isChosen ? Desk.accent : nil, emphasized: isLive || isChosen, radius: 11)
                                        .overlay(alignment: .topLeading) {
                                            if isLive { DeskPill(text: "LIVE", color: Desk.live, filled: true, label: Desk.label(on: .live)).padding(7) }
                                        }
                                    Text(slide.label).font(Desk.font(size: 14, weight: .medium)).foregroundStyle(isLive ? Desk.primary : Desk.secondary).lineLimit(1)
                                        .padding(.horizontal, 2)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PhonePressStyle())
                            .accessibilityLabel("Show \(slide.label)").accessibilityValue(isLive ? "Live" : "")
                            .id(slide.id)
                        }
                    }
                    .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 16)
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .onChange(of: browser.jumps) { scroll(reader) }
            .onChange(of: live) { if let live { withAnimation(.easeInOut(duration: 0.25)) { reader.scrollTo(live, anchor: .center) } } }
            .onAppear { scroll(reader) }
        }
    }

    private func scroll(_ reader: ScrollViewProxy) {
        if let first = browser.chosenSlides(in: store).first { reader.scrollTo(first.id, anchor: .center) }
    }

    private func openTyped() {
        browser.refresh(in: store)
        let state = browser.state
        if state.reference == nil, !state.searched, state.mode == .reference, !state.query.isEmpty { edit(["action": "search", "offset": 0]) }
    }

    private func run(_ name: String, _ fields: JSONRecord = [:]) {
        typing = false
        do { try store.perform(name, fields) } catch { browser.issue = error.localizedDescription }
    }

    /// Typing goes through the command too, without putting the keyboard away.
    private func edit(_ fields: JSONRecord) {
        if fields["action"] != nil { typing = false }
        do { try store.perform("set_scripture_browser", fields) } catch { browser.issue = error.localizedDescription }
    }
}
#endif
