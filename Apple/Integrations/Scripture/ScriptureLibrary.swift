import Foundation

/// Commands that read the Bibles that come with Screens and add passages to the service.
enum ScriptureLibrary {
    static let entrySchema = CommandField.structure([
        CommandField("reference", "string", "Canonical verse reference."),
        CommandField("text", "string", "Published text. An empty string marks a verse number with no text in this edition.")
    ])
    static let referenceField = CommandField("reference", "string", "Book and chapter, verse or verse range, e.g. John 3:16–18. Short names and spaces work too, e.g. Matt 5 3 12.")
    private static let translationName = CommandField("translation", "string", "Published translation and edition.")
    private static let translationChoice = CommandField("translation", "string", "The Bible to read. Defaults to the one in use.", required: false,
                                                        choices: BibleTranslation.allCases.map(\.rawValue))
    private static let verses = CommandField("verses", "array", "Verses in canonical order.", items: entrySchema)

    @MainActor
    private static func translation(_ args: JSONRecord, in store: StudioStore?) -> BibleTranslation {
        BibleTranslation(rawValue: args["translation"] as? String ?? store?.showSetup.bible.translation ?? "") ?? .kingJames
    }

    /// A passage as slides made with the Bible template.
    @MainActor
    static func slides(_ passage: ScripturePassage, in store: StudioStore) -> [StudioSlide] {
        BibleSlides.slides(passage, setup: store.showSetup.bible, template: store.session.bibleTemplate,
                           startsMedia: store.session.appliesThemeMediaActions ?? true)
    }

    @MainActor
    static func registerCommands(in store: StudioStore) {
        guard !store.tools.contains(where: { $0["name"] as? String == "get_scripture_passage" }) else { return }
        store.registerNativeTool(name: "get_scripture_passage",
            description: "Read a chapter, verse or range from a Bible that comes with Screens. Does not edit the service.",
            inputs: CommandField.structure([referenceField, translationChoice]),
            outputSchema: CommandField.structure([referenceField, translationName, verses]), readOnly: true) { [weak store] args in
                let translation = translation(args, in: store)
                let passage = try Bibles.text(translation).passage(CommandValues(raw: args).string("reference"))
                return ["reference": passage.reference, "translation": translation.name,
                        "verses": try passage.verses.map(StudioJSON.dictionary)]
            }
        store.registerNativeTool(name: "list_bible_books",
            description: "List the books of the Bible in order, with how many verses each chapter has, for choosing a passage.",
            inputs: CommandField.structure([translationChoice]),
            outputSchema: CommandField.structure([CommandField("translations", "array", "The Bibles that come with Screens, with id, name and abbreviation.", items: ["type": "object"]),
                                                  CommandField("books", "array", "Books with name and verse_counts, first chapter first.", items: ["type": "object"])]), readOnly: true) { [weak store] args in
                let books = try Bibles.text(translation(args, in: store)).books
                return ["translations": BibleTranslation.allCases.map { ["id": $0.rawValue, "name": $0.name, "abbreviation": $0.abbreviation] },
                        "books": books.map { ["name": $0.name, "verse_counts": $0.verseCounts] as JSONRecord }]
            }
        store.registerNativeTool(name: "search_scripture",
            description: "Find verses containing a word or exact phrase in the Bible. Results are in biblical order and do not edit or display anything.",
            inputs: CommandField.structure([
                CommandField("query", "string", "Word or phrase in the verse text."), translationChoice,
                CommandField("limit", "integer", "Page size. Defaults to 25.", required: false, min: 1, max: 100),
                CommandField("offset", "integer", "Number of previous matches to skip. Defaults to zero.", required: false, min: 0)
            ]), outputSchema: CommandField.structure([translationName, verses, CommandField("has_more", "boolean", "More matching verses follow this page.")]), readOnly: true) { [weak store] args in
                let values = CommandValues(raw: args), translation = translation(args, in: store)
                let found = try Bibles.text(translation).search(values.string("query"), limit: values.integer("limit", default: 25),
                                                                offset: values.integer("offset", default: 0))
                return ["translation": translation.name, "verses": try found.verses.map(StudioJSON.dictionary), "has_more": found.more]
            }
        store.registerNativeTool(name: "add_scripture_passage",
            description: "Add a passage to the service as slides made with the Bible template (set_bible_setup): a new presentation in a section, or at the end of the presentation given with item_id. One undoable edit that leaves live outputs unchanged.",
            inputs: CommandField.structure([referenceField,
                CommandField("section", "string", "Service section that will receive a new presentation. Defaults to Word.", required: false),
                CommandField("item_id", "string", "Add the slides to this presentation instead.", required: false)]),
            outputSchema: CommandField.structure([CommandField("item_id", "string", "The presentation."),
                CommandField("slide_id", "string", "First slide added."), CommandField("slide_count", "integer", "Number of added slides.")])) { [weak store] args in
                guard let store else { throw StudioError("The service is unavailable.") }
                let values = CommandValues(raw: args)
                let passage = try Bibles.text(translation([:], in: store)).passage(values.string("reference"))
                let slides = slides(passage, in: store)
                guard !slides.isEmpty else { throw StudioError("There are no words at that verse in this edition, or the template has no text box.") }
                let item = ServiceItem(title: passage.reference, section: values.string("section", default: "Word"), kind: .scripture, slides: slides)
                var call: JSONRecord = ["item": try StudioJSON.dictionary(item)]
                call["item_id"] = args["item_id"]
                return try store.perform("add_bible_slides", call)
            }
    }
}
