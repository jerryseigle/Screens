import Foundation
@testable import Screens

/// Checks Director's rules by feeding them words with times: following a song, hearing references, telling an
/// instruction from talk, cards nobody answers, and finding a verse from its words. No sound is played or heard.
/// Run with Scripts/check-director.sh.
@main
@MainActor
struct DirectorRulesChecks {
    static var failures = 0
    static func check(_ passed: Bool, _ what: String) {
        print(passed ? "ok" : "FAILED", what)
        if !passed { failures += 1 }
    }

    /// Says words one at a time to a brain and collects what it does.
    struct Room {
        var brain = DirectorBrain()
        var transcript = HeardTranscript()
        var now = Date(timeIntervalSince1970: 1_000_000)
        var said: [String] = []
        var otherTranscript = HeardTranscript()
        var otherSaid: [String] = []
        var acts: [DirectorAction] = []

        /// One microphone, unless another is named.
        mutating func say(_ text: String, on voice: Int = 1, every pace: Double = 0.35) {
            if voice != 1 { swap(&transcript, &otherTranscript); swap(&said, &otherSaid) }
            defer { if voice != 1 { swap(&transcript, &otherTranscript); swap(&said, &otherSaid) } }
            for word in HeardWords.split(text) {
                now += pace
                said.append(word)
                transcript.update(tail: said.suffix(40), count: said.count, at: now)
                take(brain.hear(transcript, voice: voice, at: now))
            }
            // The engine repeats itself while nothing new is said.
            for _ in 0..<4 { now += 0.3; transcript.update(tail: said.suffix(40), count: said.count, at: now); take(brain.hear(transcript, voice: voice, at: now)) }
        }

        mutating func wait(_ seconds: Double) { now += seconds; take(brain.tick(at: now)) }

        mutating func take(_ outcomes: [DirectorBrain.Outcome]) {
            for case .act(let action, _) in outcomes {
                acts.append(action)
                if case .slide(let id, let occurrence, _) = action { brain.moved(to: id, occurrence: occurrence) }
            }
        }
        var slides: [String] { acts.compactMap { if case .slide(let id, let occurrence, _) = $0 { occurrence > 1 ? "\(id)#\(occurrence)" : id } else { nil } } }
        var passages: [String] { acts.compactMap { if case .passage(let reference) = $0 { reference.text } else { nil } } }
    }

    /// Made up for this check, with a chorus that comes twice and two verses that open alike.
    static let song: [(String, String)] = [
        ("v1a", "Morning breaks upon the quiet hill\nEvery shadow learns to be still"),
        ("v1b", "You have carried me this far\nSteady as the evening star"),
        ("c1", "So I will lift my hands again\nYour mercy has no end"),
        ("c2", "Forever faithful, forever near\nYou cast away my fear"),
        ("v2a", "Morning breaks upon the restless sea\nStill your voice is calling me"),
        ("v2b", "Through the water, through the flame\nI will trust your holy name"),
        ("b1", "Raise a louder song\nRaise a louder song"),
        ("b2", "Heaven come and fill this place\nLet us see your face")
    ]
    static func finder(_ order: [String]) -> PlaceFinder {
        var times: [String: Int] = [:]
        return PlaceFinder(style: .words, entries: order.map { id in
            times[id, default: 0] += 1
            return .init(slideID: id, occurrence: times[id]!, section: String(id.prefix(id.count > 2 ? 2 : 1)) + "#\(times[id]!)",
                         name: id.hasPrefix("v1") ? "Verse 1" : id.hasPrefix("v2") ? "Verse 2" : id.hasPrefix("c") ? "Chorus" : "Bridge", words: HeardWords.normalized(song.first { $0.0 == id }!.1))
        })
    }
    static let order = ["v1a", "v1b", "c1", "c2", "v2a", "v2b", "c1", "c2", "b1", "b2"]
    static func singing(at id: String, occurrence: Int = 1) -> Room {
        var room = Room()
        room.brain.situation.live = .song
        room.brain.situation.sections = ["Verse 1", "Chorus", "Bridge"]
        room.brain.follow("song") { finder(order) }
        room.brain.moved(to: id, occurrence: occurrence)
        return room
    }
    static func words(_ id: String) -> String { song.first { $0.0 == id }!.1 }

    static func main() throws {
        songs()
        signs()
        let arguments = CommandLine.arguments
        guard arguments.count > 1 else { finish() }
        let file = try JSONDecoder().decode(BibleFileContents.self, from: Data(contentsOf: URL(fileURLWithPath: arguments[1])))
        let books = file.books.map { SpokenReference.Book(name: $0.name, code: $0.code, verses: $0.chapters.map(\.count)) }
        references(books)
        judging(books)
        finding(file)
        finish()
    }

    static func finish() -> Never { print(failures == 0 ? "All passed." : "\(failures) failed."); exit(failures == 0 ? 0 : 1) }

    /// Autonomous: the AI's answers are given by hand here, and no rule about the words is used.
    static func ahead() {
        let entries = order.reduce(into: (list: [PlaceFinder.Entry](), times: [String: Int]())) { result, id in
            result.times[id, default: 0] += 1
            let kind = String(id.prefix(id.count > 2 ? 2 : 1)), text = song.first { $0.0 == id }!.1
            result.list.append(.init(slideID: id, occurrence: result.times[id]!, section: kind + "#\(result.times[id]!)", words: HeardWords.normalized(text), text: text))
        }.list
        func asked(_ place: inout SongAhead, _ heard: String, total: Int, line: String, next: String? = nil) -> SongAhead.Move? {
            guard let questions = place.questions(HeardWords.normalized(heard), total: total) else { return nil }
            return place.answered(line: line, next: next, to: questions).move
        }
        var place = SongAhead(entries: entries)
        place.moved(to: 2, heard: 0, ahead: false)
        check(place.questions(["so", "i"], total: 2)?.next == nil && place.questions(["mercy"], total: 9)?.next != nil, "what comes next is asked once it matters")
        check(asked(&place, "your mercy has", total: 9, line: "Your mercy has no end", next: "no end forever faithful forever") == .init(entry: 3, reason: .nextWords), "the next slide goes up when its words are coming")
        place.moved(to: 3, heard: 9)
        check(asked(&place, "mercy has no end", total: 11, line: "Your mercy has no end") == nil, "finishing the slide before takes nothing back")
        check(asked(&place, "so i will", total: 14, line: "So I will lift my hands again") == nil
              && asked(&place, "i will lift", total: 15, line: "So I will lift my hands again") == .init(entry: 2, reason: .jump), "a wrong guess is taken back when the voice goes back")
        place.moved(to: 3, heard: 20, ahead: false)
        check(asked(&place, "thank you jesus", total: 24, line: "talking", next: "talking") == nil && asked(&place, "yes lord", total: 26, line: "yes lord we love you") == nil, "talk moves nothing")
        check(asked(&place, "raise a", total: 30, line: "Raise a louder song") == nil && asked(&place, "raise a louder", total: 31, line: "Raise a louder song") == .init(entry: 8, reason: .jump), "a jump is made once it is certain")

        place.moved(to: 1, heard: 40, ahead: false)
        check(asked(&place, "a louder song", total: 43, line: "Raise a louder song") == nil && asked(&place, "louder song today", total: 44, line: "Raise a louder song") == nil, "no guess undoes a hand sign or a click while the voice catches up")

        place.moved(to: 3, heard: 50, ahead: false)
        if let near = place.questions(HeardWords.normalized("forever faithful forever"), total: 60) {
            check(place.expected("near you", to: near)?.move == nil, "words still coming on this slide keep it up")
            check(place.expected("thank you lord", to: near) == nil, "words that don't join the song need the line to be asked")
        }

        // Where a leader or a hand sends the song.
        func autonomous(at id: String, _ occurrence: Int = 1) -> Room { var room = singing(at: id, occurrence: occurrence); room.brain.isAutonomous = true; return room }
        func on(_ room: inout Room) { room.take(room.brain.placed(nil, isOnSlide: true, voice: 1, at: room.now)) }
        func to(_ room: inout Room, _ entry: Int) { room.take(room.brain.placed(.init(entry: entry, reason: .nextWords), isOnSlide: false, voice: 1, at: room.now)) }
        var room = autonomous(at: "c1", 2)
        on(&room)
        room.take(room.brain.called("Verse 1", during: 6, voice: 1, at: room.now))
        check(room.slides.isEmpty, "a called section waits for this one to end")
        to(&room, 7); on(&room); to(&room, 8)
        check(room.slides == ["c2#2", "v1a"], "and then comes \(room.slides)")

        room = autonomous(at: "c2")
        on(&room); to(&room, 4)
        room.take(room.brain.called(nil, during: 4, voice: 1, at: room.now))
        check(room.slides == ["v2a", "c1"], "one more time, said after the next section went up, goes back at once \(room.slides)")

        room = autonomous(at: "c2")
        on(&room); to(&room, 4)
        room.take(room.brain.repeatSection(at: room.now))
        check(room.slides == ["v2a", "c1"], "a circling hand overrides the section that went up ahead \(room.slides)")
        room = autonomous(at: "c2")
        on(&room)
        room.take(room.brain.called("Bridge", during: 3, voice: 1, at: room.now)); room.take(room.brain.repeatSection(at: room.now))
        to(&room, 4)
        check(room.acts == [.sectionStart], "a circling hand comes before what was said \(room.acts)")
    }

    static func songs() {
        var room = singing(at: "v1a")
        room.say(words("v1a"))
        check(room.slides == ["v1b"], "the next slide comes after the last word \(room.slides)")
        room.say(words("v1b")); room.say(words("c1")); room.say(words("c2"))
        check(room.slides == ["v1b", "c1", "c2", "v2a"], "a song is followed slide by slide \(room.slides)")
        room.say(words("v2a")); room.say(words("v2b")); room.say(words("c1"))
        check(room.slides.suffix(3) == ["v2b", "c1#2", "c2#2"], "the second chorus is the second one \(room.slides.suffix(3))")

        room = singing(at: "v1a")
        room.say("Morning breaks upon the quiet hill every shadow")
        check(room.slides.isEmpty, "nothing changes before the last word \(room.slides)")

        room = singing(at: "v1a")
        room.say("morning broke on the quiet hills every shadows learn to be steal")
        room.say("you carried me")
        check(room.slides == ["v1b"], "missed and misheard words don't lose the place \(room.slides)")

        room = singing(at: "c2")
        room.say(words("c2")); room.say(words("c1"))
        check(room.slides.contains("c1") && room.slides.last == "c2", "a repeated chorus is followed back \(room.slides)")

        room = singing(at: "c2")
        room.say(words("c2")); room.say("heaven come and fill this place")
        check(room.slides.last == "b2", "a jump to the bridge is followed \(room.slides)")

        room = singing(at: "v2b")
        room.say("yes Lord we love you tonight church come on lift it up somebody thank him")
        check(room.slides.isEmpty, "talking over the music holds the slide \(room.slides)")

        room = singing(at: "b1")
        room.say("raise a louder song raise a louder song")
        check(room.slides == ["b2"], "a line sung twice on one slide finishes once \(room.slides)")

        room = singing(at: "c1")
        room.say("take it back to verse one")
        check(room.acts == [.section("Verse 1")], "a spoken section is gone to \(room.acts)")

        ahead()

        let line = HeardWords.normalized("forever faithful forever near one more time church you cast away my fear")
        check(zip(line, finder(order).sung(line)).filter { !$0.1 }.map(\.0) == ["one", "more", "time", "church"], "what is said between the words is told from them")
        let parts = ["Verse 1", "Chorus"]
        check(DirectorMind.songCall(kind: "asks to repeat", part: "chorus", parts: parts) == .part("Chorus") && DirectorMind.songCall(kind: "asks to repeat", part: "none", parts: parts) == .again
              && DirectorMind.songCall(kind: "names a part of the song", part: "Bridge", parts: parts) == .nothing, "a part this song doesn't have is nothing")

        room = singing(at: "v1a")
        room.say(words("v1a"), on: 2)
        check(room.slides == ["v1b"], "a second microphone is followed too \(room.slides)")
        room.say(words("v1b"))
        check(room.slides == ["v1b", "c1"], "and the first carries on from there \(room.slides)")

        room = singing(at: "c1")
        room.say("So I will lift my hands")
        room.take(room.brain.repeatSection(at: room.now))
        room.say("again Your mercy has no end"); room.say(words("c2"))
        check(room.slides == ["c2"] && room.acts.last == .sectionStart, "a circling hand repeats the section when it ends \(room.acts)")
    }

    /// Hands drawn as points in time: circles, taps, and things that are neither.
    static func signs() {
        func watch(_ seconds: Double, _ hand: (Double) -> (Double, Double)?) -> [HandSignReader.Sign] {
            var reader = HandSignReader(), signs: [HandSignReader.Sign] = []
            for frame in 0..<Int(seconds * 12) {
                let time = Double(frame) / 12
                let at = hand(time).map { HandSignReader.Point(x: $0.0, y: $0.1) }
                let pose = HandSignReader.Pose(head: .init(x: 0.8, y: 0.3), leftShoulder: .init(x: 0.85, y: 0.36), rightShoulder: .init(x: 0.75, y: 0.36), hands: [at, nil])
                if let sign = reader.see(pose, at: time) { signs.append(sign) }
            }
            return signs
        }
        check(watch(2.5) { (0.88 + 0.04 * cos($0 * 6), 0.3 + 0.04 * sin($0 * 6)) } == [.circle], "a circling hand is a circle")
        check(watch(2) { (0.8 + 0.005 * sin($0 * 20), 0.25 + 0.01 * sin($0 * 15)) } == [.headTap], "tapping the head is a head tap")
        check(watch(4) { (0.88 + 0.06 * sin($0 * 8), 0.25) } == [], "a wave is neither")
        check(watch(4) { (0.9, 0.2 + 0.005 * sin($0 * 3)) } == [], "a raised hand is neither")
        check(watch(4) { (0.86 + 0.02 * sin($0 * 5), 0.45 + 0.03 * sin($0 * 5 + 0.4)) } == [], "playing an instrument is neither")
        check(watch(4) { $0 < 1 ? (0.8, 0.5 - $0 * 0.25) : $0 < 1.3 ? (0.8, 0.25) : (0.8, 0.5) } == [], "a hand passing the head is neither")
    }

    static func references(_ books: [SpokenReference.Book]) {
        for (said, wanted) in [
            ("our scripture reading comes from Genesis 1 verse 2", "Genesis 1:2"), ("turn to first corinthians chapter thirteen verses four through seven", "1 Corinthians 13:4–7"),
            ("John 3:16", "John 3:16"), ("John 316", "John 3:16"), ("psalm one nineteen verse one hundred and five", "Psalm 119:105"), ("the twenty third", ""), ("Psalm twenty three", "Psalm 23"),
            ("Genesis four four", "Genesis 4:4"), ("Jude five", "Jude 1:5"), ("second Timothy two fifteen", "2 Timothy 2:15"), ("Philipians 4 verse 13", "Philippians 4:13"),
            ("mark my words", ""), ("John went to the store", ""), ("Romans chapter eight beginning at verse twenty eight", "Romans 8:28"), ("Revelation 99", "Revelation 9:9"), ("Genesis 400", "")
        ] {
            let heard = SpokenReference.all(in: HeardWords.split(said), books: books).last?.text ?? ""
            check(heard == wanted, "“\(said)” is \(wanted.isEmpty ? "no reference" : wanted) \(heard)")
        }
    }

    static func judging(_ books: [SpokenReference.Book]) {
        func room(_ live: DirectorSituation.Live = .nothing) -> Room {
            var room = Room()
            room.brain.situation.books = books
            room.brain.situation.live = live
            room.brain.situation.items = [.init(id: "a", title: "Way Up High", kind: .song), .init(id: "s", title: "The Garden", kind: .message), .init(id: "c", title: "Altar Call", kind: .announcement)]
            room.brain.situation.currentItemID = "s"
            return room
        }
        var one = room()
        one.say("our scripture reading comes from Genesis one verse two")
        check(one.passages == ["Genesis 1:2"], "an announced reading is shown \(one.passages)")
        one = room(.sermon)
        one.say("turn with me to Genesis chapter four verse four")
        check(one.passages == ["Genesis 4:4"], "so is one the preacher turns to \(one.passages)")
        one = room(.sermon)
        one.say("you know that reminds me of Genesis four verse four when they brought what they had")
        check(one.passages.isEmpty, "one only mentioned stays off the screens \(one.passages)")
        one.wait(30)
        check(one.passages.isEmpty, "even when nobody answers \(one.passages)")
        one = room(.sermon)
        one.say("and in Romans eight verse twenty eight")
        check(one.passages.isEmpty && one.brain.card != nil, "an unclear one is offered on a card \(one.passages)")
        one.say("let's read it")
        check(one.passages.first?.hasPrefix("Romans 8:28") == true, "“let's read” settles it \(one.passages)")
        one = room(.reading)
        one.say("Romans eight verse twenty eight")
        one.wait(10)
        check(one.passages == ["Romans 8:28"], "nobody answering shows a likely one \(one.passages)")
        one = room(.reading)
        one.brain.situation.open = (books.first { $0.code == "JHN" }!, 3, 16, 16)
        one.say("the next verse says")
        check(one.passages == ["John 3:17"], "the next verse is the next verse \(one.passages)")
        one = room(.sermon)
        one.brain.situation.scope = .service
        one.say("we are about to have altar call")
        check(one.acts == [.item(id: "c", title: "Altar Call")], "the full service goes to a named item \(one.acts)")
        one = room(.sermon)
        one.say("we are about to have altar call")
        check(one.acts.isEmpty && one.brain.card == nil, "following one item never leaves it")

        // What an AI made of the words.
        let genesis = SpokenReference.all(in: HeardWords.split("Genesis four verse four"), books: books)[0]
        one = room(.sermon)
        one.take(one.brain.understood(.passage(genesis), sure: true, why: "asked", voice: 1, end: 5, at: one.now))
        check(one.passages == ["Genesis 4:4"], "what the AI is sure of is shown")
        one = room(.sermon)
        one.take(one.brain.understood(.passage(genesis), sure: false, why: "maybe", voice: 1, end: 5, at: one.now))
        check(one.passages.isEmpty && one.brain.card != nil, "what it isn't sure of is offered")
        one.wait(10)
        check(one.passages == ["Genesis 4:4"], "and shown when nobody answers")
        let picks = DirectorMind.picks(items: [(number: 3, title: "Prayer"), (number: 5, title: "Prayer")], slides: 2, sections: [])
        let wrapped = DirectorMind.read("Sure:\n```json\n{\"pick\":\"Start: prayer\",\"sure\":true}\n```", picks: picks)
        check(wrapped == .init(action: "item", target: "3", sure: true) && picks.contains(.init(label: "start: Prayer (item 5)", action: "item", target: "5")), "an answer is read whatever is around it, and two items of one name stay apart")
        check(DirectorMind.read(#"{"pick":"quit_screens","sure":true}"#, picks: picks).action == "none", "an action that isn't on the list is nothing")
        one = room(.song)
        one.say("John three sixteen")
        check(one.passages.isEmpty, "a reference sung in a song changes nothing \(one.passages)")
    }

    static func finding(_ file: BibleFileContents) {
        var began = Date()
        let finder = VerseFinder([(id: file.id, books: file.books.map { ($0.code, $0.chapters) })])
        print("   verses indexed in \(String(format: "%.2f", Date().timeIntervalSince(began))) s")
        for (said, wanted) in [("in the beginning God created the heaven", "GEN 1:1"), ("for God so loved the world that he gave", "JHN 3:16"), ("the Lord is my shepherd I shall not want", "PSA 23:1"),
                               ("I can do all things through Christ who strengthens me", "PHP 4:13"), ("and we know that all things work together for good", "ROM 8:28"), ("now faith is the substance of things hoped for", "HEB 11:1")] {
            began = Date()
            let found = finder.find(HeardWords.split(said))
            check(found.first?.key == wanted, "“\(said)” is \(wanted) \(found.prefix(2).map { "\($0.key) \(String(format: "%.1f/%.1f", $0.evidence, $0.lead))" }) in \(Int(Date().timeIntervalSince(began) * 1000)) ms")
        }
        let talk = finder.find(HeardWords.split("good morning church it is so good to see everybody here today")).first
        print("   talk scores \(talk?.evidence ?? 0) lead \(talk?.lead ?? 0)")
        check(ScriptureTopics.find(in: HeardWords.split("when Cain and his brother Abel brought their offerings")).first?.reference == "Genesis 4:4", "a story is found by its people")
    }
}
