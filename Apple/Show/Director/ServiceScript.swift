import Foundation

/// The whole service written out for Director's AI: every part in its order, what it is, and what every slide says or its
/// picture shows. The AI reads it once, then is given the words as they are heard and answers with one command (Jerry,
/// December 2026). It is for an AI with room for all of it. The computer's own is asked in small steps instead
/// (DirectorTalk), because given all of this at once it went to the wrong place far more often.
struct ServiceScript: Equatable {
    struct Slide: Equatable {
        let id: String
        let section: String
        let words: String
        /// What its picture shows, where it has no words.
        let shows: String
    }

    struct Item: Equatable {
        let id: String
        let title: String
        let kind: ItemKind
        /// What it is, in a word or two, such as song or prayer.
        let purpose: String
        let note: String
        /// Every slide, so its number is the one the operator sees. A disabled one has no words here and is never shown.
        let slides: [Slide?]
    }

    let items: [Item]

    init(_ items: [ServiceItem] = [], pictures: SlidePictures = SlidePictures(), purpose: (Int) -> String? = { _ in nil }) {
        self.items = items.enumerated().map { index, item in
            Item(id: item.id, title: item.title, kind: item.kind, purpose: purpose(index) ?? Self.plainPurpose(item), note: HeardWords.split(item.notes ?? "").prefix(24).joined(separator: " "),
                 slides: item.slides.map { slide in
                    guard !slide.isDisabled else { return nil }
                    let label = ["", "slide", "title", "title slide"].contains(slide.label.lowercased()) || SlidePictures.isFileName(slide.label) ? "" : slide.label
                    return Slide(id: slide.id, section: label, words: slide.text.split(whereSeparator: \.isWhitespace).joined(separator: " "), shows: pictures.shows(slide) ?? "")
                 })
        }
    }

    private static func plainPurpose(_ item: ServiceItem) -> String {
        switch DirectorTalk.plainNature(item) {
        case .song: "song"
        case .reading: "Bible reading"
        case .prayer: "prayer"
        case .sermon: "sermon"
        default: ServicePurpose.plain(item)?.words ?? "other"
        }
    }

    // MARK: Slides by name

    /// Parts have letters and slides have numbers, A to Z and then AA, so a preacher's "point two" is never taken for the
    /// second part.
    static func letter(_ index: Int) -> String {
        let last = String(UnicodeScalar(UInt8(65 + index % 26)))
        return index < 26 ? last : letter(index / 26 - 1) + last
    }

    /// "D2", the second slide of the fourth part.
    func name(of slideID: String?) -> String? {
        guard let slideID else { return nil }
        for (index, item) in items.enumerated() {
            if let place = item.slides.firstIndex(where: { $0?.id == slideID }) { return Self.letter(index) + "\(place + 1)" }
        }
        return nil
    }

    /// The slide "D2" names, or the first one of the part "D" names.
    func slide(_ name: String) -> (item: Item, slide: Slide)? {
        let letters = name.uppercased().prefix { $0.isLetter }, rest = name.dropFirst(letters.count)
        guard let index = items.indices.first(where: { Self.letter($0) == letters }) else { return nil }
        let item = items[index]
        guard !rest.isEmpty else { return item.slides.lazy.compactMap { $0 }.first.map { (item, $0) } }
        guard let number = Int(rest), item.slides.indices.contains(number - 1), let slide = item.slides[number - 1] else { return nil }
        return (item, slide)
    }

    /// Whether a slide is the last one of its part.
    func isLast(_ slideID: String?) -> Bool { slideID != nil && items.contains { $0.slides.last { $0 != nil }??.id == slideID } }

    /// Whether an AI that says "praying" heard a blessing on the way out, which is said to the people and not to God: there
    /// isn't a word to God in it, and it is sure that the next part has begun.
    func isBlessing(_ order: Order, _ said: [String], at slideID: String?) -> Bool {
        guard order.doing == .praying, order.isSure, case .go(let name) = order.command, let to = slide(name), PrayerWatch.signs(in: HeardWords.normalized(said)) == 0,
              let now = items.firstIndex(where: { $0.slides.contains { $0?.id == slideID } }), let next = items.firstIndex(where: { $0.id == to.item.id }) else { return false }
        return next == now + 1
    }

    /// Whether an answer agrees with what the rules spotted: the part it takes the service to, or that someone is praying.
    func confirms(_ order: Order, item: String, slideID: String, isPrayer: Bool, at up: String?) -> Bool {
        if isPrayer, order.doing == .praying { return true }
        return switch order.command {
        case .go(let name): slide(name).map { $0.item.id == item && order.isSure } ?? false
        case .next: up.flatMap(after) == slideID
        default: false
        }
    }

    /// The slide a person would see after this one, in the order they are written.
    func after(_ slideID: String) -> String? {
        let all = items.flatMap { $0.slides.compactMap { $0?.id } }
        return all.firstIndex(of: slideID).flatMap { all.indices.contains($0 + 1) ? all[$0 + 1] : nil }
    }

    // MARK: Written out

    /// The script, with slides cut to so many words when the AI has little room.
    func text(words limit: Int? = nil) -> String {
        items.enumerated().map { index, item in
            var lines = ["\(Self.letter(index)). \(item.title) [\(item.purpose)]" + (item.note.isEmpty ? "" : " note: \(item.note)")]
            for (place, slide) in item.slides.enumerated() {
                guard let slide else { continue }
                lines.append(" \(Self.letter(index))\(place + 1) " + (slide.section.isEmpty ? "" : "(\(slide.section)) ") + Self.said(slide, limit))
            }
            return lines.joined(separator: "\n")
        }.joined(separator: "\n")
    }

    /// The most of it that fits in so many characters.
    func text(fitting room: Int) -> String {
        for limit in [nil, 30, 18, 12, 8, 5] {
            let text = text(words: limit)
            if text.count <= room { return text }
        }
        // Too many slides even so: the parts, with the first words of each.
        return String(items.enumerated().map { index, item in "\(Self.letter(index)). \(item.title) [\(item.purpose)] " + (item.slides.lazy.compactMap { $0 }.first.map { Self.said($0, 8) } ?? "") }.joined(separator: "\n").prefix(room))
    }

    private static func said(_ slide: Slide, _ limit: Int?) -> String {
        guard !slide.words.isEmpty else { return slide.shows.isEmpty ? "(a picture)" : "(picture: \(slide.shows))" }
        guard let limit else { return slide.words }
        let words = slide.words.split(separator: " ")
        return words.prefix(limit).joined(separator: " ") + (words.count > limit ? "…" : "")
    }

    // MARK: Asking

    /// Where the service is as the words are read.
    struct Moment: Equatable {
        /// The slide that is up.
        var up: String?
        /// The Bible passage that is up.
        var passage: String?
        /// Where the service was when the slide was cleared, or a welcome put up, for a prayer. `up` is then the welcome.
        var waitingAt: String?
        var shown: Set<String> = []
        /// What was said just before, and the words to answer about.
        var before = ""
        var said = ""
        /// Director follows only this part, so it may not go to another.
        var staysHere = false
    }

    func question(_ moment: Moment) -> String {
        var lines: [String] = []
        func describe(_ id: String) -> String { name(of: id).flatMap { name in slide(name).map { "\(name) (\($0.item.title), \($0.item.purpose)): " + Self.said($0.slide, 40) } } ?? "nothing" }
        if let passage = moment.passage { lines.append("ON SCREEN: the Bible, \(passage)" + (moment.up.flatMap(name).map { ". The service is at \($0)" } ?? "")) }
        else if let waiting = moment.waitingAt { lines.append("ON SCREEN: " + (moment.up.map { describe($0) + ", put up while someone prays." } ?? "nothing, the slide was cleared.") + " The service was at " + describe(waiting)) }
        else { lines.append("ON SCREEN: " + (moment.up.map(describe) ?? "nothing yet")) }
        if let next = (moment.waitingAt ?? moment.up).flatMap(after) { lines.append("AFTER IT: " + describe(next)) }
        let been = items.enumerated().filter { $0.element.slides.contains { $0.map { moment.shown.contains($0.id) } ?? false } }.map { Self.letter($0.offset) }
        if !been.isEmpty { lines.append("PARTS THAT HAVE BEEN UP: " + been.joined(separator: ", ")) }
        if moment.staysHere { lines.append("Stay within this part.") }
        if !moment.before.isEmpty { lines.append("HEARD BEFORE, already dealt with: " + moment.before) }
        lines.append("JUST HEARD: " + moment.said)
        return lines.joined(separator: "\n")
    }

    /// What the AI is told before it reads the script. These are how a service works, and never a church's own words.
    static let rule = """
    You run the slides of a live church service. You have the whole service below: its parts, each with a letter, and their numbered slides. You are given the words just heard in the room, over and over. A machine writes them down and mishears some. Each time answer with one line: one word for what the speaker is doing, then one command.

    What they are doing: singing, reading, praying, preaching, talking, announcing or directing. Directing is only when they tell people, the band or the operator what happens now.

    Commands:
    stay = leave the screens alone. This is the right answer most of the time.
    next = the slide after this one. back = the slide before it.
    go D = start part D. go D2 = show slide 2 of part D.
    bible John 3:16-18 = show a passage from the Bible. bible Ruth = only the book was named.
    clear = take the slide down. Only when they ask for it.
    Put ? after the command when it is likely but you aren't sure, such as go E?

    How a service works:
    - It goes in order. The part that comes next needs only a sign that it has begun. A part further on needs its title, its own words or a plain announcement. Don't go back to a part that has been up unless someone calls for it.
    - People often begin a part without announcing it. When what they do now fits the next part and no longer fits this one, go there: someone telling what God did for them when a testimony is next, greeting visitors when a welcome is next, sending people home when a dismissal is next. A blessing said over the people, such as "may the Lord bless you and keep you", is the dismissal and not a prayer.
    - Asking people to come to the altar, to be saved or to join the church is the altar call. Go to it from the sermon, even past a song.
    - A song begins with its own words. Calling people to stand, clap or sing before it is stay, and so is "amen" or "bless the reading of the word" after a part.
    - PRAYING: words to God are never directions, whatever titles are in them. When someone begins to pray, or tells everyone to pray now, go to a prayer slide further on in this part, or else to the first prayer among the next three parts, even past parts that were skipped. If there is none, stay. When the part that is up is a prayer already, stay until the prayer is over, and then wait for what comes next to begin.
    - NEXT and BACK are commands only when they are said to the operator: alone, or right after a slide was read, as in "the heavens and the earth. next". In a story they mean nothing: "next a man came up to me", "if you go back a year".
    - PREACHING: stories, memories, quoted songs and Bible verses told in passing change nothing. Go to a point's slide when the preacher states that point, numbered or not. Don't leave the sermon until something else has plainly begun.
    - SINGING: show the slide that has the words being sung now. When they are on the last words of the slide, answer next. Between the lines leaders talk and shout praise: stay. When a leader calls for a part, such as "back to the chorus", go to its first slide. When the words of another song are sung, go to the slide that has them.
    - READING: when the words on the slide have all been read, answer next.
    - ANNOUNCING: each slide is about one thing. Details of the one that is up change nothing. When they start on the thing another slide of this part is about, go to that slide.
    - Mentioning a thing isn't starting it. "We will take the offering later" and "I prayed all night" are stay.
    - THE BIBLE: people who read from it say where they are reading. Show a passage when someone names the book and sends people there or is about to read it: "turn to", "open your Bibles", "stand for the reading", "we will be reading from", "our scripture comes from", "let me read my scripture". While someone preaches or reads, "for the Bible says in first Peter two" is enough. "Corinthians thirteen" or "Peter one", with no first or second, means the first of them. A reading that is a part of the service is shown by going to that part.
    - QUOTING the Bible is stay, and people quote it all the time: a verse said from memory, "the Bible says we are a chosen people", a psalm shouted while people praise or before a song even when its number is said, and a preacher's shouting. Never name a passage yourself because you know where a verse is from.
    - "Put it on the screens for me", or anything like it, is a command to you: show what they just named or quoted.
    """

    /// Lines answered as they should be, made from the service's own parts, because a small AI follows examples far better
    /// than rules.
    func examples() -> [(said: String, answer: String)] {
        var examples: [(String, String)] = []
        func add(_ up: Int, _ said: String, _ answer: String) {
            guard items.indices.contains(up), let on = slide(Self.letter(up)) else { return }
            examples.append((question(Moment(up: on.slide.id, shown: Set(items.prefix(up + 1).flatMap { $0.slides.compactMap { $0?.id } }), said: said)), answer))
        }
        let talked = items.indices.filter { items[$0].kind == .message || items[$0].kind == .announcement }
        let prayer = items.firstIndex { $0.purpose == "prayer" }, sermon = items.indices.last { items[$0].purpose == "sermon" }, song = items.firstIndex { $0.kind == .song && $0.slides.count > 1 }
        if let first = talked.first {
            add(first, "it is so good to see everybody in the house of the lord this morning", "talking stay")
            add(first, "they that wait upon the lord shall renew their strength put it on the screens for me", "directing bible Isaiah 40:31")
            add(first, "come on the bible declares in psalm one fifty let everything that has breath praise the lord", "talking stay")
            if let to = talked.first(where: { $0 > first + 1 && items[$0].purpose != "prayer" }) { add(to - 1, "all right it is time now for \(items[to].title.lowercased())", "directing go \(Self.letter(to))") }
        }
        if let prayer { if prayer > 0 { add(prayer - 1, "father we thank you for this day and we come before you", "praying go \(Self.letter(prayer))") }; add(prayer, "lord we give you praise and we lift up our offering to you", "praying stay") }
        if let sermon {
            add(sermon, "and next a man came up to me and he said if you go back ten years you would not know me", "preaching stay")
            if items[sermon].slides.count > 1 { add(sermon, "can i have the next slide", "directing next") }
            add(sermon, "turn with me to romans chapter eight verse one", "directing bible Romans 8:1")
            add(sermon, "for the bible says in second timothy one and seven", "preaching bible 2 Timothy 1:7")
            add(sermon, "the bible says he will never leave you nor forsake you somebody ought to shout", "preaching stay")
        }
        if let song, let line = items[song].slides.compactMap({ $0 }).first?.words.split(separator: " ").prefix(9).joined(separator: " ").lowercased() {
            if song > 0 { add(song - 1, line, "singing go \(Self.letter(song))") }
            add(song, "come on church lift up your hands and give him praise", "talking stay")
        }
        if let first = talked.first(where: { $0 != sermon && items[$0].slides.count > 1 }) {
            add(first, "you can go back to your seats", "talking stay")
            // The last slide of an announcement, called by its own name or words.
            let slides = items[first].slides.enumerated().compactMap { place, slide in slide.map { (place, $0) } }
            if items[first].purpose == ServicePurpose.news.words, let last = slides.last, last.0 > 1 {
                let about = last.1.section.isEmpty ? last.1.words.split(separator: " ").prefix(5).joined(separator: " ") : last.1.section
                if !about.isEmpty { add(first, "and dont forget about \(about.lowercased())", "announcing go \(Self.letter(first))\(last.0 + 1)") }
            }
        }
        return examples
    }

    // MARK: Answers

    enum Doing: String, CaseIterable { case singing, reading, praying, preaching, talking, announcing, directing }

    struct Order: Equatable {
        enum Command: Equatable { case stay, next, back, clear, go(String), bible(String) }
        var doing: Doing?
        var command = Command.stay
        var isSure = true
    }

    /// Reads the AI's line. Anything it can't make out is stay.
    static func order(_ reply: String) -> Order {
        var order = Order()
        let line = reply.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let words = line.lowercased().replacingOccurrences(of: "→", with: " ").split { $0.isWhitespace || $0 == "," || $0 == "|" || $0 == "=" }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".:;\"“”*`-")) }
        order.isSure = !line.contains("?")
        for (index, word) in words.enumerated() {
            let word = word.replacingOccurrences(of: "?", with: "")
            if order.doing == nil, let doing = Doing(rawValue: word) { order.doing = doing; continue }
            switch word {
            case "stay": return order
            case "next": order.command = .next; return order
            case "back": order.command = .back; return order
            case "clear": order.command = .clear; return order
            case "go":
                // "go to part D2" as well as "go D2".
                let rest = words.dropFirst(index + 1).first { !["to", "part", "slide"].contains($0) }?.filter { $0.isNumber || $0.isLetter } ?? ""
                order.command = rest.isEmpty ? .stay : .go(rest)
                return order
            case "bible":
                let rest = words.dropFirst(index + 1).joined(separator: " ").replacingOccurrences(of: "?", with: "")
                order.command = rest.isEmpty ? .stay : .bible(rest)
                return order
            default: continue
            }
        }
        return order
    }
}

/// What a part that is only talked through is for, as far as a prayer is concerned: an announcement shouldn't stay up behind
/// one, and a welcome can take its place.
enum ServicePurpose: String {
    case welcome, news, other

    var words: String { switch self { case .welcome: "welcome"; case .news: "announcements"; case .other: "other" } }

    private static let greets: Set<String> = ["welcome", "welcomes", "greeting", "greetings", "bienvenido", "bienvenidos", "bienvenida", "bienvenidas", "bienvenue", "bemvindo", "bemvindos", "willkommen"]
    private static let tells: Set<String> = ["announcement", "announcements", "news", "events", "event", "upcoming", "calendar", "bulletin", "anuncios", "avisos"]
    /// Parts of a service with a name of their own, which are neither.
    private static let others: Set<String> = ["giving", "offering", "offerings", "tithe", "tithes", "altar", "communion", "testimony", "testimonies", "invitation", "praise", "baptism", "offertory", "dismissal", "prayer", "worship"]

    /// What its title and kind say, or nil when only reading it would tell.
    static func plain(_ item: ServiceItem) -> ServicePurpose? {
        guard item.kind == .message || item.kind == .announcement else { return .other }
        let title = Set(HeardWords.split(item.title))
        if !title.isDisjoint(with: greets) || HeardWords.split(item.title).starts(with: ["good", "morning"]) { return .welcome }
        if !title.isDisjoint(with: tells) { return .news }
        return title.isDisjoint(with: others) ? nil : .other
    }

    /// Whether a slide greets people, such as Welcome to church.
    static func isWelcome(_ slide: StudioSlide) -> Bool { !Set(HeardWords.split(slide.text).prefix(8)).isDisjoint(with: greets) }

    /// The slide that can stand in for an announcement during a prayer: one that greets people, or else the first of a
    /// welcome. Never a song, a reading or the sermon, whatever words they have.
    static func welcome(in items: [ServiceItem], purpose: (ServiceItem) -> ServicePurpose?) -> (item: ServiceItem, slide: StudioSlide)? {
        let talked = items.filter { ($0.kind == .message || $0.kind == .announcement) && DirectorTalk.plainNature($0) != .sermon }
        for item in talked where purpose(item) == .welcome {
            let slides = item.slides.filter { !$0.isDisabled && !$0.isStageOnly }
            if let slide = slides.first(where: isWelcome) ?? slides.first { return (item, slide) }
        }
        return talked.lazy.compactMap { item in item.slides.first { !$0.isDisabled && !$0.isStageOnly && isWelcome($0) }.map { (item, $0) } }.first
    }

    /// Asked once for each part that its title doesn't settle, when the service is read.
    static func question(_ item: ServiceItem, pictures: SlidePictures) -> DirectorTalk.Request {
        func about(_ title: String, _ words: String) -> String { "Title: \(title)\nOn it: \(words)" }
        let words = item.slides.filter { !$0.isDisabled }.prefix(3).map { slide in pictures.shows(slide).map { "a picture of \($0)" } ?? HeardWords.split(slide.text).prefix(14).joined(separator: " ") }.joined(separator: ", ")
        return DirectorTalk.Request(question: about(item.title, words), rule: "A part of a church service. Say in one word what it is: welcome when it greets people as they come, news when it tells about an event, a date, a time or something to sign up for, or other for anything else.", examples: [
            (about("Hello", "we are glad you are here"), "welcome"), (about("Youth Night", "friday at seven in the gym bring a friend"), "news"), (about("Offering", "ways to give text or online"), "other"),
            (about("Picnic", "saturday june 4 at noon"), "news"), (about("The Lost Son", "he came to himself"), "other"), (about("Good to See You", "a picture of people smiling at a door"), "welcome"), (about("Food Drive", "bring cans to the lobby"), "news"), (about("Altar", "come forward"), "other")
        ], limit: 3)
    }

    init(reply: String) { self = HeardWords.split(reply).first.flatMap(ServicePurpose.init(rawValue:)) ?? .other }
}
