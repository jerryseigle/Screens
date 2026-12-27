import SwiftUI

/// Where the Options pop-up on the Bible page is: the options, or the themes to choose one for Bible slides.
struct BibleOptionsPage: Equatable {
    enum Page: String, CaseIterable { case options, themes }
    var page = Page.options
    /// The gallery whose layouts the themes show. Nil lists the galleries.
    var galleryID: String?
}

extension ScriptureBrowser {
    /// The Options pop-up's command. Its settings are set_bible_setup's.
    func registerBibleOptions(in store: StudioStore) {
        let pages = BibleOptionsPage.Page.allCases.map(\.rawValue)
        store.registerNativeTool(name: "show_bible_options", description: "Open or close the Options pop-up on the Bible page, as its Options button does. It holds how Bible slides are made, changed with set_bible_setup: verse numbers, a new slide for each verse, the translation, the reference, the text boxes and the theme. page themes shows the same themes as the Themes pop-up, where choosing one is for Bible slides only (set_bible_setup theme_id).",
                                 inputs: CommandField.structure([
                                    CommandField("visible", "boolean", "Open the pop-up."),
                                    CommandField("page", "string", "What it shows. Defaults to options.", required: false, choices: pages),
                                    CommandField("gallery_id", "string", "Gallery whose layouts to show, from list_theme_galleries. Leave out to list the galleries.", required: false)]),
                                 outputSchema: CommandField.structure([
                                    CommandField("visible", "boolean", "The pop-up is open."),
                                    CommandField("page", "string", "What it shows.", required: false, choices: pages),
                                    CommandField("gallery_id", "string", "Gallery whose layouts it shows.", required: false)])) { [self, weak store] args in
            guard args["visible"] as? Bool ?? true else { options = nil; return ["visible": false] }
            var next = BibleOptionsPage(page: (args["page"] as? String).flatMap(BibleOptionsPage.Page.init(rawValue:)) ?? .options)
            if let id = args["gallery_id"] as? String, !id.isEmpty {
                guard store?.presentationThemeGalleries.contains(where: { $0.id == id }) == true else { throw StudioError("Choose a gallery from the theme library.") }
                next.page = .themes
                next.galleryID = id
            }
            biblesOpen = false; picker = nil
            options = next
            var record: JSONRecord = ["visible": true, "page": next.page.rawValue]
            record["gallery_id"] = next.galleryID
            return record
        }
    }
}

/// The Options pop-up on the Bible page, drawn like the Bibles pop-up beside it: how verses are divided, what the
/// reference says, which text boxes take them, and the theme. The theme opens the Themes pop-up's own panel, for Bible
/// slides only.
struct BibleOptionsPicker: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var browser = ScriptureBrowser.shared

    private var setup: BibleSetup { store.showSetup.bible }
    static let optionsSize = CGSize(width: 400, height: 560)
    private var size: CGSize { browser.options?.page == .themes ? ThemeBrowser.size : Self.optionsSize }

    var body: some View {
        Group {
            if browser.options?.page == .themes { ThemeBrowser(store: store, purpose: .bible) } else { options }
        }
        .frame(width: size.width, height: size.height)
    }

    private var options: some View {
        let template = store.session.bibleTemplate, boxes = BibleSetup.boxes(in: template)
        let verse = setup.verseBox(in: template), place = setup.referenceBox(in: template)
        return VStack(spacing: 0) {
            Text("Options").font(Desk.font(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader).frame(height: 46)
            DeskRule()
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    SectionCaption(label: "Theme")
                    themeRow(template)
                    SectionCaption(label: "Slides").padding(.top, 10)
                    toggle("Show verse numbers", setup.showsVerseNumbers, "verse_numbers")
                    toggle("New slide for each verse", setup.breaksOnVerse, "break_on_verse")
                    toggle("Show translation", setup.showsTranslation, "show_translation")
                    SectionCaption(label: "Reference").padding(.top, 10)
                    ForEach(BibleSetup.ReferenceStyle.allCases, id: \.self) { style in
                        choice(style.title, on: setup.reference == style) { set(["reference": style.rawValue]) }
                    }
                    SectionCaption(label: "Text boxes").padding(.top, 10)
                    boxRow("Verse", value: boxes.first { $0.id == verse }?.name ?? "No text box") {
                        ForEach(boxes, id: \.id) { box in
                            Toggle(box.name, isOn: Binding(get: { box.id == verse }, set: { _ in set(["verse_box": box.id]) }))
                        }
                    }
                    boxRow("Reference", value: place == BibleSetup.withVerse ? "With verse" : boxes.first { $0.id == place }?.name ?? "With verse") {
                        Toggle("With verse", isOn: Binding(get: { place == BibleSetup.withVerse }, set: { _ in set(["reference_box": BibleSetup.withVerse]) }))
                        Divider()
                        ForEach(boxes.filter { $0.id != verse }, id: \.id) { box in
                            Toggle(box.name, isOn: Binding(get: { box.id == place }, set: { _ in set(["reference_box": box.id]) }))
                        }
                    }
                }
                .padding(14)
            }
        }
        .foregroundStyle(Desk.primary).tint(Desk.accent)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bible-options")
    }

    /// The theme in use, drawn on a verse, with a chevron because it opens the themes.
    private func themeRow(_ template: PresentationTheme) -> some View {
        Button { run("show_bible_options", ["visible": true, "page": "themes"]) } label: {
            HStack(spacing: 12) {
                ThemeLayoutArtwork(store: store, theme: template, sample: browser.slides(in: store).first).frame(width: 96)
                    .deskPreviewFrame(radius: min(Desk.slideRadius, 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(template.name).font(Desk.font(size: 12.5, weight: .medium)).lineLimit(2)
                    Text("Bible slides only").font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Desk.secondary)
            }
            .padding(10).background(Color.white.opacity(0.04), in: Desk.controlShape).contentShape(Desk.controlShape)
        }
        .buttonStyle(.plain).help("Choose the theme for Bible slides").accessibilityLabel("Theme: " + template.name)
    }

    private func toggle(_ title: String, _ on: Bool, _ key: String) -> some View {
        HStack {
            Text(title).font(Desk.font(size: 12.5, weight: .medium))
            Spacer()
            Toggle(title, isOn: Binding(get: { on }, set: { set([key: $0]) })).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        .padding(.horizontal, 10).frame(minHeight: 36).background(Color.white.opacity(0.04), in: Desk.controlShape)
    }

    private func choice(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(Desk.font(size: 12.5, weight: .medium))
                Spacer()
                if on { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Desk.accent) }
            }
            .padding(.horizontal, 10).frame(minHeight: 36)
            .background(on ? Desk.selected : Color.white.opacity(0.04), in: Desk.controlShape).contentShape(Desk.controlShape)
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func boxRow(_ title: String, value: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack {
            Text(title).font(Desk.font(size: 12.5, weight: .medium))
            Spacer()
            Menu(content: content) { Text(value).font(Desk.font(size: 12.5)).lineLimit(1) }.macMenuStyle().fixedSize()
                .accessibilityLabel(title + " text box: " + value)
        }
        .padding(.horizontal, 10).frame(minHeight: 36).background(Color.white.opacity(0.04), in: Desk.controlShape)
    }

    private func set(_ fields: JSONRecord) { run("set_bible_setup", fields) }

    private func run(_ name: String, _ fields: JSONRecord) {
        do { try store.perform(name, fields) } catch { browser.issue = error.localizedDescription }
    }
}
