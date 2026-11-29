import Foundation

enum ScriptureLibrary {
    private static let entrySchema = CommandField.structure([
        CommandField("reference", "string", "Canonical verse reference."),
        CommandField("text", "string", "Published text. An empty string marks a verse number with no text in this edition.")
    ])
    private static let referenceField = CommandField("reference", "string", "Book and chapter, verse or verse range, e.g. John 3:16–18.")
    private static let translation = CommandField("translation", "string", "Published translation and edition.")
    private static let verses = CommandField("verses", "array", "Verses in canonical order.", items: entrySchema)

    @MainActor
    static func registerCommands(in store: StudioStore, databaseURL: URL? = nil) {
        guard !store.tools.contains(where: { $0["name"] as? String == "get_scripture_passage" }) else { return }
        let database = Result<ScriptureText, Error> {
            guard let url = databaseURL ?? Bundle.main.url(forResource: "WorldEnglishBible", withExtension: "sqlite") else {
                throw StudioError("The offline Bible is missing from this copy of Screens.")
            }
            return try ScriptureText(url: url)
        }
        store.registerNativeTool(name: "get_scripture_passage",
            description: "Read a chapter, verse or range from the offline World English Bible Protestant Edition. Does not edit the service.",
            inputs: CommandField.structure([referenceField]),
            outputSchema: CommandField.structure([referenceField, translation, verses]), readOnly: true) { args in
                let passage = try database.get().passage(CommandValues(raw: args).string("reference"))
                return ["reference": passage.reference, "translation": ScriptureText.translation,
                        "verses": try passage.verses.map(StudioJSON.dictionary)]
            }
        store.registerNativeTool(name: "search_scripture",
            description: "Find verses containing a word or exact phrase in the offline Bible. Results are in biblical order and do not edit or display anything.",
            inputs: CommandField.structure([
                CommandField("query", "string", "Word or phrase in the verse text."),
                CommandField("limit", "integer", "Page size. Defaults to 25.", required: false, min: 1, max: 100),
                CommandField("offset", "integer", "Number of previous matches to skip. Defaults to zero.", required: false, min: 0)
            ]), outputSchema: CommandField.structure([translation, verses, CommandField("has_more", "boolean", "More matching verses follow this page.")]), readOnly: true) { args in
                let values = CommandValues(raw: args)
                let found = try database.get().search(values.string("query"), limit: values.integer("limit", default: 25),
                                                      offset: values.integer("offset", default: 0))
                return ["translation": ScriptureText.translation, "verses": try found.verses.map(StudioJSON.dictionary), "has_more": found.more]
            }
        store.registerNativeTool(name: "add_scripture_passage",
            description: "Create a draft presentation with one slide per nonempty verse and a visible reference on each. This is one undoable edit and leaves live outputs unchanged.",
            inputs: CommandField.structure([referenceField, CommandField("section", "string", "Service section that will receive the presentation. Defaults to Word.", required: false)]),
            outputSchema: CommandField.structure([CommandField("item_id", "string", "New presentation ID."),
                CommandField("slide_id", "string", "First slide ID."), CommandField("slide_count", "integer", "Number of added slides.")])) { [weak store] args in
                guard let store else { throw StudioError("The service is unavailable.") }
                let values = CommandValues(raw: args)
                let passage = try database.get().passage(values.string("reference"))
                let slides = passage.verses.filter { !$0.text.isEmpty }.map { verse in
                    var text = TextObject(text: verse.text)
                    text.y = 0.46
                    text.fontSize = verse.text.count > 290 ? 58 : 72
                    var citation = TextObject(text: "\(verse.reference) · WEBP")
                    citation.y = 0.84
                    citation.fontSize = 36
                    return StudioSlide(label: verse.reference, theme: .ink, objects: [text, citation], triggersTheme: false)
                }
                guard let first = slides.first else { throw StudioError("This edition has no published text at that verse number.") }
                let item = ServiceItem(title: passage.reference, section: values.string("section", default: "Word"), kind: .scripture, slides: slides)
                try store.perform("add_presentation", ["item": try StudioJSON.dictionary(item)])
                return ["item_id": item.id, "slide_id": first.id, "slide_count": slides.count]
            }
    }
}
