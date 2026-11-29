import Foundation

@main
struct VerifyScripture {
    @MainActor
    static func main() throws {
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let text = try ScriptureText(url: url)
        let john = try text.passage("Jn 3:16–18")
        precondition(john.reference == "John 3:16–18" && john.verses.count == 3)
        precondition(john.verses[0].text == "For God so loved the world, that he gave his only born Son, that whoever believes in him should not perish, but have eternal life.")
        let mixed = try text.passage("1 John 1:10-2:2")
        precondition(mixed.verses.map(\.reference) == ["1 John 1:10", "1 John 2:1", "1 John 2:2"])
        let psalm = try text.passage("Psalm 119")
        precondition(psalm.verses.count == 176)
        let last = try text.passage("Rev 22:21")
        precondition(last.verses[0].text == "The grace of the Lord Jesus Christ be with all the saints. Amen.")
        let omitted = try text.passage("Acts 8:37")
        precondition(omitted.verses.count == 1 && omitted.verses[0].text.isEmpty)
        for bad in ["John 0", "John 3:15-999", "John 3:18-16", "John 3:999-4:2", "The Universe 1:1"] {
            do { _ = try text.passage(bad); fatalError("Accepted invalid reference: \(bad)") } catch is StudioError {}
        }
        let store = StudioStore(storageURL: nil)
        ScriptureLibrary.registerCommands(in: store, databaseURL: url)
        ScriptureLibrary.registerCommands(in: store, databaseURL: url)
        precondition(store.tools.filter { $0["name"] as? String == "add_scripture_passage" }.count == 1)
        let results = try store.perform("search_scripture", ["query": "FOR GOD SO LOVED THE WORLD"])
        precondition((results["verses"] as? [[String: Any]])?.first?["reference"] as? String == "John 3:16")
        let firstPage = try text.search("shepherd", limit: 1, offset: 0)
        let nextPage = try text.search("shepherd", limit: 1, offset: 1)
        precondition(firstPage.more && firstPage.verses.first?.reference != nextPage.verses.first?.reference)
        let originalService = store.service
        let outputs = store.outputs
        let added = try store.perform("add_scripture_passage", ["reference": "John 3:16-18", "section": "Sermon"])
        precondition(added["slide_count"] as? Int == 3 && store.selectedItem?.section == "Sermon")
        precondition(store.selectedItem?.slides[0].objects[0].text == john.verses[0].text)
        precondition(store.selectedItem?.slides[0].objects[1].text == "John 3:16 · WEBP")
        precondition(store.outputs == outputs)
        try store.perform("undo")
        precondition(store.service == originalService)
        do {
            try store.perform("add_scripture_passage", ["reference": "Acts 8:37"])
            fatalError("Created an empty verse slide.")
        } catch is StudioError {}
        print("Passed offline Bible search, pagination, canonical ranges, empty publisher verses, draft insertion and undo.")
    }
}
