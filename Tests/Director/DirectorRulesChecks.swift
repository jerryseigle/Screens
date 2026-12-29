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
                if case .slide(let id, let occurrence, _) = action { brain.moved(to: id, occurrence: occurrence, at: now) }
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
        keepingTime()
        signs()
        engines()
        let arguments = CommandLine.arguments
        guard arguments.count > 1 else { finish() }
        let file = try JSONDecoder().decode(BibleFileContents.self, from: Data(contentsOf: URL(fileURLWithPath: arguments[1])))
        let books = file.books.map { SpokenReference.Book(name: $0.name, code: $0.code, verses: $0.chapters.map(\.count)) }
        references(books)
        judging(books)
        noticing(books)
        finding(file)
        finish()
    }

    static func finish() -> Never { print(failures == 0 ? "All passed." : "\(failures) failed."); exit(failures == 0 ? 0 : 1) }

    /// Following with an AI, whose answers are given by hand here.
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
        func autonomous(at id: String, _ occurrence: Int = 1) -> Room { var room = singing(at: id, occurrence: occurrence); room.brain.hasAI = true; return room }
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
        check(one.passages.isEmpty && one.brain.card == nil, "and left alone when nobody answers")
        let parts: [DirectorTalk.Moment.Part] = [.init(number: 3, title: "Prayer"), .init(number: 5, title: "Prayer"), .init(number: 6, title: "Deep Rivers", kind: .song)]
        func item(_ reply: String, after now: Int) -> String { DirectorTalk.item(reply, parts, after: now, why: "").target }
        check(item("Prayer.", after: 1) == "3" && item("prayer", after: 4) == "5" && item("Prayer", after: 6) == "3", "of two items with one name, the next one to come is meant")
        check(item("Deep Rivers (song)", after: 1) == "6" && item("deep rivers", after: 1) == "6" && item("quit_screens", after: 1) == "" && item("none", after: 1) == "", "only the service's own items can be named")
        check(DirectorTalk.doing("Praying.") == .praying && DirectorTalk.doing("I think so") == .talking, "an answer it doesn't know is only talk")
        let sermon = DirectorTalk.Moment(slides: ["a", "b"], slide: 0)
        check(DirectorTalk.slide("Slide B", sermon).target == "2" && DirectorTalk.slide("K", sermon).action == "none" && DirectorTalk.slide("A", sermon).action == "none", "only another slide that is there can be asked for")
        check(DirectorTalk.passage("Acts", isAsked: true).action == "bible" && DirectorTalk.passage("Acts", isAsked: false).action == "none" && !DirectorTalk.passage("Job 1", isAsked: false).sure, "a passage named in passing is only offered")
        knowing()
        one = room(.song)
        one.say("John three sixteen")
        check(one.passages.isEmpty, "a reference sung in a song changes nothing \(one.passages)")
    }

    /// What Director knows about the service, and what it asks the AI about because of it.
    static func knowing() {
        func item(_ title: String, _ kind: ItemKind, _ slides: [String]) -> ServiceItem {
            ServiceItem(title: title, section: "", kind: kind, slides: slides.enumerated().map { StudioSlide(id: "\(title)-\($0.offset + 1)", label: "Slide", theme: .ink, objects: [SlideObject(text: $0.element)]) })
        }
        let knowledge = ServiceKnowledge([item("Welcome", .announcement, ["Welcome"]), item("Small River", .song, ["Small river running through the meadow", "Carry every sorrow out to sea"]),
                                          item("Prayer", .announcement, ["Prayer"]), item("The Garden", .message, ["The Garden", "1. He planted a seed", "2. He waited for the rain"])])
        let found = knowledge.places(of: HeardWords.normalized("carry every sorry out to the sea"), besides: 1).first
        check(found?.slideID == "Small River-2" && (found?.evidence ?? 0) > 2.6, "words sung from the middle of a song are found on their slide, with one misheard \(String(describing: found))")
        check(knowledge.places(of: HeardWords.normalized("good morning it is so good to be here with you"), besides: 1).allSatisfy { $0.evidence < 2.6 }, "ordinary talk is nowhere in the service")
        // Slides that are only images are known by what the images say and show.
        var flyer = item("IMG_2041", .announcement, [""]), hymn = item("Old Hymn", .song, ["", "Carry every sorrow out to sea"]), hands = item("Untitled", .announcement, [""])
        flyer.slides[0].backgroundMediaID = "flyer"; hymn.slides[0].backgroundMediaID = "page"; hymn.slides[1].backgroundMediaID = "logo"; hands.slides[0].backgroundMediaID = "hands"
        let pictures = SlidePictures(readings: ["flyer": .init(words: "MEN'S BREAKFAST\nSaturday at eight"), "page": .init(words: "Small river running through the meadow"), "logo": .init(words: "Grace Chapel"), "hands": .init(shows: "Two hands in a prayer position")])
        let read = [flyer, hymn, hands].map(pictures.read), seen = ServiceKnowledge(read, pictures: pictures)
        check(read[0].title == "men's breakfast saturday at eight" || read[0].title.hasPrefix("mens breakfast"), "a presentation named after its file is called by the words on it, \(read[0].title)")
        check(read[1].title == "Old Hymn" && read[1].slides[0].text.contains("Small river") && !read[1].slides[1].text.contains("Grace"), "a song's words are read from its images, and a logo behind lyrics isn't one of them")
        check(seen.parts[2].shows == "Two hands in a prayer position" && read[2].title == "Two hands in a prayer position", "an image with no words is known by what it shows")
        check(seen.places(of: HeardWords.normalized("the mens breakfast is saturday at eight"), besides: 2).first?.slideID == "IMG_2041-1", "what a flyer says is found when it is said")
        check(["IMG_2041", "Slide 3", "flyer_final.png", "Screenshot 2026-12-20 at 9.04", "12"].allSatisfy(SlidePictures.isFileName) && !["Welcome", "Psalm 121", "Slide Into Grace", "Image of God", "Video Testimony"].contains(where: SlidePictures.isFileName), "file names are told from titles")
        func moment(_ up: Int, _ said: String, lately: (doing: DirectorTalk.Doing, words: Int)? = nil, slide: Int? = nil) -> DirectorTalk.Moment {
            let parts = knowledge.parts.map { part in var part = part; part.nature = DirectorTalk.nature(part) ?? (part.title == "Prayer" ? .prayer : .other); return part }
            return .init(now: parts[up - 1], others: parts.filter { $0.number != up }, slides: up == 4 ? ["the garden", "1 he planted a seed", "2 he waited for the rain"] : [], slide: slide, places: knowledge.places(of: HeardWords.normalized(said), besides: up), lately: lately)
        }
        let prayed = "father we come to you this morning and we thank you"
        check(DirectorTalk.mayHaveBegun(.praying, prayed, moment(1, prayed))?.part.title == nil, "a short prayer doesn't pass over a song")
        check(DirectorTalk.mayHaveBegun(.praying, prayed, moment(1, prayed, lately: (.praying, 20)))?.part.title == "Prayer", "a longer one may be the time of prayer")
        check(DirectorTalk.mayHaveBegun(.praying, prayed, moment(3, prayed, lately: (.praying, 90)))?.part.title == nil, "prayer during the prayer changes nothing")
        check(DirectorTalk.heardIn(moment(4, "small river running through"), songs: true) == nil, "a preacher quoting a song isn't singing it")
        check(DirectorTalk.comingSlide("so he sat down and he waited for the rain", moment(4, "", slide: 1))?.index == 2 && DirectorTalk.comingSlide("he planted a seed", moment(4, "", slide: 2)) == nil, "a point is noticed without its number, and never backward")
        check(DirectorTalk.named("i want to talk about the garden this morning", moment(1, ""))?.title == "The Garden", "the sermon's title is noticed")
        var memory = ServiceMemory(); let now = Date()
        memory.add(.talking, "hello there", at: now); memory.add(.praying, "father we come", at: now); memory.add(.praying, "and we thank you", at: now)
        check(memory.lately?.words == 7 && memory.before == "father we come and we thank you", "it remembers how long someone has prayed")
        memory.moved()
        check(memory.lately == nil, "and starts again with each part")
        // Passing over a part is only a guess, which is offered once and never moves the service.
        var one = Room()
        one.brain.situation.scope = .service
        let go = DirectorAction.item(id: "p", title: "Prayer")
        one.take(one.brain.understood(go, sure: false, why: "", voice: 1, end: 5, at: one.now))
        let offered = one.brain.card != nil
        one.wait(10)
        one.take(one.brain.understood(go, sure: false, why: "", voice: 1, end: 9, at: one.now))
        check(offered && one.brain.card == nil && one.acts.isEmpty, "a guess at another item is offered once, and not again right away")
    }

    /// What the rules notice by themselves, in a made-up service where everything but the song is a presentation.
    static func noticing(_ books: [SpokenReference.Book]) {
        func item(_ title: String, _ kind: ItemKind, _ slides: [(String, String)]) -> ServiceItem {
            ServiceItem(title: title, section: "", kind: kind, slides: slides.enumerated().map { StudioSlide(id: "\(title)-\($0.offset + 1)", label: $0.element.0, theme: .ink, objects: [SlideObject(text: $0.element.1)]) })
        }
        let items = [item("Greeting", .message, [("Slide", "")]), item("Morning Prayer", .message, [("Slide", "")]), item("Time of Praise", .message, [("Slide", "")]),
                     item("Song", .song, song.map { ("", $0.1) }), item("Sermon", .message, [("The Garden Gate Is Open", ""), ("Point 1 — Patience of the Gardener", ""), ("Point 2 — Promise of the Harvest", ""), ("John 3:16", "For God so loved the world that he gave his only begotten Son")])]
        check(DirectorTalk.plainNature(items[1]) == .prayer && DirectorTalk.plainNature(items[0]) == .other && DirectorTalk.plainNature(items[4]) == .sermon, "a part is what people do in it, and not its kind")
        let cues = ServiceCues(items, books: books)
        func cue(_ said: String, at slide: String, shown: Set<String> = []) -> ServiceCues.Cue? { cues.cue(in: HeardWords.split(said), at: slide, shown: shown.union([slide])) }
        check(cue("father we thank you for this day and we bless your name", at: "Greeting-1").map { $0.kind == .prayer && $0.stop.title == "Morning Prayer" } == true, "a prayer nobody announced is noticed")
        check(cue("good morning it is so good to see you", at: "Greeting-1") == nil, "a greeting is not a prayer")
        let hello = ServiceCues([item("Testimony", .message, [("Slide", "")]), item("Welcome", .message, [("Slide", "")])], books: books)
        check(hello.cue(in: HeardWords.split("yeah all right welcome to our church this morning"), at: hello.stops[0].slideID, shown: []).map { $0.isPlain } == true, "a welcome is plain \(HeardWords.stem("welcome"))")
        let order = ServiceCues([item("Morning Prayer", .message, [("Slide", "")]), item("Tithes and Offering", .message, [("Slide", "")]), item("Deep Rivers", .song, [("Verse 1", "deep rivers run beneath my feet")]),
                                 item("Walking on Water", .message, [("Title", "Walking on Water"), ("Point 1", "1. Jesus sends us"), ("Point 2", "2. Keep your eyes on Jesus")])], books: books)
        func said(_ words: String, at index: Int) -> ServiceCues.Cue? { order.cue(in: HeardWords.split(words), at: order.stops[index].slideID, shown: []) }
        check(said("we are going to worship now with our tithes and our offering", at: 0) == nil, "nothing moves until the prayer is over")
        check(said("in jesus name amen now we worship with our tithes and our offering", at: 0).map { $0.isPlain && $0.stop.itemID == order.stops[1].itemID } == true, "a title with small words between is the title")
        check(said("open up your hearts my message is called walking on water", at: 1).map { $0.isPlain && $0.stop.nature == .sermon } == true, "a named message is plain past a song that wasn't sung")
        check(said("thank you jesus we bless your name", at: 1) == nil, "a line of praise isn't the prayer that was passed over")
        var preaching = Room()
        preaching.brain.situation.items = items.map { .init(id: $0.id, title: $0.title, kind: $0.kind) } + [.init(id: "altar", title: "Altar Call", kind: .message)]
        preaching.brain.situation.currentItemID = items[0].id
        preaching.brain.cues = ServiceCues(items + [item("Altar Call", .message, [("Altar Call / Prayer", "")])], books: books)
        /// Whether the AI's wish to go somewhere is let through, with what was said.
        func goes(_ room: Room, _ index: Int, _ said: String) -> Bool {
            var brain = room.brain
            brain.situation.scope = .service
            return brain.understood(.item(id: items[index].id, title: items[index].title), sure: true, why: "", said: HeardWords.split(said), voice: 1, end: 9, at: room.now).contains { if case .act = $0 { true } else { false } }
        }
        check(!goes(preaching, 4, "give me the prayer not just my mother"), "a place nothing said points to is left alone")
        check(!goes(preaching, 1, "that old song says his love is wide") && goes(preaching, 1, "come on lets pray together"), "a prayer that comes next needs a word of one")
        praying(items, books)
        check(cue("lord we give you a time of praise in this place", at: "Morning Prayer-1") == nil, "nothing said to God goes anywhere")
        check(cue("in your name we pray amen come on let us give him a hand", at: "Morning Prayer-1").map { $0.kind == .afterPrayer && $0.stop.title == "Time of Praise" } == true, "what follows a prayer starts when it ends")
        func opening(_ said: String) -> ServiceCues.Cue? { cues.cue(in: HeardWords.split(said), at: nil, shown: []) }
        check(opening("father look down on our pastor this morning protect them and we thank you").map { $0.isPlain && $0.stop.title == "Morning Prayer" } == true, "a service that starts with a prayer starts there")
        check(opening("good morning everybody it is so good to see you today") == nil, "talk before the service starts nothing")
        check(cue("in jesus name we pray amen well lets clap all over the room this is sunday", at: "Morning Prayer-1").map { $0.isPlain } == true, "after an amen and some talk the prayer is plainly over")
        check(cues.cue(in: HeardWords.split("father look down on us and protect us we thank you"), at: "Morning Prayer-1", shown: [], hasEnded: true).map { !$0.isPlain } ?? true, "a prayer that goes on isn't over")
        check(cue("i want us to see the promise of the harvest", at: "Sermon-2").map { $0.isPlain && $0.stop.slideID == "Sermon-3" } == true, "a point said word for word is plain")
        check(cue("because the garden gate is open", at: "Sermon-2", shown: ["Sermon-1"]) == nil, "the sermon's title said again doesn't go back to it")
        check(SpokenReference.all(in: HeardWords.split("john three sixteen"), books: books).last.flatMap { cues.stop(for: $0, shown: []) }?.slideID == "Sermon-4", "a verse the church put on a slide is found there")
        let later = ServiceCues([item("Closing Song", .song, song.map { ("", $0.1) }), item("Testimony — Still Standing", .message, [("Slide", "")])], books: books)
        check(later.cue(in: HeardWords.split("tell your neighbor your testimony just say still standing"), at: "Closing Song-3", item: later.stops[0].itemID, shown: []).map { $0.isPlain && $0.stop.item == 1 } == true, "what follows a song is noticed from any of its slides, by the parts of its title")
        check(cue("you may be seated i want to preach to you for a while", at: "Time of Praise-1") == nil, "preaching two parts ahead is not jumped to")
        check(BibleBooks.all.count == 66 && BibleBooks.all.reduce(0) { $0 + $1.verses.reduce(0, +) } == 31102, "the books are known with no Bible here")
        check(!DirectorJudge.maySteer(HeardWords.split("and he told me it would all work out"), coming: []) && DirectorJudge.maySteer(HeardWords.split("please stand with me"), coming: []), "only talk that may lead somewhere is given to the AI")
        var plate = Room()
        let giving = [item("Tithes and Offering", .announcement, [("Slide", "Tithes and Offering"), ("Slide", "Text GIVE to the number on your bulletin")]), item("Psalm 121", .scripture, [("Slide", "I will lift up mine eyes unto the hills, from whence cometh my help."), ("Slide", "My help cometh from the LORD, which made heaven and earth.")])]
        plate.brain.situation.items = giving.map { .init(id: $0.id, title: $0.title, kind: $0.kind) }
        plate.brain.situation.scope = .service
        plate.brain.situation.currentItemID = giving[0].id
        plate.brain.situation.live = .other
        plate.brain.cues = ServiceCues(giving, books: books)
        plate.brain.knowledge = ServiceKnowledge(giving)
        plate.brain.hasAI = true
        plate.say("we are going to worship now with our tithes and our offering")
        plate.say("i remember when we had nothing in the cupboard and somebody left groceries on the porch")
        plate.say("my father used to say you can not out give god and i did not believe him until i was forty")
        plate.say("lord bless this gift and bless every hand that gave it amen")
        plate.say("i will lift up mine eyes unto the hills from whence cometh my help")
        check(plate.acts.contains { if case .place(giving[1].id, "Psalm 121-1", _) = $0 { true } else { false } }, "a reading nobody announced comes up from its words \(plate.acts) \(plate.brain.knowledge.places(of: HeardWords.split("i will lift up mine eyes unto the hills from whence cometh my help"), besides: nil))")
        var room = Room()
        room.brain.situation.items = items.map { .init(id: $0.id, title: $0.title, kind: $0.kind) }
        room.brain.situation.scope = .service
        room.brain.situation.currentItemID = items[2].id
        room.brain.situation.live = .other
        room.brain.knowledge = ServiceKnowledge(items)
        room.say("yes come on forever faithful forever near")
        check(room.acts.first.map { if case .place(_, let slide, _) = $0 { slide == "Song-4" } else { false } } == true, "a song is known by any of its lines \(room.acts)")
        // The engine gives words late and says when they were sung.
        var late = HeardTranscript(); let now = Date()
        late.update(tail: ["so", "loved"], count: 2, at: now, ages: [2.5, 2])
        check(abs(now.timeIntervalSince(late.words[1].at) - 2) < 0.01, "a word counts from when it was sung")
    }

    /// One place knows whether someone is praying, and nothing that was heard moves the service until they have finished.
    static func praying(_ items: [ServiceItem], _ books: [SpokenReference.Book]) {
        var watch = PrayerWatch()
        func hear(_ said: String, onPrayer: Bool = false) -> Bool { watch.hear(HeardWords.normalized(HeardWords.split(said)), toPrayer: onPrayer); return watch.isPraying }
        watch.moved(toPrayer: true)
        check(hear("good morning", onPrayer: true), "a prayer's slide is a prayer until its amen")
        check(hear("lord we thank you in jesus name amen and father we ask you to touch them", onPrayer: true), "an amen in the middle of a prayer doesn't end it")
        check(!hear("in jesus name amen come on give him a hand", onPrayer: true) && watch.hasEnded, "an amen ends it")
        watch.moved(toPrayer: false)
        check(!hear("his father dug a well and my father drank from it and their father sold the land"), "a father in a story isn't prayed to")
        check(hear("father we thank you for this day and we bless your name"), "a prayer is known with no prayer slide up")
        check(!hear("so he went back to the house and he found the door open and the lamp was on and nobody was there to meet him at all that night when he came in"), "and is over when the talk goes on without a word to God")

        func room(_ index: Int) -> Room {
            var room = Room()
            room.brain.situation.items = items.map { .init(id: $0.id, title: $0.title, kind: $0.kind) }
            room.brain.situation.scope = .service
            room.brain.situation.live = .other
            room.brain.situation.currentItemID = items[index].id
            room.brain.cues = ServiceCues(items, books: books)
            room.brain.knowledge = ServiceKnowledge(items)
            room.brain.moved(to: items[index].slides[0].id, occurrence: 1, at: room.now)
            return room
        }
        let sermon = DirectorAction.item(id: items[4].id, title: "Sermon"), praise = DirectorAction.item(id: items[2].id, title: "Time of Praise")
        for (name, index) in [("its own slide", 1), ("another slide", 0)] {
            var one = room(index)
            one.say("father we thank you for this day and we bless your name we are going to time of praise and now the sermon")
            one.take(one.brain.understood(sermon, sure: true, why: "", said: ["sermon"], voice: 1, end: 30, at: one.now))
            check(!one.acts.contains { $0.key == sermon.key || $0.key == praise.key }, "nobody's prayer moves the service, with \(name) up \(one.acts)")
        }
        var one = room(1)
        one.brain.situation.books = books
        one.say("father we thank you and we bless your name our scripture reading comes from john three sixteen")
        check(one.acts.contains { $0.key == sermon.key || $0.key.hasPrefix("passage") }, "an announced passage comes up though nobody said amen \(one.acts)")
        one = room(1)
        one.say("lord we thank you in jesus name amen")
        one.say("alright everybody now it is time of praise come on")
        check(one.acts.contains { $0.key == praise.key }, "and after the amen it moves again \(one.acts)")
    }

    /// Which engine listens, from what was chosen and what the computer has.
    static func engines() {
        check(SpeechEngines.pick(.nemotron, [:]) == nil && SpeechEngines.pick(.apple, [:]) == nil, "nothing listens before the computer says which engines are ready")
        check(SpeechEngines.pick(.apple, [.classic: .ready, .live: .ready])?.kind == .live, "Apple is its newer engine when that is ready")
        let waiting = SpeechEngines.pick(.apple, [.classic: .ready, .live: .installing]), ready = SpeechEngines.pick(.apple, [.classic: .ready, .live: .ready])
        check(waiting?.kind == .classic && waiting != ready, "and takes over from the older one when it is installed")
        check(SpeechEngines.pick(.nemotron, [.classic: .ready, .live: .ready, .nemotron: .installing])?.kind == .live, "a service is still heard while NVIDIA downloads")
        check(SpeechEngines.pick(.nemotron, [.live: .ready, .nemotron: .ready])?.kind == .nemotron, "and it listens once it is here")
        check(SpeechEngines.pick(.nemotron, [.classic: .ready, .live: .ready, .nemotron: .unavailable])?.kind == .live, "where NVIDIA can't run, Apple listens")
        let both: [SpeechEngineKind: SpeechEngines.Readiness] = [.classic: .ready, .live: .ready, .nemotron: .ready]
        check(SpeechEngines.pick(.nemotron, both, compares: true)?.others == [.live] && SpeechEngines.pick(.apple, both, compares: true)?.others == [.nemotron], "the engine that isn't running the slides listens too when they are compared")
        check(SpeechEngines.pick(.nemotron, both)?.others == [] && SpeechEngines.pick(.apple, [.live: .ready, .nemotron: .installing], compares: true)?.others == [], "and only then, and only when it is ready")
        let all = both.merging([.elevenLabs: .ready]) { $1 }, paid = SpeechEngines.pick(.elevenLabs, all, compares: true)
        check(paid?.kind == .elevenLabs && paid?.others == [.nemotron, .live] && paid?.hearsAllAsOne == true, "ElevenLabs runs the slides with the other two compared, all on the microphones as one")
        check(SpeechEngines.pick(.nemotron, all)?.hearsAllAsOne == false, "and an engine on this computer hears each microphone by itself")
        check([.needsKey, .unavailable].allSatisfy { SpeechEngines.pick(.elevenLabs, both.merging([.elevenLabs: $0]) { $1 })?.kind == .nemotron }, "without its key, or when it stops, NVIDIA listens")
        check(["live", "classic", "apple"].allSatisfy { SpeechEngineChoice(saved: $0) == .apple } && [nil, "automatic", "nemotron"].allSatisfy { SpeechEngineChoice(saved: $0) == (NemotronFiles.fitsThisComputer ? .nemotron : .apple) }, "a choice an earlier version saved still means the same, and NVIDIA is what a Mac starts with")
        func answer(word: Float, nothing: Float) -> Int {
            var scores = [Float](repeating: -20, count: NemotronEar.blank + 1)
            (scores[7], scores[NemotronEar.blank]) = (word, nothing)
            return scores.withUnsafeBufferPointer { NemotronEar.highest($0) }
        }
        check(answer(word: 4, nothing: 5) == 7 && answer(word: 4, nothing: 9) == NemotronEar.blank, "a word that is nearly as likely as nothing is taken, and silence stays silent")
        var score = EngineScore([.nemotron, .live]); let start = Date(timeIntervalSince1970: 1_000_000)
        func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        let line = HeardWords.split("grace is flowing down the river tonight")
        for index in line.indices {
            // One is half a second later and right. The other mishears a word, then takes another back.
            _ = score.hear(.nemotron, tail: Array(line.prefix(index + 1)), count: index + 1, voice: 1, at: at(Double(index) + 0.5))
            var other = Array(line.prefix(index + 1)); if index >= 2 { other[2] = "glowing" }; if index == 5 { other[5] = "rider" }
            _ = score.hear(.live, tail: other, count: index + 1, voice: 1, at: at(Double(index)))
        }
        let right = score.slide(HeardWords.normalized(line), voice: 1, from: at(0), to: at(8))
        check(right?[.nemotron]?.atFirst == 7 && right?[.nemotron]?.atLast == 7 && right?[.live]?.atFirst == 5 && right?[.live]?.atLast == 6, "each engine is scored on the slide's words, as first given and in the end \(String(describing: right))")
        check(score.slide(["words", "nobody", "sang", "here"], voice: 1, from: at(0), to: at(8)) == nil, "and words nobody sang count against neither")
        check(EngineScore.spelled(["john", "3", "23"]) == ["john", "three", "twenty", "three"], "a number counts the same written either way")
        score.compare(before: at(20)); let count = score.races[0].gaps.count; score.compare(before: at(20))
        check(count == 6 && score.races[0].gaps.count == 6 && score.races[0].gap.map { abs($0 + 0.5) < 0.01 } == true, "the sooner one is found from words both gave, each once \(score.races[0].gaps)")
        check(score.changed(.live) == 1 && score.changed(.nemotron) == 0, "and words taken back are counted \(score.changed(.live))")
        var ear = EngineScore.Ear()
        var changes = ear.hear(tail: ["is"], count: 1, at: at(0)) + ear.hear(tail: ["is", "we"], count: 2, at: at(0.3)) + ear.hear(tail: ["is", "we", "go"], count: 3, at: at(0.6)) + ear.hear(tail: ["is", "we", "good"], count: 3, at: at(0.8))
        check(changes.isEmpty && ear.finishedSentence(at: at(1)) == nil, "growing words and the rest of a word aren't changes \(changes)")
        let sentence = ear.finishedSentence(at: at(2.1))
        check(sentence?.text == "is we good" && ear.finishedSentence(at: at(2.2)) == nil, "a sentence is written as it was first given, once \(String(describing: sentence))")
        changes = ear.hear(tail: ["are", "we", "good"], count: 3, at: at(2.2))
        check(changes.count == 1 && changes.first?.from == "is we" && changes.first?.to == "are we" && abs(changes[0].after - 2.2) < 0.01, "a change is written with what it was and how late it came \(changes)")
        _ = ear.hear(tail: ["are", "we", "good", "yes"], count: 4, at: at(3))
        let settled = ear.settledSentence(at: at(7))
        check(settled?.text == "are we good" && settled?.first.text == "is we good" && settled?.after.map { abs($0 - 1.4) < 0.01 } == true, "and how the sentence ended \(String(describing: settled))")
        var words = NemotronWords()
        for (piece, end) in [("▁John", 1.0), ("▁3", 1.4), (":", 1.5), ("16", 1.6), (",", 1.7), ("▁wor", 2.0), ("ship", 2.2)] { words.add(piece, end: end) }
        let heard = words.heard(now: 3)
        check(heard.tail == ["john", "3", "16", "worship"] && heard.count == 4 && abs(heard.ages![3] - 0.8) < 0.001, "its pieces become words with their times \(heard)")
        for index in 0..<200 { words.add("▁word\(index)", end: 3) }
        check(words.heard(now: 3).count == 204, "and no word is lost from the count as old ones are forgotten")
    }

    /// A steady song whose words are heard badly: the beat says when the next slide comes.
    static func keepingTime() {
        var pace = SongPace(); let began = Date(timeIntervalSince1970: 1_000_000)
        func at(_ seconds: Double) -> Date { began.addingTimeInterval(seconds) }
        for (entry, start) in [(0, 0.0), (1, 8), (2, 16)] {
            pace.moved(to: entry, at: at(start + 0.5), onTime: false)
            for word in [2, 5, 8] { pace.heard(entry, word: word, of: 10, at: at(start + Double(word) * 0.64)) }
        }
        check(pace.length.map { abs($0 - 8) < 0.3 } == true, "the length of a line is learned from when its words were sung \(pace.length ?? 0)")
        check(pace.ends(10).map { abs($0.timeIntervalSince(at(24))) < 0.4 } == true, "the next slide is due when this line is over")
        pace.moved(to: 3, at: at(24), onTime: true)
        check(pace.unheard == 1 && pace.ends(10).map { abs($0.timeIntervalSince(at(32))) < 0.4 } == true, "and the one after it, with no word heard")
        pace.moved(to: 4, at: at(32), onTime: true)
        check(pace.unheard == 2, "slides that nobody was heard to sing are counted")
        pace.heard(4, word: 6, of: 10, at: at(37))
        check(pace.unheard == 0, "until a word is")
        var finder = finder(["v1a", "v1b", "c1", "c2"])
        finder.moved(to: 0, heard: 0)
        check(finder.finishOnTime()?.entry == 1 && finder.finishOnTime() == nil, "a slide is finished once")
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
