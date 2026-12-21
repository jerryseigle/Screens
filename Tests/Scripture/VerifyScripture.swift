import CryptoKit
import Foundation
@testable import Screens

/// Run with a Bible file in Screens' format, the King James Version as it goes to Screens Cloud (kjv.json).
@main
struct VerifyScripture {
    static func check(_ passed: @autoclosure () throws -> Bool, line: Int = #line) throws {
        if try !passed() { fatalError("Failed at line \(line)") }
    }

    @MainActor
    static func main() throws {
        let file = try JSONDecoder().decode(BibleFileContents.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        let king = try Bibles.text(Bibles.openForChecks(file))
        try check(king.passage("Jn 3:16–18").verses.count == 3)
        try check(king.passage("John 3:16").verses[0].text == "For God so loved the world, that he gave his only begotten Son, that whosoever believeth in him should not perish, but have everlasting life.")
        try check(king.passage("Ps 23").verses.map(\.text).first == "The LORD is my shepherd; I shall not want.")
        for text in [king] {
            let john = try text.passage("John 3 16 18")
            precondition(john.reference == "John 3:16–18" && john.verses.count == 3)
            try check(text.passage("1 John 1:10-2:2").verses.map(\.reference) == ["1 John 1:10", "1 John 2:1", "1 John 2:2"])
            try check(text.passage("Psalm 119").verses.count == 176 && text.passage("Psalms 119:1").reference == "Psalm 119:1")
            try check(text.passage("Jude 3").reference == "Jude 1:3" && text.passage("Phil 4:13").reference == "Philippians 4:13")
            for bad in ["John 0", "John 3:15-999", "John 3:18-16", "John 3:999-4:2", "The Universe 1:1"] {
                do { _ = try text.passage(bad); fatalError("Accepted invalid reference: \(bad)") } catch is StudioError {}
            }
            // Next and Previous cross chapters and books, and stop at the ends of the Bible.
            func beside(_ reference: String, _ forward: Bool) throws -> String? {
                try text.verse(beside: text.locate(reference), forward: forward).map { try text.passage($0).reference }
            }
            try check(beside("John 3:16-18", true) == "John 3:19" && beside("John 3:16-18", false) == "John 3:15")
            try check(beside("John 3:36", true) == "John 4:1" && beside("John 4:1", false) == "John 3:36")
            try check(beside("Malachi 4:6", true) == "Matthew 1:1" && beside("Matthew 1", false) == "Malachi 4:6")
            try check(beside("Rev 22:21", true) == nil && beside("Genesis 1:1", false) == nil)
        }
        try check(!king.passage("Acts 8:37").verses[0].text.isEmpty)

        let store = StudioStore(storageURL: nil)
        ScriptureLibrary.registerCommands(in: store)
        ScriptureLibrary.registerCommands(in: store)
        ScriptureBrowser.shared.register(in: store)
        precondition(store.tools.filter { $0["name"] as? String == "add_scripture_passage" }.count == 1)
        let found = try store.perform("search_scripture", ["query": "FOR GOD SO LOVED THE WORLD"])
        precondition((found["verses"] as? [JSONRecord])?.first?["reference"] as? String == "John 3:16" && found["translation"] as? String == "King James Version")
        try check(((store.perform("list_bible_books"))["books"] as? [JSONRecord])?.count == 66)

        // Adding a passage uses the template, leaves the displays alone, and is one undo step.
        let originalService = store.service, outputs = store.outputs
        let added = try store.perform("add_scripture_passage", ["reference": "John 3:16-18", "section": "Sermon"])
        precondition(added["slide_count"] as? Int == 3 && store.selectedItem?.section == "Sermon" && store.selectedItem?.kind == .scripture)
        let first = store.selectedItem!.slides[0]
        precondition(first.objects[0].name == "Bible" && first.objects[1].name == "Reference" && first.objects[1].text == "John 3:16 KJV")
        precondition(store.outputs == outputs)
        try store.perform("undo")
        precondition(store.service == originalService)

        // A verse goes live without joining the service, and the service keeps its place.
        func live() -> StudioSlide? { store.outputs.first { $0.displayLook.followsService }?.visibleForeground?.slide }
        _ = try store.perform("take_service_slide", ["slide_id": store.service.items[0].slides[0].id])
        let place = store.session.currentServicePlaybackSlideID
        let shown = try store.perform("show_scripture", ["reference": "John 3:16-18", "index": 1])
        precondition(shown["label"] as? String == "John 3:17" && live()?.objects[1].text == "John 3:17 KJV")
        precondition(store.service == originalService && store.session.currentServicePlaybackSlideID == place)
        try store.perform("step_scripture", ["action": "next"])
        precondition(live()?.label == "John 3:18")
        try store.perform("step_scripture", ["action": "next"])
        precondition(live()?.label == "John 3:19" && ScriptureBrowser.shared.state.reference == "John 3:19")
        try store.perform("step_scripture", ["action": "previous"])
        precondition(live()?.label == "John 3:18")

        // The page holds the whole chapter, with the passage marked. Any slide of it can be shown and becomes the passage.
        let browser = ScriptureBrowser.shared
        try store.perform("set_scripture_browser", ["action": "preview", "reference": "John 3:16-18"])
        precondition(browser.slides(in: store).map(\.label) == (1...36).map { "John 3:\($0)" } && browser.chapter(in: store).chosen == 15..<18)
        precondition(live()?.label == "John 3:18")
        let page = try store.perform("get_scripture_browser")["slides"] as! [JSONRecord]
        precondition(page.filter { $0["chosen"] as? Bool == true }.count == 3 && page[17]["live"] as? Bool == true)
        try store.perform("show_scripture", ["slide_id": page[2]["slide_id"]!])
        precondition(live()?.label == "John 3:3" && browser.state.reference == "John 3:3" && live()?.id == page[2]["slide_id"] as? String)
        do { try store.perform("show_scripture", ["slide_id": "scripture|kjv|Genesis 1:1|0"]); fatalError("Showed a verse that isn't on the page.") } catch is StudioError {}
        // A passage chosen by name comes before whatever verse is live, and the end of a chapter goes on to the next.
        try store.perform("set_scripture_browser", ["action": "preview", "reference": "John 3:36"])
        try store.perform("step_scripture", ["action": "next"])
        precondition(live()?.label == "John 3:36")
        try store.perform("step_scripture", ["action": "next"])
        precondition(live()?.label == "John 4:1" && browser.slides(in: store).count == 54)
        try store.perform("step_scripture", ["action": "previous"])
        precondition(live()?.label == "John 3:36" && browser.chapter(in: store).chosen == 35..<36)
        try store.perform("set_scripture_browser", ["action": "preview", "reference": "John 3:36-4:2"])
        precondition(browser.slides(in: store).count == 90 && browser.chapter(in: store).chosen == 35..<38)
        // The Book pop-up: a book, a chapter, then the first and last verse preview the passage and close it.
        var picked = try store.perform("set_bible_book_picker", ["visible": true])
        precondition(picked["step"] as? String == "chapters" && picked["book_number"] as? Int == 43)
        picked = try store.perform("set_bible_book_picker", ["step": "books"])
        picked = try store.perform("set_bible_book_picker", ["book_number": 65])
        precondition(picked["step"] as? String == "verses" && picked["chapter"] as? Int == 1)
        picked = try store.perform("set_bible_book_picker", ["book_number": 19])
        picked = try store.perform("set_bible_book_picker", ["chapter": 23])
        picked = try store.perform("set_bible_book_picker", ["verse": 4])
        precondition(picked["first_verse"] as? Int == 4)
        picked = try store.perform("set_bible_book_picker", ["verse": 2])
        precondition(picked["visible"] as? Bool == false && browser.picker == nil && browser.state.reference == "Psalm 23:2–4")
        try store.perform("set_bible_book_picker", ["visible": true])
        try store.perform("set_bible_book_picker", ["whole_chapter": true])
        precondition(browser.state.reference == "Psalm 23" && browser.picker == nil)
        try store.perform("show_bible_choices", ["visible": true])
        precondition(browser.biblesOpen)
        try store.perform("show_bible_choices", ["visible": false])
        // Word search results stay to go back to.
        try store.perform("set_scripture_browser", ["mode": "words", "query": "shepherd", "action": "search"])
        precondition(browser.state.showsMatches)
        try store.perform("set_scripture_browser", ["action": "preview", "reference": browser.state.matches[0].reference])
        precondition(!browser.state.showsMatches && browser.state.matches.count == 25)
        try store.perform("set_scripture_browser", ["action": "back_to_matches"])
        precondition(browser.state.showsMatches)

        // The template and which of its boxes take the verse and the reference.
        let made = try store.perform("create_bible_template", ["design": "lower_third"])
        var setup = try store.perform("get_bible_setup")
        precondition(setup["theme_id"] as? String == made["theme_id"] as? String)
        let boxes = setup["boxes"] as! [JSONRecord]
        precondition(boxes.map { $0["name"] as? String } == ["Bible", "Reference"])
        precondition(setup["verse_box"] as? String == boxes[0]["element_id"] as? String && setup["reference_box"] as? String == boxes[1]["element_id"] as? String)
        // Any verse can start the template's background, and it plays on while verses change.
        try store.perform("update_presentation_theme", ["theme_id": made["theme_id"]!, "media_action": "theme:ocean"])
        func background() -> LiveCue? { store.outputs.first { $0.displayLook.followsService }?.visibleMedia }
        try store.perform("show_scripture", ["reference": "John 3:20"])
        let started = background()
        precondition(started?.slide.theme == .ocean)
        try store.perform("step_scripture", ["action": "next"])
        precondition(live()?.label == "John 3:21" && background()?.takeID == started?.takeID)
        try store.perform("update_presentation_theme", ["theme_id": made["theme_id"]!, "media_action": ""])
        // Swapping the boxes by hand.
        try store.perform("set_bible_setup", ["verse_box": boxes[1]["element_id"]!])
        setup = try store.perform("set_bible_setup", ["reference_box": boxes[0]["element_id"]!])
        precondition(setup["verse_box"] as? String == boxes[1]["element_id"] as? String)
        try store.perform("set_bible_setup", ["verse_box": boxes[0]["element_id"]!, "reference_box": "with_verse"])
        try store.perform("show_scripture", ["reference": "Psalm 23:1"])
        precondition(live()?.objects[0].text == "The LORD is my shepherd; I shall not want.\nPsalm 23:1 KJV" && live()?.objects.filter { $0.elementKind == .text }.count == 1)
        do { try store.perform("set_bible_setup", ["reference_box": boxes[0]["element_id"]!]); fatalError("One box took both.") } catch is StudioError {}

        // A long verse in a small box goes on to another slide; short ones share a slide when asked to.
        try store.perform("show_scripture", ["reference": "Esther 8:9"])
        let pieces = ScriptureBrowser.shared.chosenSlides(in: store)
        precondition(pieces.count > 1 && Set(pieces.map(\.id)).count == pieces.count)
        // Every piece of a long verse plays in turn before the next verse.
        for piece in pieces.dropFirst() { try store.perform("step_scripture", ["action": "next"]); precondition(live()?.id == piece.id) }
        try store.perform("step_scripture", ["action": "next"])
        precondition(live()?.label == "Esther 8:10")
        try store.perform("set_bible_setup", ["theme_id": "", "break_on_verse": false, "verse_numbers": true])
        try store.perform("show_scripture", ["reference": "Psalm 117"])
        let together = ScriptureBrowser.shared.slides(in: store)
        precondition(together.count == 1 && together[0].label == "Psalm 117:1–2" && together[0].objects[0].text.hasPrefix("1 O praise"))
        try store.perform("set_bible_setup", ["reference": "none", "break_on_verse": true, "verse_numbers": false])
        let plain = try store.perform("get_scripture_browser")
        precondition(((plain["preview"] as? [JSONRecord])?.first?["text"] as? String)?.hasPrefix("O praise the LORD, all ye nations") == true)
        precondition(ScriptureBrowser.shared.slides(in: store)[0].objects.count == 1)
        // A downloaded Bible: sealed as Screens Cloud sends it, opened only in memory, with fewer than 66 books.
        let json = #"{"format":1,"id":"tiny","name":"Tiny","books":[{"code":"JHN","name":"John","chapters":[["In the beginning was the Word.","He was with God."],["","On the third day."]]}]}"#
        let key = SymmetricKey(size: .bits256)
        let squeezed = try (Data(json.utf8) as NSData).compressed(using: .zlib) as Data
        let sealed = try AES.GCM.seal(squeezed, using: key).combined!
        let opened = try JSONDecoder().decode(BibleFileContents.self, from: BibleLibrary.unseal(sealed, key: key.withUnsafeBytes { Data($0) }))
        let tiny = try ScriptureText(file: opened)
        precondition(tiny.books.count == 1 && tiny.books[0].verseCounts == [2, 2])
        try check(tiny.passage("John 1:2").verses[0].text == "He was with God." && tiny.passage("John 2:1").verses[0].text.isEmpty)
        try check(tiny.search("third", limit: 5, offset: 0).verses.first?.reference == "John 2:2")
        do { _ = try BibleLibrary.unseal(sealed, key: Data(count: 32)); fatalError("Opened with the wrong key.") } catch is StudioError {}

        print("Passed the King James Version from its file, a downloaded Bible, references, next and previous verse, templates and their boxes, live verses, dividing, adding and undo.")
    }
}
