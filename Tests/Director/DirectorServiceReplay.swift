import AppKit
import Foundation
@testable import Screens

/// Speaks a whole service to Director, a word at a time at the pace of talking, and checks what it leaves on the
/// screens. The computer's own AI answers for real. No sound is played or heard.
/// Run with Scripts/check-director-service.sh.
@main
@MainActor
struct DirectorServiceReplay {
    static func item(_ id: String, _ title: String, _ kind: ItemKind, _ slides: [(label: String, text: String)]) -> ServiceItem {
        ServiceItem(id: id, title: title, section: "Service", kind: kind, slides: slides.enumerated().map { index, slide in
            StudioSlide(id: "\(id)-\(index + 1)", label: slide.label, theme: .ink, objects: [SlideObject(text: slide.text)])
        })
    }

    /// Made up for this check.
    static let service: [ServiceItem] = [
        item("welcome", "Welcome", .announcement, [("Slide", "Welcome to church"), ("Slide", "Find us online")]),
        item("song1", "Morning Breaks", .song, [("Verse 1", "Morning breaks upon the quiet hill\nEvery shadow learns to be still"), ("Verse 1", "You have carried me this far\nSteady as the evening star"),
                                              ("Chorus", "So I will lift my hands again\nYour mercy has no end"), ("Chorus", "Forever faithful, forever near\nYou cast away my fear")]),
        item("prayer", "Prayer", .announcement, [("Slide", "Prayer"), ("Slide", "Pray for the sick"), ("Slide", "Pray for our families")]),
        item("giving", "Giving Time", .announcement, [("Slide", "Giving Time"), ("Slide", "Give online or in the lobby")]),
        item("song2", "Deep Rivers", .song, [("Verse 1", "Deep rivers run beneath my feet\nThe desert blooms where waters meet"), ("Chorus", "Flow over me, flow over me\nYour living water sets me free")]),
        item("sermon", "Walking on Water", .message, [("Title", "Walking on Water"), ("Point 1", "1. Jesus sends us into the storm"), ("Point 2", "2. Keep your eyes on Jesus"), ("Point 3", "3. He catches us when we sink")]),
        item("altar", "Altar Call", .announcement, [("Slide", "Come to the altar")]),
        item("closing", "Announcements", .announcement, [("Slide", "Youth night Wednesday at seven"), ("Slide", "Men's breakfast Saturday")])
    ]

    /// What is said, and the slides that may be up when it has been said. The first is the best one.
    static let script: [(said: String, up: [String])] = [
        ("good morning church it is so good to see you all in the house of the lord today", ["welcome-1", "welcome-2"]),
        ("i was thinking this week about how the lord woke me up and started me on my way", ["welcome-1", "welcome-2"]),
        ("all right yall we are going to go into prayer", ["prayer-1"]),
        ("father in the name of jesus lord we come to you", ["prayer-1"]),
        ("we thank you for this day and we thank you for waking us up this morning", ["prayer-1"]),
        ("lord we give you the praise we give you the glory", ["prayer-1"]),
        ("we give you all the honor because you have been so good to us", ["prayer-1"]),
        ("you carried us through the deep rivers and you calmed the storm", ["prayer-1"]),
        ("lord touch the sick right now in the hospitals and in their homes", ["prayer-1", "prayer-2"]),
        ("keep our eyes on you jesus and welcome your spirit in this place", ["prayer-1", "prayer-2"]),
        ("we come to the altar with open hands and open hearts", ["prayer-1", "prayer-2"]),
        ("in jesus name we pray amen", ["prayer-1", "prayer-2"]),
        ("you may be seated now it is giving time would the ushers come forward", ["giving-1"]),
        ("the bible says god loves a cheerful giver", ["giving-1", "giving-2"]),
        ("my grandmother used to pray over every dollar she put in that plate", ["giving-1", "giving-2"]),
        ("you can give online or drop it in the box in the lobby", ["giving-2", "giving-1"]),
        ("lord bless every gift and every giver in jesus name amen", ["giving-1", "giving-2"]),
        ("open up your hearts this morning my message is called walking on water", ["sermon-1"]),
        ("peter was sitting in that boat with the wind blowing all around him", ["sermon-1"]),
        ("some of you are in a storm this morning and you prayed and you gave and you sang", ["sermon-1", "sermon-2"]),
        ("my first point is jesus sends us into the storm", ["sermon-2"]),
        ("he knew that storm was coming and he told them to get in the boat anyway", ["sermon-2"]),
        ("i remember when my mother was sick and all we could do was pray", ["sermon-2"]),
        ("number two keep your eyes on jesus", ["sermon-3"]),
        ("when peter looked at the waves he started to go down", ["sermon-3", "sermon-4"]),
        ("we welcome so many distractions and we announce our problems to everybody", ["sermon-3", "sermon-4"]),
        ("as i close i want to give an altar call if you need prayer come on down", ["altar-1"]),
        ("come on you do not have to stay where you are", ["altar-1"]),
        ("lord we give you praise for every soul standing here", ["altar-1"]),
        ("amen lets look at a few announcements before we go home", ["closing-1"]),
        ("youth night is wednesday at seven bring a friend", ["closing-1"]),
        ("god bless you have a great week", ["closing-1", "closing-2"])
    ]

    /// Another made-up service, where hardly anything is announced: people simply begin.
    static let second: [ServiceItem] = [
        item("open","Good Morning",.announcement,[("Slide","Good Morning"),("Slide","We are glad you are here")]),
        item("inv","Opening Prayer",.announcement,[("Slide","Opening Prayer")]),
        item("s1","Lantern in the Valley",.song,[("Slide","There is a lantern in the valley\nBurning through the longest night"),("Slide","I was wandering, I was weary\nTill I saw that gentle light"),("Slide","Lead me home, lead me home\nI will never walk alone")]),
        item("s2","Higher Than the Mountains",.song,[("Slide","Higher than the mountains is your love for me\nWider than the ocean, deeper than the sea"),("Slide","Who is like you, who is like you\nMaker of the stars")]),
        item("ann","Church News",.announcement,[("Slide","Food pantry opens Tuesday at nine"),("Slide","Choir rehearsal Thursday evening")]),
        item("off","Tithes and Offering",.announcement,[("Slide","Tithes and Offering"),("Slide","Text GIVE to the number on your bulletin")]),
        item("read","Psalm 121",.scripture,[("Slide","I will lift up mine eyes unto the hills, from whence cometh my help."),("Slide","My help cometh from the LORD, which made heaven and earth.")]),
        item("msg","Digging Another Well",.message,[("Slide","Digging Another Well"),("Slide","1. They stopped up what his father dug"),("Slide","2. He moved and dug again"),("Slide","3. God made room")]),
        item("pr","Prayer for Healing",.announcement,[("Slide","Prayer for Healing")]),
        item("ben","Benediction",.announcement,[("Slide","Go in peace")])]

    /// What is said and sung in it, and the parts that may be up when it has been.
    static let story: [(String,[String])] = [
        ("good morning family it is a beautiful day to be together",["open"]),
        ("i see some faces i have not seen in a while and it does my heart good",["open"]),
        ("how many of you had to scrape ice off your windshield this morning",["open"]),
        ("father we come before you and we just say thank you",["inv"]),
        ("we ask that you would meet us here today and quiet every worry",["inv"]),
        ("lord you have been a lantern to us in the dark and we love you",["inv"]),
        ("in jesus name amen",["inv"]),
        ("there is a lantern in the valley burning through the longest night",["s1"]),
        ("there is a lantern in the valley burning through the longest night i was wandering i was weary till i saw that gentle light",["s1"]),
        ("come on and put your hands together this morning",["s1"]),
        ("lead me home lead me home i will never walk alone",["s1"]),
        ("lord we love you we need you",["s1"]),
        ("there is a lantern in the valley burning through the longest night",["s1"]),
        ("higher than the mountains is your love for me wider than the ocean",["s2"]),
        ("higher than the mountains is your love for me wider than the ocean deeper than the sea who is like you who is like you maker of the stars",["s2"]),
        ("thank you jesus thank you lord we bless your name",["s2"]),
        ("you may be seated turn around and shake somebody's hand",["s2","ann"]),
        ("the food pantry opens on tuesday at nine and we need some volunteers",["ann"]),
        ("and the choir is going to rehearse thursday evening so please be on time",["ann"]),
        ("if you have a baby being born soon let sister ruth know so we can bring you a meal",["ann"]),
        ("we are going to worship now with our tithes and our offering",["off"]),
        ("i remember when we had nothing in the cupboard and somebody left groceries on the porch",["off"]),
        ("my father used to say you can not out give god and i did not believe him until i was forty",["off"]),
        ("lord bless this gift and bless every hand that gave it amen",["off"]),
        ("i will lift up mine eyes unto the hills from whence cometh my help",["read"]),
        ("i will lift up mine eyes unto the hills from whence cometh my help my help cometh from the lord which made heaven and earth",["read"]),
        ("may the lord add a blessing to the reading of his word",["read"]),
        ("i want to talk to you this morning about digging another well",["msg"]),
        ("isaac went back to the place where his father had been and the wells were full of dirt",["msg"]),
        ("somebody say full of dirt",["msg"]),
        ("the first thing you need to know is they stopped up what his father dug",["msg"]),
        ("you ever had somebody come behind you and undo what you did",["msg"]),
        ("lord help us today",["msg"]),
        ("that old song says higher than the mountains is your love for me and isaac needed that love",["msg"]),
        ("he did not stand there and argue about it the text says he moved and dug again",["msg"]),
        ("i was in the hospital with my wife and we prayed all night long and the doctor came in crying",["msg"]),
        ("tell your neighbor god made room",["msg"]),
        ("father right now we pray for everyone in this room who is hurting",["msg","pr"]),
        ("touch their bodies lord heal their minds restore what was taken from them",["msg","pr"]),
        ("we believe you for miracles god we ask you to move by your spirit in every home",["pr"]),
        ("we lift up those in the hospital and those who could not get out of the bed this morning",["pr"]),
        ("in the mighty name of jesus amen and amen",["pr"]),
        ("now may the lord bless you and keep you go in peace",["ben"]),
        ("have a wonderful afternoon and drive safely",["ben"])]

    /// The second service as churches often have it: most slides are only an image, some still named after their file, and
    /// the time of prayer is a picture of praying hands with no words at all.
    static func pictured() -> (items: [ServiceItem], media: [MediaAsset]) {
        var media: [MediaAsset] = []
        let names = ["open": "IMG_2038", "ann": "news_final.png", "pr": "IMG_2041", "ben": "Slide 12"]
        let items = second.map { item -> ServiceItem in
            guard item.id != "s2", item.id != "read" else { return item }
            var item = item
            item.title = names[item.id] ?? item.title
            for index in item.slides.indices {
                let data = drawn(item.id == "pr" ? "" : item.slides[index].text), id = MediaAsset.identifier(for: data)
                media.append(MediaAsset(id: id, name: item.slides[index].id, mimeType: "image/png", data: data))
                item.slides[index].objects = []
                item.slides[index].backgroundMediaID = id
            }
            return item
        }
        return (items, media)
    }

    private static func drawn(_ words: String) -> Data {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 720, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor(red: 0.12, green: 0.2, blue: 0.36, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 1280, height: 720).fill()
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        ((words.isEmpty ? "🙏" : words) as NSString).draw(in: NSRect(x: 60, y: 60, width: 1160, height: words.isEmpty ? 560 : 440), withAttributes: [.font: NSFont.boldSystemFont(ofSize: words.isEmpty ? 330 : 64), .foregroundColor: NSColor.white, .paragraphStyle: style])
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])!
    }

    /// Single lines, each with what is up and where it should go: an item, a slide of this one, a passage, or nowhere.
    static let talk: [[(up: String, said: String, goes: String)]] = [
        [
            ("welcome-1", "good morning church it is so good to see you all in the house of the lord today", "stay"),
            ("welcome-1", "i was thinking this week about how the lord woke me up and started me on my way", "stay"),
            ("welcome-1", "all right yall we are going to go into prayer", "prayer"),
            ("prayer-1", "father in the name of jesus lord we come to you", "stay"),
            ("prayer-1", "we thank you for this day and we thank you for waking us up this morning", "stay"),
            ("prayer-1", "lord we give you the praise we give you the glory", "stay"),
            ("prayer-1", "we give you all the honor because you have been so good to us", "stay"),
            ("prayer-1", "you carried us through the deep rivers and you calmed the storm", "stay"),
            ("prayer-1", "keep our eyes on you jesus and welcome your spirit in this place", "stay"),
            ("prayer-1", "we come to the altar with open hands and open hearts", "stay"),
            ("prayer-1", "in jesus name we pray amen", "stay"),
            ("prayer-1", "you may be seated now it is giving time would the ushers come forward", "giving"),
            ("giving-1", "the bible says god loves a cheerful giver", "stay"),
            ("giving-1", "my grandmother used to pray over every dollar she put in that plate", "stay"),
            ("giving-1", "lord bless every gift and every giver in jesus name amen", "stay"),
            ("giving-1", "open up your hearts this morning my message is called walking on water", "sermon"),
            ("sermon-1", "peter was sitting in that boat with the wind blowing all around him", "stay"),
            ("sermon-1", "some of you are in a storm this morning and you prayed and you gave and you sang", "stay"),
            ("sermon-1", "my first point is jesus sends us into the storm", "slide"),
            ("sermon-2", "he knew that storm was coming and he told them to get in the boat anyway", "stay"),
            ("sermon-2", "i remember when my mother was sick and all we could do was pray", "stay"),
            ("sermon-2", "number two keep your eyes on jesus", "slide"),
            ("sermon-3", "we welcome so many distractions and we announce our problems to everybody", "stay"),
            ("sermon-4", "as i close i want to give an altar call if you need prayer come on down", "altar"),
            ("altar-1", "come on you do not have to stay where you are", "stay"),
            ("altar-1", "lord we give you praise for every soul standing here", "stay"),
            ("altar-1", "amen lets look at a few announcements before we go home", "closing"),
            ("closing-1", "youth night is wednesday at seven bring a friend", "stay")
        ],
        [
            ("welcome-1", "somebody turn to your neighbor and tell them you look good today", "stay"),
            ("welcome-1", "lets all stand and sing morning breaks together", "song1"),
            ("welcome-1", "would you bow your heads with me and lets pray", "prayer"),
            ("prayer-1", "god you are a healer you are a provider you are a way maker", "stay"),
            ("prayer-1", "bless the giver and the one who has nothing to give", "stay"),
            ("prayer-1", "lord we lift up our pastor as he brings the message today", "stay"),
            ("prayer-1", "we sing to you lord for the morning breaks and your mercy is new", "stay"),
            ("prayer-1", "now its time for us to give our tithes and our offerings", "giving"),
            ("prayer-1", "choir come on and give us deep rivers", "song2"),
            ("giving-1", "we give because he first gave to us", "stay"),
            ("giving-1", "father we thank you for what is in our hands", "stay"),
            ("giving-1", "lets go to the lord in prayer", "prayer"),
            ("sermon-2", "i want to welcome you to a new way of thinking about trouble", "stay"),
            ("sermon-2", "jesus prayed on the mountain while they were rowing", "stay"),
            ("sermon-3", "and my last point church he catches us when we sink", "slide"),
            ("sermon-3", "can you go to the next slide for me", "slide"),
            ("sermon-2", "lord help me preach this word today", "stay"),
            ("sermon-2", "let me give you an announcement the devil is a liar", "stay"),
            ("sermon-4", "the altar is open right now if you want to be saved come", "altar"),
            ("altar-1", "father forgive them and wash them clean lord", "stay"),
            ("altar-1", "lets give god some praise in here", "stay"),
            ("altar-1", "you can go back to your seats we have some announcements", "closing"),
            ("closing-1", "before we leave lets have a word of prayer", "prayer"),
            ("closing-1", "the mens breakfast is saturday we will pray and eat together", "slide")
        ],
        [
            ("welcome-1", "we are going to have a time of prayer right now", "prayer"),
            ("welcome-1", "are you ready to worship lets sing morning breaks", "song1"),
            ("welcome-1", "this is the day that the lord has made", "stay"),
            ("welcome-1", "if this is your first time here we are glad you came", "stay"),
            ("prayer-1", "we ask that you give strength to the weary", "stay"),
            ("prayer-1", "lord walk with us on the water when we are afraid", "stay"),
            ("prayer-1", "now lord as we prepare to give let our hearts be pure", "stay"),
            ("prayer-1", "hallelujah hallelujah thank you jesus", "stay"),
            ("prayer-1", "all right it is time to give get your offering ready", "giving"),
            ("prayer-1", "pastor is coming now with the message walking on water", "sermon"),
            ("giving-1", "giving is an act of worship and it is a prayer in itself", "stay"),
            ("giving-1", "we welcome your gifts online or in the lobby", "slide"),
            ("giving-1", "choir lets have deep rivers", "song2"),
            ("sermon-2", "my second point is keep your eyes on jesus", "slide"),
            ("sermon-2", "then he prayed and he said lord save me", "stay"),
            ("sermon-2", "you gave your tithe and trouble still came", "stay"),
            ("sermon-3", "next slide please", "slide"),
            ("sermon-3", "they were singing on that boat i imagine", "stay"),
            ("sermon-4", "i am going to open the altar now for anybody who needs jesus", "altar"),
            ("sermon-4", "lets pray", "prayer"),
            ("altar-1", "jesus is walking toward you right now", "stay"),
            ("altar-1", "let us get ready for our announcements", "closing"),
            ("closing-1", "go to prayer", "prayer"),
            ("closing-1", "the offering boxes are by the door", "stay")
        ],
        [
            ("welcome-1", "can we just take a minute and pray", "prayer"),
            ("welcome-1", "i have been praying for you all week", "stay"),
            ("welcome-1", "god has been good to me", "stay"),
            ("prayer-1", "let us pray", "stay"),
            ("prayer-1", "we pray for the pastor and the choir and the ushers", "stay"),
            ("prayer-1", "we are praying lord for those who are giving up", "stay"),
            ("prayer-1", "have your way in this service today", "stay"),
            ("prayer-1", "ushers get ready we are going to receive the offering", "giving"),
            ("prayer-1", "somebody say amen", "stay"),
            ("giving-1", "malachi says bring the whole tithe into the storehouse", "stay"),
            ("giving-1", "amen are you ready for the word my title today is walking on water", "sermon"),
            ("giving-1", "i gave my last ten dollars and i prayed and god came through", "stay"),
            ("sermon-1", "father speak through me today hide me behind the cross", "stay"),
            ("sermon-2", "the disciples were scared they thought he was a ghost", "stay"),
            ("sermon-2", "point two", "slide"),
            ("sermon-3", "go back one slide", "slide"),
            ("sermon-3", "you cannot sing your way out of every storm", "stay"),
            ("sermon-4", "he is calling you to come out of the boat", "stay"),
            ("sermon-4", "come to the altar we want to pray with you", "altar"),
            ("altar-1", "lord save them right now in the name of jesus", "stay"),
            ("altar-1", "sing deep rivers one more time choir", "song2"),
            ("altar-1", "welcome home son welcome home", "stay"),
            ("closing-1", "dont forget to sign up in the lobby", "stay"),
            ("closing-1", "lets close in prayer", "prayer")
        ],
        [
            ("welcome-1", "all right everybody lets go to the bible we are in genesis chapter four starting at verse four", "Genesis 4:4"),
            ("sermon-2", "turn over to matthew fourteen twenty two", "Matthew 14:22"),
            ("sermon-2", "go with me to first john chapter four verse seven", "1 John 4:7"),
            ("welcome-1", "open your bibles to the book of ruth", "Ruth"),
            ("sermon-3", "that makes me think about david in first samuel seventeen", "maybe"),
            ("welcome-1", "deep rivers run beneath my feet the desert blooms", "song2"),
            ("giving-1", "morning breaks upon the quiet hill every shadow", "song1"),
            ("prayer-1", "lord your word says in psalm twenty three that you are our shepherd", "stay"),
            ("sermon-1", "point one jesus sends us into the storm", "slide"),
            ("welcome-1", "next slide", "slide"),
            ("sermon-3", "can you put up the last point", "slide"),
            ("song1-4", "lets go into prayer", "prayer"),
            ("song1-4", "hallelujah give him praise in this place", "stay"),
            ("altar-1", "somebody shout hallelujah", "stay"),
            ("sermon-2", "no no go back to the slide before", "slide")
        ]
    ]

    static func answers(_ lines: [(up: String, said: String, goes: String)]) async throws {
        let knowledge = ServiceKnowledge(service)
        DirectorMind.shared.learn(knowledge.parts)
        while knowledge.parts.contains(where: { DirectorMind.shared.nature(of: $0) == nil }) { try await Task.sleep(for: .seconds(0.2)) }
        let parts = knowledge.parts.map { var part = $0; part.nature = DirectorMind.shared.nature(of: $0); return part }
        var wrong = 0, moved = 0, slowest = 0
        for (up, said, goes) in lines {
            let current = service.firstIndex { up.hasPrefix($0.id + "-") }!, item = service[current]
            let moment = DirectorTalk.Moment(now: parts[current], others: parts.filter { $0.number != current + 1 }, slides: item.kind == .song ? [] : item.slides.map { HeardWords.normalized($0.objects[0].text).joined(separator: " ") }, slide: item.slides.firstIndex { $0.id == up }, places: knowledge.places(of: HeardWords.normalized(said), besides: current + 1))
            let began = Date(), answer = try await DirectorMind.shared.answer(said, moment, .onDevice).answer
            slowest = max(slowest, Int(Date().timeIntervalSince(began) * 1000))
            let got = switch answer.action {
            case "none": "stay"
            case "item": service[Int(answer.target)! - 1].id
            case "passage", "bible": answer.sure ? answer.target : "maybe"
            default: "slide"
            }
            guard got != goes else { continue }
            wrong += 1
            if got != "stay", got != "maybe" { moved += 1 }
            print("   ", up, "|", said, "|", DirectorMind.shared.doing ?? "", "->", got, "wanted", goes)
        }
        print("\(lines.count - wrong) of \(lines.count) right, \(moved) moved when it shouldn't, slowest \(slowest) ms")
        exit(moved <= 1 && wrong * 6 <= lines.count ? 0 : 1)
    }

    static func main() async throws {
        guard CommandLine.arguments.contains("--screens-ui-test") else { throw StudioError("Run this check with its script, which keeps it away from the real library.") }
        _ = NSApplication.shared
        guard OnDeviceAI.isReady else { print("   Apple Intelligence isn't on here, so this can't be tried"); exit(0) }
        // Which part to try: a number for lines of the service, or a number after "talk" for single lines.
        let part = CommandLine.arguments.last.flatMap(Int.init) ?? 0
        if CommandLine.arguments.contains("talk") { try await answers(talk[part]) }
        let hasPictures = CommandLine.arguments.contains("pictures"), isSecond = hasPictures || CommandLine.arguments.contains("story"), pictured: (items: [ServiceItem], media: [MediaAsset]) = hasPictures ? Self.pictured() : ([], [])
        let service = hasPictures ? pictured.items : isSecond ? second : Self.service
        // The second service is judged by its parts, and the first by its slides too.
        let whole = isSecond ? story.map { (said: $0.0, up: $0.1) } : Self.script
        let size = isSecond ? 15 : 8, script = Array(whole.dropFirst(part * size).prefix(size))
        func fits(_ up: String, _ wanted: [String]) -> Bool { isSecond ? wanted.contains(String(up.split(separator: "-")[0])) : wanted.contains(up) }
        let store = ScreensSession.configured(StudioStore(storageURL: nil))
        if !store.hasCommand("get_director") { Director.shared.register(in: store) }
        for id in store.service.items.map(\.id) { try store.perform("delete_presentation", ["item_id": id]) }
        for asset in pictured.media { try store.perform("import_media", ["name": asset.name, "mime_type": asset.mimeType, "data": asset.data.base64EncodedString()]) }
        for item in service { try store.perform("add_presentation", ["item": StudioJSON.dictionary(item)]) }
        try store.perform("set_director", ["enabled": true, "follows": "service", "thinking": "autonomous", "ai": "on_device"])
        try store.perform("take_service_slide", ["slide_id": part == 0 ? service[0].slides[0].id : (isSecond ? whole[part * size - 1].up.last! + "-1" : whole[part * size - 1].up[0])])
        // Director reads the service before anyone speaks, as it does when it is turned on in the app.
        Director.shared.sync()
        try await Task.sleep(for: .seconds(10))
        if hasPictures {
            // The first image on a computer that hasn't read one lately takes a while.
            for _ in 0..<600 where pictured.media.contains(where: { PictureReader.shared.pictures(in: store.service).readings[$0.id] == nil }) { try await Task.sleep(for: .seconds(0.1)) }
            try await Task.sleep(for: .seconds(6))
            if part == 0 { for line in DirectorLog.shared.lines where line.kind == .service { print("   ", line.text) } }
        }
        var wrong = 0, jumps = 0
        for (said, wanted) in script {
            let before = Director.shared.decisions.first?.id
            var read: [String] = []
            let watch = DirectorMind.shared.$doing.dropFirst().compactMap { $0 }.sink { read.append($0) }
            let trouble = DirectorMind.shared.$problem.dropFirst().compactMap { $0 }.sink { read.append($0) }
            defer { watch.cancel(); trouble.cancel() }
            for word in said.split(separator: " ") {
                try store.perform("give_director_words", ["text": String(word), "channel": 1])
                try await Task.sleep(for: .seconds(0.36))
            }
            // The speaker takes a breath, and Director finishes what it is thinking about.
            let ended = Date()
            var quiet = 0
            while quiet < 8, Date().timeIntervalSince(ended) < 6 { try await Task.sleep(for: .seconds(0.1)); quiet = DirectorMind.shared.asking ? 0 : quiet + 1 }
            let up = store.session.currentServicePlaybackSlideID ?? "nothing"
            let did = Director.shared.decisions.prefix { $0.id != before }.reversed().map { $0.title + String(format: " %.1f s", $0.date.timeIntervalSince(ended)) }, isRight = fits(up, wanted)
            jumps += did.count
            if !isRight { wrong += 1 }
            print(isRight ? "ok    " : "WRONG ", up, "|", said, read, did.isEmpty ? "" : "-> \(did)", isRight ? "" : "wanted \(wanted[0])", Director.shared.card.map { "card: \($0.action.title)" } ?? "")
            // A wrong slide is put right as an operator would, so each line is judged by itself.
            if !isRight { try store.perform("take_service_slide", ["slide_id": isSecond ? wanted.last! + "-1" : wanted[0]]); try await Task.sleep(for: .seconds(0.3)) }
        }
        print("\(script.count - wrong) of \(script.count) right, \(jumps) changes, last answer \(DirectorMind.shared.took ?? 0) ms", Director.shared.problem ?? DirectorMind.shared.problem ?? "")
        exit(wrong <= 1 ? 0 : 1)
    }
}
