import Foundation

/// How the AI understands talk. It asks the AI what the speaker is doing before anything else, because a prayer,
/// a story or a welcome is full of words that are also the names of service items: "we give you the praise" isn't
/// Giving Time. Only when they are taking the service somewhere is it asked where, from the service's own parts.
/// Until then Director stays with the moment it is in. Nobody has to announce anything: when the speaker has begun to pray
/// and a time of prayer is next, or the words are a song's, it is asked whether that part has begun. These are questions
/// and examples, not rules about the words. ServiceKnowledge finds what in the service to ask about.
enum DirectorTalk {
    /// Where the service is as the words are read.
    struct Moment: Equatable {
        /// What people do in a part. The AI says so once for each, when it reads the service.
        enum Nature: String { case prayer, sermon, song, reading, other }

        struct Part: Equatable { let number: Int; let title: String; var kind: ItemKind? = nil; var firstWords = ""
            /// What its image shows, where it has no words.
            var shows = ""
            /// The church's own note about it, from the presentation's notes.
            var note = ""
            var nature: Nature? = nil
            var isWords: Bool { kind == .song || kind == .scripture }
            var name: String {
                switch kind {
                case .song: title + " (song)"
                case .message where nature == .sermon: title + " (sermon)"
                case .scripture: title + " (reading)"
                default: title
                }
            }
        }
        /// What is up, as its part of the service is named, or nil for nothing.
        var now: Part?
        /// The Bible passage that is up.
        var passage: String?
        /// Every other part Director may go to, in the service's order. Empty when it stays on one item.
        var others: [Part] = []
        /// The words of each slide of what is up, where it isn't followed word by word.
        var slides: [String] = []
        var slide: Int?
        /// Where else in the service the last words could be from, the likeliest first.
        var places: [ServiceKnowledge.Place] = []
        /// What was said just before, and what the speaker has been doing until now, for how many words.
        var before = ""
        var lately: (doing: Doing, words: Int)?

        /// The parts still to come, the next one first.
        var coming: [Part] { others.filter { $0.number > now?.number ?? 0 } }

        static func == (a: Moment, b: Moment) -> Bool {
            a.now == b.now && a.passage == b.passage && a.others == b.others && a.slides == b.slides && a.slide == b.slide && a.places == b.places && a.before == b.before && a.lately?.doing == b.lately?.doing && a.lately?.words == b.lately?.words
        }

        var name: String { passage.map { "Bible reading, " + $0 } ?? now?.name ?? "nothing yet" }
    }

    /// What someone can be doing as they speak.
    enum Doing: String, CaseIterable {
        case praying, preaching, talking, directing, singing, point, turning, mentioning
    }

    struct Request { let question: String; let rule: String; let examples: [(said: String, answer: String)]; let limit: Int }
    typealias Ask = (Request) async throws -> String

    /// What the AI made of the words, and how it got there, for the log.
    struct Reading { var doing: Doing; var answer = DirectorMindAnswer(); var steps: [String] = []
        /// The one command of an AI that has read the whole service.
        var order: ServiceScript.Order? = nil
    }

    static func answer(_ said: String, _ moment: Moment, ask: Ask) async throws -> Reading {
        var steps: [String] = []
        // Words that are written in the service are looked at first, because a song that nobody announced sounds like talk.
        if let (part, place) = heardIn(moment, songs: true) {
            let isIt = yes(try await ask(areItsWords(part, place.line, said, moment)))
            steps.append("words of \(part.name) (\(String(format: "%.1f", place.evidence))): \(isIt ? "yes" : "no")")
            if isIt { return Reading(doing: .singing, answer: .init(action: "item", target: "\(part.number)", slideID: place.slideID, sure: true, why: "its words were heard"), steps: steps) }
        }
        let doing = Self.doing(try await ask(whatTheyAreDoing(said, moment)))
        steps.append(doing.rawValue)
        var answer = DirectorMindAnswer()
        switch doing {
        // Someone who calls for a song by its name is often taken to be singing it.
        case .directing where !moment.others.isEmpty, .singing where !moment.others.isEmpty:
            let named = item(try await ask(whereTo(said, moment)), moment.others, after: moment.now?.number, why: "the speaker is starting it")
            if let part = moment.others.first(where: { "\($0.number)" == named.target }) {
                // A wrong move is worse than a late one, so it is asked once more, about that part alone.
                let isSure = yes(try await ask(isStarting(part, said)))
                steps.append("starting \(part.name): \(isSure ? "yes" : "no")")
                if isSure { answer = named }
            }
        case .point: answer = slide(try await ask(whichSlide(said, moment)), moment)
        case .turning, .mentioning: answer = passage(try await ask(whichPassage(said, moment)), isAsked: doing == .turning)
        default: break
        }
        if answer.action == "none", doing != .praying, doing != .point, let part = named(said, moment) {
            let isSure = yes(try await ask(isStarting(part, said)))
            steps.append("starting \(part.name): \(isSure ? "yes" : "no")")
            if isSure { answer = .init(action: "item", target: "\(part.number)", sure: true, why: "the speaker gave its title") }
        }
        if answer.action == "none", doing != .praying, let (index, line) = comingSlide(said, moment) {
            let isThere = yes(try await ask(hasComeTo(line, said, moment)))
            steps.append("slide “\(line)”: \(isThere ? "yes" : "no")")
            if isThere { answer = .init(action: "slide", target: "\(index + 1)", sure: true, why: "the speaker came to it") }
        }
        if answer.action == "none", doing != .point, doing != .turning, let (part, slideID, line) = mayHaveBegun(doing, said, moment) {
            var hasBegun = yes(try await ask(self.hasBegun(part, line, doing, said, moment)))
            // Warm words about church sound like prayer, so before a prayer nobody announced it asks who they are said to.
            if hasBegun, doing == .praying { hasBegun = yes(try await ask(isToGod(said))) }
            steps.append("\(part.name) has begun: \(hasBegun ? "yes" : "no")")
            // Passing over a part that hasn't happened yet is only a guess.
            if hasBegun { answer = .init(action: "item", target: "\(part.number)", slideID: slideID, sure: part == moment.coming.first, why: "it has begun") }
        }
        return Reading(doing: doing, answer: answer, steps: steps)
    }

    private static func yes(_ reply: String) -> Bool { HeardWords.split(reply).first == "yes" }

    // MARK: What nobody announced

    /// A part whose own words may just have been heard. The next one needs a few of them, any other needs a good run, and
    /// so does any while someone preaches, because preachers quote songs.
    static func heardIn(_ moment: Moment, songs: Bool) -> (Moment.Part, ServiceKnowledge.Place)? {
        let next = moment.coming.first { $0.isWords == songs }
        for place in moment.places {
            guard let part = moment.others.first(where: { $0.number == place.part }), part.isWords == songs, songs || part == moment.coming.first else { continue }
            if place.evidence >= (part == next ? 2.6 : 4.2) + (moment.now?.nature == .sermon ? 1.2 : 0) { return (part, place) }
        }
        return nil
    }

    /// The part to ask about when the speaker has been doing for a while what people do there.
    static func mayHaveBegun(_ doing: Doing, _ said: String, _ moment: Moment) -> (part: Moment.Part, slideID: String?, line: String)? {
        let words = HeardWords.split(said).count + (moment.lately.map { $0.doing == doing ? $0.words : 0 } ?? 0)
        let now = moment.now?.nature, coming = moment.coming.prefix(3)
        switch doing {
        case .praying where now != .prayer:
            guard let part = coming.first(where: { $0.nature == .prayer }) else { break }
            // In a song or a sermon people often pray for a sentence or two.
            if words >= (part == coming.first && moment.now?.isWords != true && now != .sermon ? 6 : 25) { return (part, nil, "") }
        case .preaching where now != .sermon:
            if let part = coming.first, part.nature == .sermon, words >= 60 { return (part, nil, "") }
        default: break
        }
        return heardIn(moment, songs: false).map { ($0.0, $0.1.slideID, $0.1.line) }
    }

    /// A sermon still to come whose whole title was just said, as in "I want to talk about walking on water".
    static func named(_ said: String, _ moment: Moment) -> Moment.Part? {
        let said = HeardWords.normalized(said)
        return moment.coming.first { part in
            let title = HeardWords.normalized(part.title)
            return part.nature == .sermon && title.count > 1 && said.indices.contains { said[$0...].starts(with: title) }
        }
    }

    /// A later slide of what is up whose words were just said, such as a point the preacher doesn't number.
    static func comingSlide(_ said: String, _ moment: Moment) -> (index: Int, line: String)? {
        guard let now = moment.slide else { return nil }
        let later = moment.slides.enumerated().filter { $0.offset > now }.map { (id: $0.element, part: $0.offset + 1, words: HeardWords.split($0.element)) }
        guard !later.isEmpty, let place = ServiceKnowledge(parts: [], slides: later).places(of: HeardWords.normalized(said), besides: nil).first, place.evidence >= 2.2 else { return nil }
        return (place.part - 1, place.slideID)
    }

    static func hasComeTo(_ line: String, _ said: String, _ moment: Moment) -> Request {
        func about(_ line: String, _ said: String) -> String { "The next slide says: \(line)\nThe speaker says: \"\(said)\"\nIs the speaker saying what is on that slide?" }
        return Request(question: about(line, said), rule: "Answer yes when the speaker now says what the slide says, even in a slightly different way. Answer no when they only use some of its words to say something else.",
                       examples: [
                        (about("2 he came to himself", "and the bible says that boy came to himself"), "yes"), (about("3 his father ran to him", "he thought about his father every night"), "no"),
                        (about("picnic friday at noon", "we have a picnic on friday at noon"), "yes"), (about("3 his father ran to him", "look at somebody and say his father ran"), "yes"),
                        (about("2 he came to himself", "nobody came to help him when the money was gone"), "no")
                       ], limit: 3)
    }

    static func areItsWords(_ part: Moment.Part, _ line: String, _ said: String, _ moment: Moment) -> Request {
        func about(_ now: String, _ part: String, _ line: String, _ said: String) -> String { "Happening now: \(now)\n\(part) has the words: \(line)\nHeard: \"\(said)\"\nIs this \(part)?" }
        let song = "Blessed Assurance (song)", line1 = "blessed assurance jesus is mine o what a foretaste of glory"
        return Request(question: about(moment.name, part.name, line, said),
                       rule: "Someone at a microphone in church either sings or reads the words that are written, or talks. A machine wrote down what it heard and mishears some words. Answer yes when what was heard follows the written words. Answer no when the speaker talks, prays or preaches and only uses some of the same words.",
                       examples: [
                        (about("Greeting", song, line1, "blessed insurance jesus is mine oh what a four taste"), "yes"),
                        (about("Intercession", song, line1, "lord we thank you for the blessed assurance that you are ours"), "no"),
                        (about("Greeting", "Psalm 100 (reading)", "make a joyful noise unto the lord all ye lands", "make a joyful noise to the lord all you lands"), "yes"),
                        (about("The Lost Son (sermon)", song, line1, "that song says blessed assurance jesus is mine and i want to ask you is he yours"), "no"),
                        (about("Offering", song, "this is my story this is my song", "this is my story this is my song praising my savior"), "yes"),
                        (about("Greeting", song, "this is my story this is my song", "let me tell you my story this morning"), "no")
                       ], limit: 3)
    }

    static func isToGod(_ said: String) -> Request {
        func about(_ said: String) -> String { "The speaker says: \"\(said)\"\nAre these words said to God?" }
        return Request(question: about(said), rule: "Someone speaks in church. Answer yes when they are talking to God, as in a prayer. Answer no when they are talking to the people, even about God or about how they feel.",
                       examples: [
                        (about("god we need you today heal the sick"), "yes"), (about("it is a blessing to look out and see this room full"), "no"), (about("we thank you for another day and we ask you to be with us"), "yes"),
                        (about("god has been so good to my family this year"), "no"), (about("touch every home and every hospital bed"), "yes"), (about("my heart is full this morning just looking at you all"), "no"), (about("we lift up your name"), "yes")
                       ], limit: 3)
    }

    static func hasBegun(_ part: Moment.Part, _ line: String, _ doing: Doing, _ said: String, _ moment: Moment) -> Request {
        func about(_ now: String, _ part: String, _ note: String, _ line: String, _ doing: String, _ said: String) -> String {
            "On the screens: \(now)\nStill to come: \(part)" + (note.isEmpty ? "" : "\nNote: \(note)") + (line.isEmpty ? "" : "\nIts words: \(line)") + "\nThe speaker is \(doing): \"\(said)\"\nHas \(part) begun?"
        }
        let long = [moment.before, said].filter { !$0.isEmpty }.joined(separator: " ")
        return Request(question: about(moment.name, part.name, part.note.isEmpty && !part.shows.isEmpty ? "its picture shows \(part.shows)" : part.note, line, doing.rawValue, long),
                       rule: "A live church service. Nobody announces every part. Say whether the part still to come has already begun, from what the speaker is doing. Answer no when what they say still belongs to what is on the screens.",
                       examples: [
                        (about("Greeting", "Intercession", "", "", "praying", "father we come before you this morning we lift up your name"), "yes"),
                        (about("Offering", "Intercession", "", "", "praying", "lord multiply this seed and bless the hands that gave it"), "no"),
                        (about("The Lost Son (sermon)", "Closing Prayer", "", "", "praying", "lord help me to say this the right way"), "no"),
                        (about("Blessed Assurance (song)", "Morning Prayer", "", "", "praying", "god we need you today heal the sick comfort the ones who mourn and touch every family"), "yes"),
                        (about("Communion", "Dismissal", "", "picnic friday at noon", "talking", "the picnic is this friday at noon bring a dish"), "yes"),
                        (about("Greeting", "The Lost Son (sermon)", "", "", "preaching", "there was a man who had two sons and the younger one asked for his share and he left home"), "yes"),
                        (about("Offering", "The Lost Son (sermon)", "", "", "preaching", "my mother always gave her tithe first and we never went hungry so give with a glad heart"), "no"),
                        (about("Offering", "Dismissal", "", "picnic friday at noon", "talking", "you can give on friday too the office is open until noon"), "no")
                       ], limit: 3)
    }

    /// Asked once for each part, when the service is read, so nothing has to be worked out as it happens.
    static func whatPeopleDo(in part: Moment.Part) -> Request {
        func about(_ title: String, _ words: String) -> String { "Title: \(title)\nFirst words: \(words.isEmpty ? "none" : words)" }
        return Request(question: about(part.title, part.firstWords.isEmpty && !part.shows.isEmpty ? "none, a picture of \(part.shows)" : part.firstWords), rule: "A part of a church service. Say in one word what people do in it: prayer when it is a time of praying, sermon when someone preaches, song when they sing, reading when the Bible is read, or other.",
                       examples: [(about("Intercession", "pray for our city"), "prayer"), (about("Greeting", "good to see you"), "other"), (about("Offering", "ways to give"), "other"), (about("The Word", "pastor james"), "sermon"), (about("Communion", "do this in remembrance"), "other"),
                                  (about("Altar Ministry", "come forward"), "other"), (about("Moment of Prayer", ""), "prayer"), (about("Dismissal", "picnic friday at noon"), "other"), (about("Invocation", ""), "prayer"), (about("Psalm 100", "make a joyful noise"), "reading"), (about("Hands Together", "none, a picture of a woman kneeling"), "prayer"), (about("Praise and Worship", ""), "song")], limit: 4)
    }

    static func nature(_ part: Moment.Part) -> Moment.Nature? {
        switch part.kind { case .song: .song; case .scripture: .reading; default: part.nature }
    }

    /// What people do in an item, by its kind and title. A prayer, a welcome and a sermon are all presentations, so the
    /// kind alone would make every one of them a sermon.
    static func plainNature(_ item: ServiceItem) -> Moment.Nature? {
        switch item.kind {
        case .song: .song
        case .scripture: .reading
        case .announcement: plainNature(named: item.title) ?? .other
        // Several slides that nothing else is known about are a message with its points.
        case .message: plainNature(named: item.title) ?? (item.slides.filter { !$0.isDisabled }.count >= 3 ? .sermon : nil)
        }
    }

    /// What a title says by itself, or nil when it doesn't.
    static func plainNature(named title: String) -> Moment.Nature? {
        let words = Set(HeardWords.split(title))
        if !words.isDisjoint(with: ["prayer", "prayers", "pray", "praying", "intercession", "invocation", "benediction"]) { return .prayer }
        if !words.isDisjoint(with: ["sermon", "preaching", "homily"]) || words == ["the", "word"] || words == ["message"] || words == ["the", "message"] { return .sermon }
        let other: Set = ["welcome", "giving", "offering", "tithes", "tithe", "announcements", "announcement", "altar", "communion", "dismissal", "testimony", "testimonies", "greeting", "invitation", "praise", "baptism", "offertory"]
        return words.isDisjoint(with: other) ? nil : .other
    }

    static func nature(_ reply: String) -> Moment.Nature { HeardWords.split(reply).first.flatMap(Moment.Nature.init(rawValue:)) ?? .other }

    // MARK: What they are doing

    static let kinds = "praying (talking to God), preaching (teaching, stories, memories), talking (greetings, encouragement, details), "
        + "directing (telling the people that another part of the service starts now), singing (the first words of a song), point (asking for a slide, or starting the next sermon point), "
        + "turning (asking people to open a Bible passage) or mentioning (naming a Bible passage in passing)"

    private static func heard(_ now: String, _ said: String) -> String { "Happening now: \(now)\nThe speaker says: \"\(said)\"" }

    static func whatTheyAreDoing(_ said: String, _ moment: Moment) -> Request {
        var parts = moment.others
        if let now = moment.now { parts.insert(now, at: parts.firstIndex { $0.number > now.number } ?? parts.count) }
        let service = parts.isEmpty ? "" : "\nThe parts of this service: " + parts.map(\.name).joined(separator: ", ") + "."
        return Request(question: heard(moment.name, said),
                       rule: "A live church service. Say in one word what the speaker is doing: \(kinds). Words like give, praise, altar and prayer inside a prayer or a story are not directing." + service,
                       examples: examples.map { (heard($0.0, $0.1), $0.2.rawValue) }, limit: 5)
    }

    /// From another service: Greeting, Intercession, Offering, Communion, Blessed Assurance, The Lost Son and Dismissal.
    private static let examples: [(String, String, Doing)] = [
        ("Intercession", "lord we offer you our praise and our thanks", .praying),
        ("Greeting", "all right church we are going to go into intercession", .directing),
        ("Intercession", "you are our blessed assurance and we greet you holy spirit", .praying),
        ("Greeting", "bow your heads with me and lets intercede", .directing),
        ("The Lost Son (sermon)", "my daddy took up the offering for thirty years", .preaching),
        ("Offering", "it is time now for communion would the deacons come", .directing),
        ("Offering", "father multiply this seed in the name of jesus", .praying),
        ("The Lost Son (sermon)", "point number two he came to himself", .point),
        ("The Lost Son (sermon)", "that boy was hungry and he was a long way from home", .preaching),
        ("The Lost Son (sermon)", "turn with me to romans chapter eight verse one", .turning),
        ("Greeting", "put your hands together and tell somebody hello", .talking),
        ("Communion", "musicians come and give us blessed assurance", .directing),
        ("The Lost Son (sermon)", "as i finish the communion table is ready come and eat", .directing),
        ("Communion", "he broke the bread and gave it to his friends", .preaching),
        ("The Lost Son (sermon)", "give me the next slide", .point),
        ("The Lost Son (sermon)", "that reminds me of job chapter one when he lost everything", .mentioning),
        ("Communion", "before you go we have a dismissal word", .directing),
        ("Dismissal", "the picnic is friday and we will sing and take an offering", .talking),
        ("Offering", "lets pray", .directing),
        ("Greeting", "blessed assurance jesus is mine o what a foretaste", .singing),
        ("Communion", "let us go before the lord with a word of prayer", .directing),
        ("Greeting", "we will have a moment of prayer now", .directing),
        ("The Lost Son (sermon)", "can we just stop and pray right here", .directing),
        ("Communion", "come on do not be shy", .talking),
        ("Communion", "come on down to the front", .talking),
        ("Greeting", "get your bibles and go to the book of acts", .turning),
        ("Greeting", "please stand for the reading of the word from ruth chapter one", .turning),
        ("Greeting", "come on the bible declares in psalm one fifty let everything that has breath praise the lord", .mentioning),
        ("Dismissal", "the sign up table is outside by the front door", .talking),
        ("Offering", "you can send your offering from your phone", .talking),
        ("The Lost Son (sermon)", "the father is calling you to come back home", .preaching),
        ("Greeting", "get on your feet lets sing blessed assurance", .directing),
        ("Greeting", "i am so glad you are here this morning", .talking),
        ("Intercession", "amen now turn to the word my sermon is the lost son", .directing),
        ("The Lost Son (sermon)", "the first thing i want you to see is he left home", .point),
        ("The Lost Son (sermon)", "and my last point his father ran to him", .point),
        ("The Lost Son (sermon)", "lets pray", .directing),
        ("Blessed Assurance (song)", "lets go into intercession", .directing),
        ("Greeting", "the lord is good and his mercy is forever", .talking)
    ]

    /// Anything it doesn't know is only talk.
    static func doing(_ reply: String) -> Doing {
        let word = HeardWords.split(reply).first ?? ""
        return Doing.allCases.first { word.hasPrefix($0.rawValue) } ?? .talking
    }

    // MARK: Where they are going

    private static func list(_ parts: [String], _ said: String) -> String { "Parts: \((parts + ["none"]).joined(separator: ", "))\nThe speaker says: \"\(said)\"" }

    static func whereTo(_ said: String, _ moment: Moment) -> Request {
        // Each example has its own list, so a name from one isn't given as an answer here.
        Request(question: list(moment.others.map(\.name), said),
                rule: "Name the part of the service the speaker is starting now. Answer with one part from the list, or none when they start none of them.",
                examples: [
                    (list(["Greeting", "Intercession", "Tithes", "Communion"], "bow your heads and lets go before the lord"), "Intercession"),
                    (list(["Communion", "Seed Offering", "Blessed Assurance (song)"], "it is time to give our tithes"), "Seed Offering"),
                    (list(["Intercession", "The Lost Son (sermon)", "Dismissal"], "turn to the word i want to talk about a boy who left home"), "The Lost Son (sermon)"),
                    (list(["Welcome", "Offering", "Communion"], "god is so good"), "none"),
                    (list(["Offering", "Morning Prayer", "Blessed Assurance (song)"], "lets pray"), "Morning Prayer"),
                    (list(["Offering", "Blessed Assurance (song)", "Dismissal"], "musicians come and give us blessed assurance"), "Blessed Assurance (song)"),
                    (list(["Greeting", "Blessed Assurance (song)"], "stay right where you are"), "none")
                ], limit: 24)
    }

    static func isStarting(_ part: Moment.Part, _ said: String) -> Request {
        func about(_ part: String, _ said: String) -> String { "The speaker says: \"\(said)\"\nDo these words start or call for \(part)?" }
        return Request(question: about(part.name, said), rule: "A live church service. Answer yes when the speaker's words start that part of the service or call for it now, even in other words. Answer no when they only encourage people, pray, give information or tell a story.",
                       examples: [
                        (about("Intercession", "bow your heads and lets pray"), "yes"), (about("Dismissal", "stay right where you are"), "no"), (about("Offering", "get your tithes and your seed ready"), "yes"),
                        (about("Offering", "you can send your offering from your phone"), "no"), (about("Blessed Assurance (song)", "musicians come and give us blessed assurance"), "yes"), (about("The Lost Son (sermon)", "the father is calling you to come home"), "no"),
                        (about("The Lost Son (sermon)", "open your hearts my message is the lost son"), "yes"), (about("Communion", "before we go lets share the bread"), "yes"), (about("Greeting", "somebody clap your hands"), "no"),
                        (about("Greeting", "come on down come on"), "no"), (about("Blessed Assurance (song)", "we sing to you father for the blessed assurance you gave us"), "no"),
                        (about("Rock of Ages (song)", "stand up and lets sing rock of ages"), "yes"), (about("Rock of Ages (song)", "choir lets have rock of ages"), "yes")
                       ], limit: 3)
    }

    /// Reads the answer against the service's own parts. Anything that isn't one of them is nothing to do. Of two with one
    /// name, such as two prayers, it is the next one still to come.
    static func item(_ reply: String, _ parts: [Moment.Part], after now: Int?, why: String) -> DirectorMindAnswer {
        let said = HeardWords.split(reply)
        let named = parts.filter { HeardWords.split($0.name) == said || HeardWords.split($0.title) == said }
        guard !said.isEmpty, let part = named.first(where: { $0.number > now ?? 0 }) ?? named.first else { return .init() }
        return .init(action: "item", target: "\(part.number)", sure: true, why: why)
    }

    // MARK: Slides

    /// Slides are lettered for the AI, because a sermon's points have numbers of their own.
    private static func letter(_ index: Int) -> String { String(UnicodeScalar(UInt8(65 + index % 26))) }

    static func whichSlide(_ said: String, _ moment: Moment) -> Request {
        func list(_ slides: [String], _ now: Int?, _ said: String) -> String {
            (slides.isEmpty ? "" : "Slides:\n" + slides.enumerated().map { "Slide \(letter($0.offset)): \($0.element)" + ($0.offset == now ? " (on now)" : "") }.joined(separator: "\n") + "\n") + "The speaker says: \"\(said)\""
        }
        let sermon = ["the lost son", "1 he left home", "2 he came to himself", "3 his father ran to him"]
        return Request(question: list(moment.slides, moment.slide, said),
                       rule: "Say which slide the speaker wants now: its letter, or next, previous, undo to put back what was up before, or none.",
                       examples: [
                        (list(sermon, 0, "the first thing i want you to see is he left home"), "B"), (list(sermon, 1, "next slide please"), "next"), (list(sermon, 1, "my second point he came to himself"), "C"),
                        (list(sermon, 2, "back up a slide"), "previous"), (list(sermon, 1, "number three his father ran"), "D"), (list(sermon, 2, "no put that back up"), "undo"),
                        (list([], nil, "go to the next one"), "next"), (list(sermon, 3, "give me slide two"), "B"), (list(sermon, 2, "that is the point of the story"), "none")
                       ], limit: 6)
    }

    static func slide(_ reply: String, _ moment: Moment) -> DirectorMindAnswer {
        let word = HeardWords.split(reply).first { $0 != "slide" } ?? "", why = "the speaker asked for it"
        switch word {
        case "next": return .init(action: "next_slide", sure: true, why: why)
        case "previous": return .init(action: "previous_slide", sure: true, why: why)
        case "undo": return .init(action: "go_back", sure: true, why: why)
        default:
            guard let index = moment.slides.indices.first(where: { letter($0).lowercased() == word }), index != moment.slide else { return .init() }
            return .init(action: "slide", target: "\(index + 1)", sure: true, why: "the speaker came to it")
        }
    }

    // MARK: The Bible

    static func whichPassage(_ said: String, _ moment: Moment) -> Request {
        func open(_ passage: String?, _ said: String) -> String { "Open now: \(passage ?? "nothing")\nThe speaker says: \"\(said)\"" }
        return Request(question: open(moment.passage, said), rule: "Write the Bible passage the speaker names, as book, chapter and verses. Write only the book when they name no chapter, and none when they name no passage.",
                       examples: [
                        (open(nil, "turn to first peter two nine"), "1 Peter 2:9"), (open(nil, "get your bibles and go to acts"), "Acts"), (open("Romans 8:1", "drop down to verse nine"), "Romans 8:9"),
                        (open(nil, "our reading is psalm twenty three verses one through four"), "Psalms 23:1-4"), (open(nil, "open the word with me"), "none"), (open("Acts 2:1", "we are in the book of ruth chapter one starting at verse sixteen"), "Ruth 1:16")
                       ], limit: 14)
    }

    /// A passage only named in passing is offered, and left alone when nobody answers.
    static func passage(_ reply: String, isAsked: Bool) -> DirectorMindAnswer {
        let line = reply.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !line.isEmpty, line.lowercased() != "none" else { return .init() }
        let hasChapter = HeardWords.split(line).dropFirst().contains { Int($0) != nil }
        guard hasChapter || isAsked else { return .init() }
        return .init(action: hasChapter ? "passage" : "bible", target: line, sure: isAsked, why: isAsked ? "the speaker turned to it" : "the speaker named it")
    }
}

/// One thing to do, as the AI understood it.
struct DirectorMindAnswer: Equatable {
    var action = "none"
    var target = ""
    /// The slide of that item its words were on.
    var slideID: String?
    var sure = false
    var why = ""
}
