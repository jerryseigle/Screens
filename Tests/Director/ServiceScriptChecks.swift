import Foundation
@testable import Screens

/// Checks what an AI with room for the whole service is told and how its answer is read, and what a prayer does when there
/// is no prayer to go to, through Director itself with made-up services. No AI is asked, and no sound is played or heard.
/// Run with Scripts/check-director.sh.
@main @MainActor struct ServiceScriptChecks {
    static var failed = 0
    static func check(_ isRight: Bool, _ what: String) { print(isRight ? "ok   " : "WRONG", what); if !isRight { failed += 1 } }

    static func item(_ id: String, _ title: String, _ kind: ItemKind, _ slides: [String]) -> ServiceItem {
        ServiceItem(id: id, title: title, section: "Service", kind: kind, slides: slides.enumerated().map { StudioSlide(id: "\(id)-\($0.offset + 1)", label: "Slide", theme: .ink, objects: [SlideObject(text: $0.element)]) })
    }
    static let news = item("news", "Announcements", .announcement, ["Youth night Wednesday at seven", "Men's breakfast Saturday"])
    static let welcome = item("hello", "Welcome", .announcement, ["Find a seat", "Welcome to church"])
    static let song = item("song", "Morning Breaks", .song, ["Morning breaks upon the quiet hill\nEvery shadow learns to be still", "You have carried me this far\nSteady as the evening star"])
    static let prayer = item("prayer", "Prayer", .announcement, ["Prayer"])
    static let sermon = item("sermon", "Walking on Water", .message, ["Walking on Water", "1. Jesus sends us into the storm", "2. Keep your eyes on Jesus"])

    static func main() async throws {
        guard CommandLine.arguments.contains("--screens-ui-test") else { throw StudioError("Run this check with its script.") }
        script()
        answers()
        agreeing()
        purposes()
        try await overAnnouncements()
        exit(failed == 0 ? 0 : 1)
    }

    static func script() {
        var items = [news, welcome, song, prayer, sermon]
        items[4].slides[1].disabled = true
        let script = ServiceScript(items), text = script.text()
        check(items.flatMap(\.slides).filter { !$0.isDisabled }.allSatisfy { text.contains($0.text.replacingOccurrences(of: "\n", with: " ")) } && items.allSatisfy { text.contains($0.title) }, "every part and the words of every slide are in it")
        check(!text.contains("sends us into the storm") && script.slide("E2") == nil && script.name(of: "sermon-3") == "E3", "a disabled slide isn't, and the others keep their numbers")
        check(script.slide("C2")?.slide.id == "song-2" && script.slide("d")?.slide.id == "prayer-1" && script.slide("Z") == nil && script.slide("C9") == nil, "slides are found by name, and ones that aren't there are not")
        check((0..<800).allSatisfy { n in !(0..<n).suffix(30).contains { ServiceScript.letter($0) == ServiceScript.letter(n) } } && ServiceScript.letter(25) == "Z" && ServiceScript.letter(26) == "AA", "every part has a letter of its own, however many there are")
        var pictures = SlidePictures()
        pictures.readings = ["photo": .init(words: "", shows: "people eating together")]
        var picnic = item("picnic", "Picnic", .announcement, [""])
        picnic.slides[0].backgroundMediaID = "photo"
        check(ServiceScript([picnic], pictures: pictures).text().contains("people eating together"), "what a picture shows is in it")
        let long = ServiceScript((0..<60).map { item("i\($0)", "Part \($0)", .message, Array(repeating: String(repeating: "word ", count: 80), count: 12)) })
        check(long.text(fitting: 20_000).count <= 20_000 && long.text(fitting: 20_000).contains("Part 59"), "a very long service is cut to fit, with every part still there")
        let asked = script.question(.init(up: "song-1", shown: ["news-1", "song-1"], before: "good morning", said: "lift your hands"))
        check(asked.contains("C1") && asked.contains("C2") && asked.contains("A, C") && asked.hasSuffix("JUST HEARD: lift your hands"), "it is told what is up, what is next, what has been and what was heard")
    }

    static func answers() {
        func order(_ reply: String) -> ServiceScript.Order { ServiceScript.order(reply) }
        check(order("praying stay") == .init(doing: .praying, command: .stay), "stay")
        check(order("directing go D2").command == .go("d2") && order("Directing: go to part D2.").command == .go("d2"), "go, however it is written")
        check(!order("announcing go E?").isSure && order("announcing go E").isSure, "a question mark is a guess")
        check(order("directing bible John 3:16-18").command == .bible("john 3:16-18") && order("reading next").command == .next && order("preaching back").command == .back && order("praying clear").command == .clear, "the other commands")
        check([" ", "I'm not sure what you mean.", "go", "talking", "delete everything"].allSatisfy { order($0).command == .stay }, "anything else leaves the screens alone")
    }

    /// What the rules make of an answer.
    static func agreeing() {
        let script = ServiceScript([news, prayer, song, sermon, item("bye", "Dismissal", .message, ["Go in peace"])])
        func order(_ reply: String) -> ServiceScript.Order { ServiceScript.order(reply) }
        check(script.confirms(order("singing go C"), item: "song", slideID: "song-1", isPrayer: false, at: "prayer-1") && !script.confirms(order("singing stay"), item: "song", slideID: "song-1", isPrayer: false, at: "prayer-1")
              && !script.confirms(order("singing go C?"), item: "song", slideID: "song-1", isPrayer: false, at: "prayer-1"), "a song the rules spotted is agreed to only by going there")
        check(script.confirms(order("praying stay"), item: "news", slideID: "news-1", isPrayer: true, at: "news-1"), "and a prayer by hearing one")
        check(script.isBlessing(order("praying go E"), HeardWords.split("may the lord bless you and keep you"), at: "sermon-3"), "a blessing on the way out isn't a prayer")
        check(!script.isBlessing(order("praying go E"), HeardWords.split("lord we thank you and we ask you to go with us"), at: "sermon-3") && !script.isBlessing(order("praying go E"), HeardWords.split("may the lord bless you"), at: "news-1"), "but words to God are, and it is only for what comes next")
        let knowledge = ServiceKnowledge([news, prayer, song, sermon])
        check(!knowledge.isSung(3, in: HeardWords.split("let everything that has breath praise the lord")) && knowledge.isSung(3, in: HeardWords.split("morning breaks upon the quiet hill")) && knowledge.isSung(3, in: HeardWords.split("choir come on and help us")), "praise before a song doesn't begin it, and its words or a call for it do")
    }

    static func purposes() {
        check(ServicePurpose.plain(news) == .news && ServicePurpose.plain(welcome) == .welcome && ServicePurpose.plain(song) == .other && ServicePurpose.plain(item("x", "Giving Time", .message, ["Give online"])) == .other, "a title says what most parts are for")
        check(ServicePurpose.plain(item("x", "Youth Night", .announcement, ["Friday"])) == nil, "and the AI is asked about the rest")
        let found = ServicePurpose.welcome(in: [news, song, welcome], purpose: ServicePurpose.plain)
        check(found?.slide.id == "hello-2", "the slide that says welcome is chosen from a welcome")
        check(ServicePurpose.welcome(in: [news, item("s", "Welcome Holy Spirit", .song, ["Welcome holy spirit"]), prayer, sermon], purpose: ServicePurpose.plain) == nil, "a song that says welcome isn't one")
    }

    /// Jerry's rule: when there is no prayer to go to, what is up stays unless it is an announcement. That gives way to a
    /// welcome, and without one only the slide is cleared.
    static func overAnnouncements() async throws {
        let store = ScreensSession.configured(StudioStore(storageURL: nil)), director = Director.shared
        if !store.hasCommand("get_director") { director.register(in: store) }
        // Chosen and with no key, so the rules work alone and ask on a card.
        _ = try store.perform("set_director_ai", ["service": "gemini"])
        check(DirectorMind.shared.service == nil, "no AI is asked")
        /// Prays over a slide, says yes to the card if there is one, and says what is up and where the service is.
        func praying(_ items: [ServiceItem], at slide: String, follows: String = "service") throws -> (up: String?, place: String?, asked: String?) {
            _ = try store.perform("set_director", ["enabled": false])
            _ = try store.perform("clear_service_layers", ["channels": LiveChannel.allCases.map(\.rawValue)])
            for id in store.service.items.map(\.id) { _ = try store.perform("delete_presentation", ["item_id": id]) }
            for item in items { _ = try store.perform("add_presentation", ["item": StudioJSON.dictionary(item)]) }
            _ = try store.perform("take_service_slide", ["slide_id": slide])
            _ = try store.perform("show_quick_message", ["text": "Nursery 12"])
            _ = try store.perform("set_director", ["enabled": true, "follows": follows])
            director.sync()
            for said in ["father we thank you", "for this day and we", "bless your name lord we come before you", "we ask you to have your way lord"] { _ = try store.perform("give_director_words", ["text": said]) }
            let asked = director.card?.action.title
            if asked != nil { _ = try store.perform("answer_director_card", ["show": true]) }
            check(store.ownOutputs[0].isActive(.message), "the message stays up")
            return (store.ownOutputs[0].visibleForeground?.slide.id, store.session.currentServicePlaybackSlideID, asked)
        }
        var end = try praying([news, song, sermon], at: "news-1")
        check(end.up == nil && end.place == "news-1", "with no prayer and no welcome the slide is cleared, and the service stays where it was \(end)")
        _ = try store.perform("step_service_playback", ["action": "next_slide"])
        check(store.ownOutputs[0].visibleForeground?.slide.id == "news-2", "and Next goes on from there")
        // The same slide isn't asked about twice in a moment.
        try await Task.sleep(for: .seconds(2.6))
        end = try praying([welcome, news, song, sermon], at: "news-1")
        check(end.up == "hello-2" && end.place == "news-1", "with a welcome it goes up, and the service stays where it was \(end)")
        _ = try store.perform("undo_director", [:])
        check(store.ownOutputs[0].visibleForeground?.slide.id == "news-1", "and undo puts the announcement back")
        end = try praying([news, prayer, song], at: "news-1")
        check(end.up == "prayer-1", "a prayer in the service comes before either \(end)")
        // What was sung before the operator put another slide up is over.
        _ = try praying([news, prayer, song], at: "prayer-1")
        _ = try store.perform("give_director_words", ["text": "amen everybody good morning morning breaks upon the quiet hill every shadow"])
        _ = try store.perform("take_service_slide", ["slide_id": "news-1"])
        _ = try store.perform("give_director_words", ["text": "the"])
        _ = try store.perform("give_director_words", ["text": "ladies are meeting"])
        check(store.session.currentServicePlaybackSlideID == "news-1" && director.card == nil, "words from before the operator moved don't move it back \(store.session.currentServicePlaybackSlideID ?? "nothing")")
        end = try praying([news, song, sermon], at: "sermon-1")
        check(end.up == "sermon-1" && end.asked == nil, "anything that isn't an announcement stays up \(end)")
        try await Task.sleep(for: .seconds(2.6))
        end = try praying([news, song, sermon], at: "news-1", follows: "item")
        check(end.up == "news-1" && end.asked == nil, "and when only this item is followed nothing changes \(end)")
    }
}
