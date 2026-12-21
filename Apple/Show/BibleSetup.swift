import Foundation

/// How Bible slides are made: the translation, the template, which of its text boxes take the verse and the reference,
/// and how verses are divided into slides. Saved with the show setup, so it is the same every week.
struct BibleSetup: Codable, Equatable {
    /// What a reference names, and on which slides it shows.
    enum ReferenceStyle: String, Codable, CaseIterable {
        case eachVerse = "each_verse", passageEach = "passage_each", passageLast = "passage_last", none

        var title: String {
            switch self {
            case .eachVerse: "Verse on each slide"
            case .passageEach: "Passage on each slide"
            case .passageLast: "Passage on last slide"
            case .none: "No reference"
            }
        }
    }

    /// Stands for the verse's own box when the reference is written under the words.
    static let withVerse = "with_verse"

    /// The Bible in use, by its ID on Screens Cloud. The King James Version, which is free there, to start.
    var translation = "kjv"
    /// The template. Nil uses the design that comes with Screens.
    var themeID: String?
    /// The template's text boxes for the verse and the reference. Nil picks them by name.
    var verseBoxID: String?
    var referenceBoxID: String?
    var reference = ReferenceStyle.eachVerse
    var showsTranslation = true
    var showsVerseNumbers = false
    var breaksOnVerse = true

    init() {}

    private enum CodingKeys: String, CodingKey {
        case translation, themeID, verseBoxID, referenceBoxID, reference, showsTranslation, showsVerseNumbers, breaksOnVerse
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        translation = (try? values.decodeIfPresent(String.self, forKey: .translation)) ?? "kjv"
        themeID = try? values.decodeIfPresent(String.self, forKey: .themeID)
        verseBoxID = try? values.decodeIfPresent(String.self, forKey: .verseBoxID)
        referenceBoxID = try? values.decodeIfPresent(String.self, forKey: .referenceBoxID)
        reference = (try? values.decodeIfPresent(ReferenceStyle.self, forKey: .reference)) ?? .eachVerse
        showsTranslation = (try? values.decodeIfPresent(Bool.self, forKey: .showsTranslation)) ?? true
        showsVerseNumbers = (try? values.decodeIfPresent(Bool.self, forKey: .showsVerseNumbers)) ?? false
        breaksOnVerse = (try? values.decodeIfPresent(Bool.self, forKey: .breaksOnVerse)) ?? true
    }

    /// The text boxes a verse and a reference can go in, with their names.
    static func boxes(in theme: PresentationTheme) -> [(id: String, name: String)] {
        theme.elements.filter { $0.elementKind == .text }.enumerated().map { index, box in
            let words = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = [box.name ?? "", words].first { !$0.isEmpty } ?? "Text \(index + 1)"
            return (box.id, String(name.prefix(40)))
        }
    }

    /// The box the verse goes in: the one chosen, one named for it, or the biggest that isn't the reference's.
    func verseBox(in theme: PresentationTheme) -> String? {
        let boxes = Self.boxes(in: theme)
        if let verseBoxID, boxes.contains(where: { $0.id == verseBoxID }) { return verseBoxID }
        let taken = referenceBoxID.flatMap { id in boxes.contains { $0.id == id } ? id : nil } ?? Self.named(["reference", "citation"], in: boxes)
        let free = boxes.filter { $0.id != taken || boxes.count == 1 }
        if let named = Self.named(["bible", "verse", "scripture"], in: free) { return named }
        let areas = Dictionary(theme.elements.map { ($0.id, $0.boxWidth * $0.boxHeight) }, uniquingKeysWith: { first, _ in first })
        return free.max { areas[$0.id, default: 0] < areas[$1.id, default: 0] }?.id
    }

    /// The box the reference goes in, or with_verse when it is written under the words.
    func referenceBox(in theme: PresentationTheme) -> String? {
        let boxes = Self.boxes(in: theme), verse = verseBox(in: theme)
        if referenceBoxID == Self.withVerse { return Self.withVerse }
        if let referenceBoxID, referenceBoxID != verse, boxes.contains(where: { $0.id == referenceBoxID }) { return referenceBoxID }
        let free = boxes.filter { $0.id != verse }
        return Self.named(["reference", "citation"], in: free) ?? free.first?.id ?? (boxes.isEmpty ? nil : Self.withVerse)
    }

    private static func named(_ words: [String], in boxes: [(id: String, name: String)]) -> String? {
        for word in words { if let box = boxes.first(where: { $0.name.lowercased().contains(word) }) { return box.id } }
        return nil
    }
}

/// The designs a new Bible template starts from. Their text boxes are named Bible and Reference.
enum BibleTemplates {
    static let gallery = PresentationThemeGallery(id: "gallery-bible", name: "Bible")
    static let designs = ["full_screen", "lower_third"]

    static func title(_ design: String) -> String { design == "lower_third" ? "Bible lower third" : "Bible full screen" }

    static func theme(_ design: String) -> PresentationTheme {
        var verse = SlideObject(id: "bible-verse", text: "Verse", x: 0.5, y: 0.44, fontSize: 76, width: 0.84, height: 0.62,
                                alignment: .center, weight: .semibold)
        var reference = SlideObject(id: "bible-reference", text: "Reference", x: 0.5, y: 0.85, fontSize: 44, width: 0.84, height: 0.09,
                                    alignment: .center, weight: .medium)
        verse.name = "Bible"
        reference.name = "Reference"
        var elements = [verse, reference]
        if design == "lower_third" {
            elements[0].y = 0.81; elements[0].height = 0.19; elements[0].width = 0.9; elements[0].fontSize = 50; elements[0].alignment = .left
            elements[1].y = 0.935; elements[1].height = 0.055; elements[1].width = 0.9; elements[1].fontSize = 32; elements[1].alignment = .left
            elements.append(SlideObject(id: "bible-band", text: "", x: 0.5, y: 0.84, z: -1, color: "#10151B", kind: .rectangle,
                                        width: 1, height: 0.32, opacity: 0.84))
        }
        for index in elements.indices where elements[index].elementKind == .text {
            var style = elements[index].styling
            style.set("scaling", .text(TextScaling.textDown.rawValue))
            elements[index].style = style
        }
        return PresentationTheme(id: "bible-" + design.replacingOccurrences(of: "_", with: "-"), name: title(design), elements: elements)
    }
}

extension StudioSession {
    /// The template Bible slides use now. A template that was deleted goes back to the one that comes with Screens.
    var bibleTemplate: PresentationTheme {
        showSetup.bible.themeID.flatMap { id in availablePresentationThemes.first { $0.id == id } } ?? BibleTemplates.theme("full_screen")
    }

    var bibleRecord: JSONRecord {
        let setup = showSetup.bible, theme = bibleTemplate
        var record: JSONRecord = [
            "translation": setup.translation, "template_name": theme.name,
            "boxes": BibleSetup.boxes(in: theme).map { ["element_id": $0.id, "name": $0.name] },
            "reference": setup.reference.rawValue, "show_translation": setup.showsTranslation,
            "verse_numbers": setup.showsVerseNumbers, "break_on_verse": setup.breaksOnVerse
        ]
        // Left out while the design that comes with Screens is used.
        if availablePresentationThemes.contains(where: { $0.id == theme.id && $0.id == setup.themeID }) { record["theme_id"] = theme.id }
        record["verse_box"] = setup.verseBox(in: theme)
        record["reference_box"] = setup.referenceBox(in: theme)
        return record
    }
}

extension ShowCommands {
    static let bibleResult = CommandField.structure([
        CommandField("translation", "string", "The Bible in use, a bible_id from get_bibles. Until it is downloaded, the first Bible on this Mac is read."),
        CommandField("theme_id", "string", "The template, from list_presentation_themes. Left out while the design that comes with Screens is used.", required: false),
        CommandField("template_name", "string", "The template's name."),
        CommandField("boxes", "array", "The template's text boxes, with element_id and name.", items: ["type": "object"]),
        CommandField("verse_box", "string", "The box the verse goes in.", required: false),
        CommandField("reference_box", "string", "The box the reference goes in, or with_verse when it is written under the words.", required: false),
        CommandField("reference", "string", "What the reference names and where it shows."),
        CommandField("show_translation", "boolean", "The translation is written after the reference."),
        CommandField("verse_numbers", "boolean", "Verse numbers are written before each verse."),
        CommandField("break_on_verse", "boolean", "Each verse starts a new slide.")
    ])

    static let bibleCommands: [CommandDefinition] = [
        CommandDefinition("get_bible_setup", "Read how Bible slides are made: the translation, the template, which of its text boxes take the verse and the reference, and how verses are divided into slides.",
                          [], result: bibleResult, readOnly: true) { state, _ in state.session.bibleRecord },
        CommandDefinition("set_bible_setup", "Change how Bible slides are made, as the options on the Bible page do. Name a template's text boxes in the theme editor (edit_theme_element object_name), such as Bible and Reference, and they are picked by name; verse_box and reference_box choose them by hand. What is live stays as it is until the next slide.", [
            CommandField("translation", "string", "The Bible to use, a bible_id from get_bibles downloaded to this Mac.", required: false),
            CommandField("theme_id", "string", "Template from list_presentation_themes, or empty for the design that comes with Screens.", required: false),
            CommandField("verse_box", "string", "Text box for the verse, from get_bible_setup boxes. Empty picks it by name.", required: false),
            CommandField("reference_box", "string", "Text box for the reference, with_verse to write it under the words, or empty to pick it by name.", required: false),
            CommandField("reference", "string", "What the reference names and where it shows.", required: false, choices: BibleSetup.ReferenceStyle.allCases.map(\.rawValue)),
            CommandField("show_translation", "boolean", "Write the translation after the reference.", required: false),
            CommandField("verse_numbers", "boolean", "Write verse numbers before each verse.", required: false),
            CommandField("break_on_verse", "boolean", "Start a new slide for each verse. Off fits as many verses on a slide as there is room for.", required: false)
        ], result: bibleResult, draftEdit: true) { state, args in
            var setup = state.session.showSetup.bible
            if let translation = args.optionalString("translation") {
                guard translation.range(of: #"^[A-Za-z0-9._-]{1,200}$"#, options: .regularExpression) != nil else { throw StudioError("Choose a Bible from get_bibles.") }
                setup.translation = translation
            }
            if let id = args.optionalString("theme_id") {
                if !id.isEmpty { _ = try state.session.presentationTheme(id) }
                if setup.themeID ?? "" != id { setup.verseBoxID = nil; setup.referenceBoxID = nil }
                setup.themeID = id.isEmpty ? nil : id
            }
            let theme = setup.themeID.flatMap { id in state.session.availablePresentationThemes.first { $0.id == id } } ?? BibleTemplates.theme("full_screen")
            let boxes = Set(BibleSetup.boxes(in: theme).map(\.id))
            if let box = args.optionalString("verse_box") {
                guard box.isEmpty || boxes.contains(box) else { throw StudioError("Choose a text box of the template for the verse.") }
                setup.verseBoxID = box.isEmpty ? nil : box
                if setup.referenceBoxID == setup.verseBoxID { setup.referenceBoxID = nil }
            }
            if let box = args.optionalString("reference_box") {
                guard box.isEmpty || box == BibleSetup.withVerse || boxes.contains(box) else { throw StudioError("Choose a text box of the template for the reference.") }
                guard box.isEmpty || box != setup.verseBox(in: theme) else { throw StudioError("The verse is in that box. Choose another, or With verse.") }
                setup.referenceBoxID = box.isEmpty ? nil : box
            }
            if let style = args.optionalString("reference").flatMap(BibleSetup.ReferenceStyle.init(rawValue:)) { setup.reference = style }
            if let on = args.optionalFlag("show_translation") { setup.showsTranslation = on }
            if let on = args.optionalFlag("verse_numbers") { setup.showsVerseNumbers = on }
            if let on = args.optionalFlag("break_on_verse") { setup.breaksOnVerse = on }
            state.session.showSetup.bible = setup
            return state.session.bibleRecord
        },
        CommandDefinition("create_bible_template", "Make a Bible template in the Bible gallery, with text boxes named Bible and Reference, and use it for Bible slides. Change it like any layout in the theme editor.", [
            CommandField("design", "string", "What it starts from.", choices: BibleTemplates.designs),
            CommandField("name", "string", "Its name. Defaults to the design's name, numbered when it is taken.", required: false)
        ], result: CommandField.structure([CommandField("theme_id", "string", "The new template."), CommandField("name", "string", "Its name.")]), draftEdit: true) { state, args in
            var theme = BibleTemplates.theme(args.string("design"))
            let base = args.optionalString("name")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let wanted = base.isEmpty ? theme.name : base
            let names = Set(state.session.availablePresentationThemes.map { $0.name.lowercased() })
            var number = 1
            theme.name = wanted
            while names.contains(theme.name.lowercased()) { number += 1; theme.name = "\(wanted) \(number)" }
            theme.id = UUID().uuidString
            theme.galleryID = BibleTemplates.gallery.id
            for index in theme.elements.indices { theme.elements[index].id = UUID().uuidString }
            state.session.ensureGallery(BibleTemplates.gallery)
            try state.session.storePresentationTheme(theme)
            state.session.selectThemeLayout(theme)
            state.session.showSetup.bible.themeID = theme.id
            state.session.showSetup.bible.verseBoxID = nil
            state.session.showSetup.bible.referenceBoxID = nil
            return ["theme_id": theme.id, "name": theme.name]
        },
        CommandDefinition("add_bible_slides", "Add Bible slides that are already made to the service, as a new presentation or at the end of one. To add a passage by its reference use add_scripture_passage.", [
            CommandField("item", "object", "A presentation holding the slides."),
            CommandField("item_id", "string", "Add the slides to this presentation instead of making a new one.", required: false)
        ], result: CommandField.structure([CommandField("item_id", "string", "The presentation."), CommandField("slide_id", "string", "First slide added."),
                                           CommandField("slide_count", "integer", "Number of added slides.")]), draftEdit: true) { state, args in
            var item = try StudioJSON.decode(ServiceItem.self, from: args.raw["item"] as? JSONRecord ?? [:])
            guard !item.slides.isEmpty else { throw StudioError("Choose a passage first.") }
            // Slides in the service get their own IDs, so a passage can be added twice.
            for s in item.slides.indices {
                let ids = Dictionary(uniqueKeysWithValues: item.slides[s].objects.map { ($0.id, UUID().uuidString) })
                item.slides[s].id = UUID().uuidString
                for o in item.slides[s].objects.indices {
                    item.slides[s].objects[o].id = ids[item.slides[s].objects[o].id]!
                    item.slides[s].objects[o].remapVisibilityReferences(using: ids)
                    try StudioValidation.object(item.slides[s].objects[o])
                }
            }
            item.id = UUID().uuidString
            let used = item.usedMediaIDs, known = Set(state.session.service.media.map(\.id))
            state.session.service.media += state.session.bibleTemplate.media.filter { used.contains($0.id) && !known.contains($0.id) }
            let first = item.slides[0].id
            if let id = args.optionalString("item_id"), !id.isEmpty {
                let index = try state.session.itemIndex(id)
                state.session.service.items[index].slides += item.slides
                item.id = id
            } else {
                try StudioValidation.name(item.title, "Title")
                try StudioValidation.name(item.section, "Section")
                state.session.appendPresentation(item)
            }
            state.session.selectedItemID = item.id
            state.session.selectedSlideID = first
            return ["item_id": item.id, "slide_id": first, "slide_count": item.slides.count]
        },
        CommandDefinition("show_bible_slide", "Show a verse on displays without adding it to the service, made with the Bible template. To look a passage up by its reference use show_scripture.", [
            CommandField("slide", "object", "The slide, as get_scripture_browser makes it."),
            CommandField("title", "string", "The passage, shown to the operator."),
            CommandField("output_id", "string", "One display. Leave out for every display following the service.", required: false)
        ], result: CommandField.structure([CommandField("output_ids", "array", "Displays showing it.", items: ["type": "string"])])) { state, args in
            let slide = try StudioJSON.decode(StudioSlide.self, from: args.raw["slide"] as? JSONRecord ?? [:])
            for object in slide.objects { try StudioValidation.object(object) }
            let indices = try args.optionalString("output_id").map { [try state.session.outputIndex($0)] } ?? state.session.followingOutputIndices()
            let item = ServiceItem(id: "scripture", title: args.string("title"), section: "Word", kind: .scripture, slides: [slide])
            var cue = state.session.snapshot(item: item, slide: slide, backgroundOnly: false)
            // The template brings its own pictures, which the service may not have.
            let library = state.session.bibleTemplate.media
            let needed = Set(slide.objects.flatMap(\.referencedMediaIDs))
            let known = cue.objectMedia ?? []
            let pictures = known + library.filter { asset in needed.contains(asset.id) && !known.contains { $0.id == asset.id } }
            cue.objectMedia = pictures.isEmpty ? nil : pictures
            cue.backgroundMedia = cue.backgroundMedia ?? library.first { $0.id == slide.backgroundMediaID }
            // Every verse can start the template's background, so one already playing is left to play on.
            var next = cue
            next.slide.backgroundMediaID = nil
            next.slide.triggersTheme = false
            next.backgroundMedia = nil
            for index in indices {
                let playing = state.session.outputs[index].visibleMedia?.slide
                let plays = slide.hasAssignedMedia && playing?.id.hasPrefix("scripture|") == true
                    && playing?.backgroundMediaID == slide.backgroundMediaID && playing?.theme == slide.theme
                state.session.outputs[index].take(plays ? next : cue)
            }
            return ["output_ids": indices.map { state.session.outputs[$0].id }]
        }
    ]
}
