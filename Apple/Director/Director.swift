import Combine
import Foundation

/// Director at work: it hears everyone it follows, works out what their words mean with DirectorBrain's rules and DirectorMind's AI, and runs Screens'
/// own commands on this computer's displays. It never clears everything, ends a stream, deletes, edits or changes
/// settings because of something it overheard. Nothing it shows here ever reaches a display.
@MainActor
final class Director: ObservableObject {
    static let shared = Director()
    typealias Voice = DirectorBrain.Voice

    /// One thing Director did or decided, with how long each part took, so a slow one can be found.
    struct Decision: Identifiable {
        let id = UUID()
        let date: Date
        let title: String
        let why: String
        let ok: Bool
        /// Milliseconds from the engine giving the words to the displays being told.
        let milliseconds: Int
        var record: JSONRecord { ["title": title, "why": why, "ok": ok, "milliseconds": milliseconds, "time": date.formatted(.iso8601)] }
    }

    @Published private(set) var card: DirectorCard?
    /// Keeps what is up until it is let go.
    @Published private(set) var holding = false
    /// The last words heard, for the strip and the page.
    @Published private(set) var heard = ""
    @Published private(set) var decisions: [Decision] = []
    /// What each microphone is doing, by its input channel.
    @Published private(set) var listening: [Voice: String] = [:]
    /// Something the operator should know, such as a microphone that stopped.
    @Published private(set) var problem: String?
    @Published var finding: ScriptureFinding?
    private let turns = MicrophoneTurns()

    private(set) weak var store: StudioStore?
    private var brain = DirectorBrain()
    private var listeners: [Voice: SpeechListener] = [:]
    private(set) var transcripts: [Voice: HeardTranscript] = [:]
    private var observation: AnyCancellable?
    private var engineChanges: AnyCancellable?
    private var lastLeftAlone = ""
    private var ticker: Timer?
    private var pace: Task<Void, Never>?
    private var pacing: Voice?
    /// Changes whenever the service does, so what is followed is made again.
    private var revision = 0
    private var knownService: ServicePlan?
    /// Everything in the service, and what has been said in it lately.
    private var knowledge = ServiceKnowledge()
    private var memory = ServiceMemory()
    /// What the images in the service say and show.
    private var pictures = SlidePictures()
    /// The whole service written out, for an AI with room for it.
    private var script = ServiceScript()
    /// The service as it is read, with the words of its images.
    private var readItems: [ServiceItem] = []
    /// What stands in for an announcement while someone prays: a welcome, or nothing. It lasts until another slide is taken.
    private var standIn: (welcome: String?, take: String?)?
    /// The part that is up, and how many words each microphone had heard when it came up.
    private var part: (id: String?, heard: [Voice: Int]) = (nil, [:])
    /// What Director last put up, so what the operator does instead can be told apart in the log.
    private var ownSlide: String?
    private var lastSlide: String?
    private var knownBible = ""
    private var wasOn = false
    private var books: [SpokenReference.Book] = []
    private(set) var verses: VerseFinder?
    private var versesFor: [String] = []
    private var preparing: Task<Void, Never>?
    private var lookingUp = false
    /// What was up before each thing Director did, newest last.
    private var history: [Before] = []
    private struct Before { let scripture: (id: String, reference: String)?; let slide: (id: String, occurrence: Int)? }

    private var setup: DirectorSetup { store?.showSetup.director ?? DirectorSetup() }
    private var band: BandSyncSetup { store?.showSetup.band ?? BandSyncSetup() }
    var canUndo: Bool { !history.isEmpty }
    var hears: Bool { listening.values.contains("Listening") }

    // MARK: Commands

    func register(in store: StudioStore) {
        self.store = store
        SpeechEngines.shared.register(in: store)
        HandSigns.shared.register(in: store)
        DirectorMind.shared.register(in: store)
        DirectorLog.shared.register(in: store)
        PictureReader.shared.register(in: store)
        let state = CommandField.structure([
            CommandField("director", "object", "Its settings, changed with set_director."), CommandField("listening", "object", "What each input channel it follows is doing."),
            CommandField("holding", "boolean", "Holding what is up."), CommandField("heard", "string", "The last words heard."),
            CommandField("following", "object", "What it follows: kind, title, the slide it believes the voice is on and how sure it is."),
            CommandField("card", "object", "The suggestion waiting for an answer, with its title, reasons, score and seconds_left.", required: false),
            CommandField("finding", "object", "Find Scripture: whether it is listening, what it found and the choices.", required: false),
            CommandField("decisions", "array", "What it did lately and why, newest first, with how many milliseconds each took.", items: ["type": "object"]),
            CommandField("can_undo", "boolean", "undo_director can put back what was up."), CommandField("issue", "string", "What needs attention.", required: false)
        ])
        store.registerNativeTool(name: "get_director", description: "Read Director: its settings, what it hears, where it thinks the service is and how sure it is, the suggestion waiting for an answer, and what it did and why. Director isn't in Settings, the menus or the Display panel for now, and these commands are how it is used; open_settings opens its page as sync.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { [self] _ in record }
        store.registerNativeTool(name: "hold_director", description: "Hold what is up, so Director changes nothing until it is let go, as the Hold button does. It keeps listening.",
                                 inputs: CommandField.structure([CommandField("on", "boolean", "Hold, or let go.")]), outputSchema: state) { [self] args in
            hold(args["on"] as? Bool ?? true)
            return record
        }
        store.registerNativeTool(name: "answer_director_card", description: "Answer the suggestion Director is waiting on: show it now, or not this time.",
                                 inputs: CommandField.structure([CommandField("show", "boolean", "True is Show now. False is Not this time.")]), outputSchema: state) { [self] args in
            guard card != nil else { throw StudioError("Director isn't waiting for an answer.") }
            let show = args["show"] as? Bool ?? true
            take(brain.decide(show, why: "the operator chose it", byOperator: true), heardAt: Date())
            return record
        }
        store.registerNativeTool(name: "undo_director", description: "Take back the last thing Director did and put up what was there before it.",
                                 inputs: CommandField.structure([]), outputSchema: state) { [self] _ in
            guard !history.isEmpty else { throw StudioError("There is nothing of Director's to take back.") }
            try undo()
            return record
        }
        store.registerNativeTool(name: "give_director_words", description: "Give Director words as if it had heard them, to try what it would do without a microphone. It acts on them exactly as on real ones.",
                                 inputs: CommandField.structure([CommandField("text", "string", "The words."),
                                                                 CommandField("channel", "integer", "The input channel they came from. Defaults to the first it follows.", required: false, min: 1, max: 128)]), outputSchema: state) { [self] args in
            let voice = (args["channel"] as? NSNumber)?.intValue ?? band.heardChannels.first ?? 1
            let before = transcripts[voice] ?? HeardTranscript()
            var said = before.words.map(\.text), count = before.total
            for word in HeardWords.split(args["text"] as? String ?? "") {
                turns.level(band.role(of: voice), -10, seconds: 0.5)
                said.append(word); count += 1
                hear(SpeechHeard(tail: Array(said.suffix(60)), count: count), from: voice)
            }
            return record
        }
        store.registerNativeAsyncTool(name: "try_director_words", description: "Ask an AI what it makes of some words with a slide of this service up, as Director would, and how long it takes. Nothing on the displays changes. Director's own rules may act sooner than the AI, or keep what it wants from happening.",
                                      inputs: CommandField.structure([
                                        CommandField("text", "string", "The words."),
                                        CommandField("before", "string", "What was said just before them.", required: false),
                                        CommandField("slide_id", "string", "The slide that is up. Defaults to the one that is up now.", required: false),
                                        CommandField("ai", "string", "Which AI to ask. Defaults to the one Director uses.", required: false, choices: AskAIService.allCases.map(\.rawValue) + [AskAIService.premium.rawValue]),
                                        CommandField("model", "string", "Which of its models. Defaults to its quick one.", required: false)
                                      ]), outputSchema: CommandField.structure([
                                        CommandField("ai", "string", "The AI that answered."), CommandField("answer", "string", "What it said, word for word, or step by step for an AI that is asked in steps."),
                                        CommandField("doing", "string", "What it took the speaker to be doing."), CommandField("would", "string", "What it wants done: stay, next, back, clear, go or bible."),
                                        CommandField("slide_id", "string", "The slide it wants up, for go.", required: false), CommandField("passage", "string", "The passage, for bible.", required: false),
                                        CommandField("sure", "boolean", "Whether it was sure. When it isn't, Director asks on a card."), CommandField("milliseconds", "integer", "How long it took.")
                                      ]), readOnly: true) { [weak self] args in
            guard let self else { throw StudioError("Director isn't ready.") }
            return try await self.tried(args)
        }
        registerFinding(in: store, state: state)
    }

    /// Asks an AI about words without doing anything with its answer.
    private func tried(_ args: JSONRecord) async throws -> JSONRecord {
        guard let store else { throw StudioError("Director isn't ready.") }
        let mind = DirectorMind.shared, said = HeardWords.split(args["text"] as? String ?? "")
        guard !said.isEmpty else { throw StudioError("Give it some words.") }
        guard let service = (args["ai"] as? String).flatMap(AskAIService.init(rawValue:)) ?? mind.service, AskAI.shared.isReady(service) else { throw StudioError("That AI isn't ready. Set it up in Settings › Director › AI Engine.") }
        learnService(store)
        let up = args["slide_id"] as? String ?? store.session.currentServicePlaybackSlideID
        let index = up.flatMap { id in readItems.firstIndex { $0.slides.contains { $0.id == id } } }
        guard up == nil || index != nil else { throw StudioError("That slide isn't in this service.") }
        let words = said.joined(separator: " "), before = HeardWords.split(args["before"] as? String ?? "").joined(separator: " "), began = Date()
        var result: JSONRecord = ["ai": service.rawValue]
        var isBlessing = false
        if service.readsWholeService {
            let shown = Set(readItems.prefix((index ?? -1) + 1).flatMap { $0.slides.map(\.id) })
            let reply = try await mind.order(script, about: .init(up: up, shown: shown, before: before, said: words), service, model: args["model"] as? String)
            result["answer"] = reply.text
            result["doing"] = reply.order.doing?.rawValue ?? ""
            result["sure"] = reply.order.isSure
            isBlessing = script.isBlessing(reply.order, said, at: up)
            switch reply.order.command {
            case .stay: result["would"] = "stay"
            case .next: result["would"] = "next"
            case .back: result["would"] = "back"
            case .clear: result["would"] = "clear"
            case .go(let name): result["would"] = "go"; result["slide_id"] = script.slide(name)?.slide.id
            case .bible(let text): result["would"] = "bible"; result["passage"] = text
            }
        } else {
            let parts = knowledge.parts.map { part in var part = part; part.nature = mind.nature(of: part); return part }, item = index.map { readItems[$0] }
            let isTalked = item?.kind == .message || item?.kind == .announcement
            let moment = DirectorTalk.Moment(now: index.map { parts[$0] }, others: parts.enumerated().filter { $0.offset != index }.map(\.element),
                                             slides: isTalked ? item!.slides.map { slide in pictures.shows(slide).map { "image of " + $0 } ?? HeardWords.normalized(slide.text).prefix(12).joined(separator: " ") } : [], slide: item?.slides.firstIndex { $0.id == up },
                                             places: knowledge.places(of: HeardWords.normalized(words), besides: index.map { $0 + 1 }), before: before)
            let reading = try await mind.answer(words, moment, service), answer = reading.answer
            result["answer"] = reading.steps.joined(separator: ", ")
            result["doing"] = reading.doing.rawValue
            result["sure"] = answer.action == "none" || answer.sure
            switch answer.action {
            case "next_slide": result["would"] = "next"
            case "previous_slide", "go_back": result["would"] = "back"
            case "passage", "bible": result["would"] = "bible"; result["passage"] = answer.target
            case "item": result["would"] = "go"; result["slide_id"] = answer.slideID ?? Int(answer.target).flatMap { readItems.indices.contains($0 - 1) ? readItems[$0 - 1].firstPlayableSlide?.id : nil }
            case "slide": result["would"] = "go"; result["slide_id"] = Int(answer.target).flatMap { number in item.flatMap { $0.slides.indices.contains(number - 1) ? $0.slides[number - 1].id : nil } }
            default: result["would"] = "stay"
            }
        }
        result["milliseconds"] = Int(Date().timeIntervalSince(began) * 1000)
        // Where a prayer goes is the rules' to say, whichever AI heard it.
        let isPrayer = (result["slide_id"] as? String).map { id in brain.cues.stops.first { $0.slideID == id }?.nature == .prayer } ?? false
        if result["doing"] as? String == "praying", !isPrayer, !isBlessing, let index, let up {
            let item = readItems[index], isNews = mind.purpose(of: item) == .news, isTalked = item.kind == .message || item.kind == .announcement
            result["would"] = "stay"; result["slide_id"] = nil
            if isTalked, PrayerWatch.signs(in: HeardWords.normalized(words)) >= 2 {
                if let stop = brain.cues.prayer(from: up, isNews: isNews, shown: Set(readItems.prefix(index).flatMap { $0.slides.map(\.id) })) { result["would"] = "go"; result["slide_id"] = stop.slideID }
                else if isNews, brain.cues.stops.first(where: { $0.slideID == up })?.nature != .prayer {
                    if let welcome = ServicePurpose.welcome(in: readItems, purpose: mind.purpose) { result["would"] = "go"; result["slide_id"] = welcome.slide.id } else { result["would"] = "clear" }
                }
            }
        }
        // A song begins with its own words, or when someone calls for it.
        if let id = result["slide_id"] as? String, let to = readItems.firstIndex(where: { $0.slides.contains { $0.id == id } }), to != index, readItems[to].kind == .song, service.readsWholeService, !knowledge.isSung(to + 1, in: said) { result["would"] = "stay"; result["slide_id"] = nil }
        // Next out of a part has to be called for.
        if result["would"] as? String == "next", result["doing"] as? String != "directing", script.isLast(up) { result["would"] = "stay" }
        // A verse is followed by its words, so only the word itself goes on from it.
        if result["would"] as? String == "next", brain.cues.stops.first(where: { $0.slideID == up })?.reference != nil, !HeardWords.split(words).contains("next") { result["would"] = "stay" }
        return result
    }

    var record: JSONRecord {
        var result: JSONRecord = ["director": setup.record, "listening": Dictionary(uniqueKeysWithValues: listening.map { (String($0.key), $0.value) }), "holding": holding, "heard": heard,
                                  "decisions": decisions.map(\.record), "can_undo": !history.isEmpty]
        var following: JSONRecord = ["kind": kindName, "follows": brain.situation.scope.rawValue]
        if let item = brain.situation.items.first(where: { $0.id == brain.situation.currentItemID }) { following["title"] = item.title }
        if let finder = brain.finder, let place = finder.place {
            following["slide_id"] = finder.entries[place.entry].slideID
            following["word"] = place.word
            following["words"] = finder.entries[place.entry].words.count
            following["evidence"] = (place.evidence * 10).rounded() / 10
        }
        result["following"] = following
        if let card {
            var fields: JSONRecord = ["title": card.action.title, "reasons": card.reasons, "score": (card.score * 100).rounded() / 100]
            fields["seconds_left"] = max(0, card.decidesAt.timeIntervalSinceNow.rounded())
            result["card"] = fields
        }
        result["finding"] = finding?.record
        result["issue"] = problem
        return result
    }

    private var kindName: String {
        switch brain.situation.live {
        case .nothing: "nothing"
        case .song: "song"
        case .reading: "scripture"
        case .sermon: "sermon"
        case .other: "other"
        }
    }

    // MARK: Listening

    /// Starts keeping in step with the settings, the service and what is live. Not used by the checks.
    func start(_ store: StudioStore) {
        self.store = store
        SpeechEngines.shared.start()
        engineChanges = SpeechEngines.shared.changes.sink { [weak self] _ in self?.apply() }
        observation = store.sessionChanges.throttle(for: .milliseconds(100), scheduler: RunLoop.main, latest: true).sink { [weak self] _ in
            self?.apply()
            self?.sync()
        }
    }

    /// The words an engine should expect, for one that can be told.
    private var hints: [String] {
        guard let store else { return [] }
        var hints = store.service.items.first { $0.id == brain.situation.currentItemID }.map(pictures.read)?.slides.flatMap { $0.text.components(separatedBy: .newlines) } ?? []
        hints = Array(hints.prefix(40)) + store.service.items.map(\.title).prefix(15)
        return hints + books.map(\.name).prefix(66)
    }

    /// Opens and closes microphones to match the settings: one listener for each channel that is followed, so two people
    /// talking at once are never mixed into one.
    func apply() {
        let on = setup.enabled, language = band.language
        if on != wasOn { wasOn = on; if on { brain.begin(); turns.begin() } }
        // The checks give words themselves and never open a microphone.
        // Nothing is opened until the engine to use is known, so no microphone starts on the wrong one.
        let engine = SpeechEngines.shared.pick
        let followed = (on || finding?.listens == true) && observation != nil && engine != nil ? band.heardChannels : []
        let roles = Dictionary(grouping: band.heardChannels, by: band.role)
        turns.hears(Set(roles.keys))
        // An engine paid for by the minute has one listener for them all, which goes by the first one's number.
        let channels = engine?.kind.hearsOneFeed == true ? Array(followed.prefix(1)) : followed, asOne = engine?.kind.hearsOneFeed == true ? followed : []
        for voice in Set(listeners.keys).union(channels).sorted() {
            let key = engine.flatMap { channels.contains(voice) ? "\(band.vocalDeviceUID)#\(voice)#\(language)#\($0.kind)#\($0.state)#\(asOne.isEmpty ? [band.role(of: voice).rawValue] : asOne.map { "\($0) " + band.role(of: $0).rawValue })" : nil }
            guard listeners[voice]?.key != key else { continue }
            listeners[voice]?.stop()
            listeners[voice] = nil
            listening[voice] = nil
            transcripts[voice] = nil
            guard let key, let engine else { continue }
            // With one feed, each kind of microphone's words go by the number of its first channel.
            let heardAs = asOne.isEmpty ? [voice] : roles.values.compactMap(\.first)
            for voice in heardAs {
                transcripts[voice] = HeardTranscript()
                brain.startedListening(voice)
                DirectorMind.shared.forget(voice)
            }
            let listener = SpeechListener(key: key, engine: engine.kind, deviceUID: band.vocalDeviceUID, channels: asOne.isEmpty ? [voice] : asOne, language: language, hints: hints, roles: asOne.isEmpty ? [band.role(of: voice): [voice]] : roles, turns: turns) { [weak self] heard in
                self?.hear(heard, from: heard.role.flatMap { roles[$0]?.first } ?? voice)
            }
            listeners[voice] = listener
            log(.service, "\(engine.kind.title) hears " + (asOne.isEmpty ? [voice] : asOne).map { "channel \($0) (\(band.role(of: $0).title))" }.joined(separator: ", "))
            listener.onChange = { [weak self] in self?.listenAgain() }
            listener.start { [weak self, weak listener] report in
                guard let self, let listener, self.listeners[voice] === listener else { return }
                self.listening[voice] = report
                let trouble = self.listening.values.first { $0 != "Listening" && $0 != "Waiting for permission" }
                if self.problem != trouble { self.problem = trouble }
            }
        }
        if listeners.isEmpty, problem != nil { problem = nil }
        if !on, card != nil { take(brain.decide(false, why: ""), heardAt: Date()) }
        if !on, holding { holding = false }
        if on || finding != nil { prepareVerses() }
        HandSigns.shared.apply(on ? setup : DirectorSetup(), in: store)
        if (on || card != nil) != (ticker != nil) {
            ticker?.invalidate()
            ticker = on || card != nil ? Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } } : nil
        }
    }

    /// Opens the microphones again, after a permission was given or a device changed.
    func listenAgain() {
        for listener in listeners.values { listener.stop() }
        listeners = [:]
        apply()
    }

    func hear(_ new: SpeechHeard, from voice: Voice) {
        // A control room microphone does nothing yet (Jerry, December 2026).
        guard band.role(of: voice) != .control else { return }
        let now = Date()
        var transcript = transcripts[voice] ?? HeardTranscript()
        let before = transcript.total
        // The last minute is kept, in memory only, so Find Scripture can reach back to a reference that was missed.
        transcript.update(tail: new.tail, count: new.count, at: now, keeping: 60, ages: new.ages)
        transcripts[voice] = transcript
        let role = band.role(of: voice), verdict = turns.words(transcript.total - before, from: role)
        let words = transcript.last(14).joined(separator: " ")
        if verdict != .ignore, heard != words { heard = words }
        if finding?.listens == true { look(in: transcript) }
        guard setup.enabled else { return }
        sync()
        guard verdict == .follow else { brain.skip(voice, to: transcript.total); DirectorMind.shared.forget(voice, to: transcript.total); return }
        guard !holding else { brain.skip(voice, to: transcript.total); DirectorMind.shared.forget(voice, to: transcript.total); return }
        // The rules act on what is plain as soon as it is heard. The AI understands the rest, so it is only asked where
        // the rules can't tell, and with no AI the rules carry on alone.
        brain.hasAI = DirectorMind.shared.isWorking
        brain.lag = new.ages == nil ? DirectorBrain.untimedLag : 0
        take(brain.hear(transcript, voice: voice, at: now), heardAt: now, from: voice)
        keepPace(voice)
        lookUpReading(transcript, voice)
        guard brain.hasAI else { return }
        if brain.situation.live == .song || brain.situation.live == .reading, !brain.isFollowing(voice, at: now, within: 3) { DirectorMind.shared.follow(voice) }
        readOn(voice)
    }

    /// The AI said that what the rules spotted is starting.
    func confirmed(_ cue: ServiceCues.Cue, on voice: Voice, up: String?, askedAt: Date) {
        guard setup.enabled, !holding, isUp == up, Date().timeIntervalSince(askedAt) < 6 else { return }
        sync()
        take(brain.confirmed(cue, voice: voice, at: Date()), heardAt: askedAt)
    }

    // MARK: Following with AI

    /// Where each microphone is in the song or reading, as the AI hears it.
    private var ahead: [Voice: SongAhead] = [:]
    private var aheadKey: String?
    /// The slide the AI last asked for. Any other was put up by a hand sign, the leader or the operator.
    private var guessed: Int?
    /// Microphones whose last words the AI said aren't the song's.
    private var offSong: Set<Voice> = []
    /// How far the AI has heard each microphone sing or read what is up. Words up to there aren't talk.
    private(set) var sung: [Voice: Int] = [:]

    func placeQuestions(on voice: Voice) -> SongAhead.Questions? {
        guard setup.enabled, !holding, brain.situation.live == .song || brain.situation.live == .reading, let script = brain.finder, let transcript = transcripts[voice] else { return nil }
        if aheadKey != brain.scriptKey { ahead = [:]; aheadKey = brain.scriptKey }
        var place = ahead[voice] ?? SongAhead(entries: script.entries)
        place.moved(to: script.current, heard: transcript.total, ahead: script.current == guessed)
        ahead[voice] = place
        return place.questions(HeardWords.normalized(transcript.last(8)), total: transcript.total)
    }

    /// Takes the AI's answers. Without a line it says whether the words that come next were enough.
    @discardableResult
    func placed(line: String?, next: String?, _ questions: SongAhead.Questions, on voice: Voice, askedAt: Date) -> Bool {
        guard setup.enabled, !holding else { return true }
        sync()
        guard aheadKey == brain.scriptKey, brain.finder?.current == questions.up, var place = ahead[voice] else { return true }
        // The pace of the last words says how far the voice has gone while the AI answered.
        let times = transcripts[voice]?.words.suffix(8).map(\.at) ?? []
        let gaps = zip(times, times.dropFirst()).map { $1.timeIntervalSince($0) }.filter { $0 > 0.05 }.sorted()
        let since = gaps.count < 3 ? 0 : min(3, Int(Date().timeIntervalSince(askedAt) / max(0.2, gaps[gaps.count / 2]) + 0.5))
        guard let answer = line.map({ place.answered(line: $0, next: next, to: questions, since: since) }) ?? place.expected(next ?? "", to: questions, since: since) else { return false }
        ahead[voice] = place
        guard answer.singing else {
            offSong.insert(voice)
            // What was just said may be meant for the screens, and no more words may come.
            readOn(voice)
            return true
        }
        offSong.remove(voice)
        sung[voice] = questions.total
        memory.sang()
        if let move = answer.move { guessed = move.entry }
        take(brain.placed(answer.move, isOnSlide: answer.move == nil && place.isOnSlide, voice: voice, at: Date()), heardAt: askedAt)
        return true
    }

    // MARK: Understanding talk

    /// Something for the AI to read: the words and where the service is, and what must still be so when it answers.
    struct Question { let said: String; let moment: DirectorTalk.Moment; let voice: Voice; let end: Int; let up: String?; let card: String?; let items: [DirectorSituation.Item]; let date: Date; let decided: UUID?
        /// The same for an AI that reads the whole service.
        let script: ServiceScript; let scene: ServiceScript.Moment
    }

    var isUp: String? {
        guard let store else { return nil }
        return ThisMac.$only.withValue(true) { ScriptureBrowser.shared.liveSlideID(in: store) ?? store.session.currentServicePlaybackSlideID }
    }

    /// Whether what was just said is worth the AI's time. It answers one question at a time, so reading every sentence of a
    /// prayer or a story would keep it from the one that matters.
    func maySteer(_ transcript: HeardTranscript, since read: Int) -> Bool {
        // Nothing said to God is a direction. Only when it sounds as if the prayer is over is the AI asked, because an amen
        // is easily missed.
        guard !brain.prayer.isPraying || PrayerWatch.isQuiet(HeardWords.normalized(transcript.last(15))) else { return false }
        // One that answers in a moment and knows the whole service hears everything else.
        if DirectorMind.shared.service?.readsWholeService == true { return true }
        let current = brain.situation.items.firstIndex { $0.id == brain.situation.currentItemID } ?? -1
        let coming = brain.cues.stops.filter { (current...current + 2).contains($0.item) && !brain.shown.contains($0.slideID) }.reduce(into: Set<String>()) { $0.formUnion($1.telling) }
        return DirectorJudge.maySteer(Array(transcript.last(min(30, max(0, transcript.total - read)))), coming: coming)
    }

    /// Hands talk to the AI. Words that belong to the song or reading that is up aren't talk.
    func readOn(_ voice: Voice) {
        guard setup.enabled, !holding, let transcript = transcripts[voice] else { return }
        guard DirectorMind.shared.service != nil else { return }
        if brain.situation.live == .song, card == nil {
            if let said = songQuestion(on: voice, since: DirectorMind.shared.lastRead(voice))?.said, DirectorJudge.mayCall(HeardWords.split(said), brain.situation.sections) { DirectorMind.shared.heardInSong(on: voice) }
            // Nobody has sung it for a while, so what is said is talk like any other.
            else if !brain.isFollowing(voice, at: Date(), within: 8) { DirectorMind.shared.heard(transcript, on: voice, urgent: false) }
        } else if brain.situation.live == .reading, !offSong.contains(voice), card == nil {
            // The reader is on the passage.
            return
        } else { DirectorMind.shared.heard(transcript, on: voice, urgent: card != nil) }
    }

    /// What a leader said between the words of the song that is up, and where the song was.
    struct SongQuestion { let said: String; let parts: [String]; let voice: Voice; let end: Int; let entry: Int; let key: String?; let date: Date
        /// The last word heard is part of it, so more may be coming.
        let isUnfinished: Bool
    }

    func songQuestion(on voice: Voice, since read: Int) -> SongQuestion? {
        guard setup.enabled, !holding, brain.situation.live == .song, let finder = brain.finder, let entry = finder.current, let transcript = transcripts[voice] else { return nil }
        let words = HeardWords.normalized(transcript.last(24)), sung = finder.sung(words), parts = brain.situation.sections
        // Opened short forms make a few more words than were counted, which only reaches back a little further.
        let fresh = max(0, words.count - max(0, transcript.total - read))
        var runs: [[String]] = [[]]
        for index in words.indices where index >= fresh {
            if sung[index] { if runs.last?.isEmpty == false { runs.append([]) } } else { runs[runs.count - 1].append(words[index]) }
        }
        // One stray word is a misheard lyric, unless it names a part of the song.
        let names = Set(parts.compactMap { HeardWords.split($0).first })
        guard let said = runs.last(where: { $0.count > 1 || $0.first.map(names.contains) ?? false }) else { return nil }
        return SongQuestion(said: said.joined(separator: " "), parts: parts, voice: voice, end: transcript.total, entry: entry, key: brain.scriptKey, date: Date(), isUnfinished: runs.last?.isEmpty == false)
    }

    /// Takes the song where the AI understood the leader to call for, unless it has moved on to another song.
    func understood(_ call: DirectorMind.SongCall, _ question: SongQuestion) {
        guard call != .nothing, setup.enabled, !holding, Date().timeIntervalSince(question.date) < 5 else { return }
        sync()
        guard brain.scriptKey == question.key else { return }
        let part: String? = if case .part(let name) = call { name } else { nil }
        take(brain.called(part, during: question.entry, voice: question.voice, at: Date()), heardAt: question.date)
    }

    /// `spoken` is what a leader said between the words of a song, when that is all to be read.
    func question(on voice: Voice, since read: Int, spoken: String? = nil) -> Question? {
        guard setup.enabled, !holding, let transcript = transcripts[voice] else { return nil }
        let read = spoken == nil ? talkStart(on: voice, since: read) : transcript.total
        guard spoken != nil || transcript.total > read else { return nil }
        let situation = brain.situation, words = transcript.last(30)
        // The newest words are what count, however long ago it was last asked.
        var fresh = min(30, transcript.total - read)
        // What the rules did something about is over, and so is what was said before the operator moved. A small AI would do
        // it again. A suggestion that is waiting is judged by the words it came from.
        if spoken == nil, card == nil {
            fresh = min(fresh, transcript.total - min(brain.dealtWith(voice), transcript.total))
            guard fresh > 0 else { return nil }
        }
        // The end of the passage, still being read as the AI answered, isn't talk.
        if situation.live == .reading, spoken == nil, let finder = brain.finder {
            let said = HeardWords.normalized(Array(words.suffix(fresh))), read = finder.sung(said).prefix { $0 }.count
            fresh = min(fresh, said.count - read)
            guard fresh > 0 else { return nil }
        }
        let items = situation.items, isTalked = situation.live == .sermon || situation.live == .other
        let parts = knowledge.parts.prefix(items.count).map { part in var part = part; part.nature = DirectorMind.shared.nature(of: part); return part }
        let current = items.firstIndex { $0.id == situation.currentItemID }, isReading = situation.live == .reading
        let moment = DirectorTalk.Moment(now: situation.live == .nothing ? nil : current.map { parts[$0] },
                                         passage: isReading ? situation.open.map { "\($0.book.name) \($0.chapter):\($0.verse)" } : nil,
                                         others: setup.scope == .service ? parts.enumerated().filter { $0.offset != current && ((current ?? 0) - 10...(current ?? 0) + 30).contains($0.offset) }.map(\.element) : [],
                                         slides: isTalked ? slideWords() : [], slide: brain.finder?.current,
                                         places: setup.scope == .service ? knowledge.places(of: brain.cues.withoutShownTitles(transcript.last(min(16, max(0, transcript.total - (part.heard[voice] ?? 0)))), shown: brain.shown), besides: current.map { $0 + 1 }) : [],
                                         before: memory.before, lately: memory.lately)
        return Question(said: spoken ?? words.suffix(fresh).joined(separator: " "), moment: moment, voice: voice, end: transcript.total, up: isUp, card: card?.id, items: items, date: Date(), decided: decisions.first?.id,
                        script: script, scene: scene(spoken, transcript, fresh: fresh, voice))
    }

    /// Where the service is, for an AI that has read all of it. What the rules already acted on is given as said before, so
    /// it isn't done twice.
    private func scene(_ spoken: String?, _ transcript: HeardTranscript, fresh: Int, _ voice: Voice) -> ServiceScript.Moment {
        let count = spoken == nil ? min(fresh, max(1, transcript.total - min(brain.dealtWith(voice), transcript.total))) : 0
        let words = transcript.last(count + 24), slide = store?.session.currentServicePlaybackSlideID
        var scene = ServiceScript.Moment(up: slide, passage: brain.situation.live == .reading ? brain.situation.open.map { "\($0.book.name) \($0.chapter):\($0.verse)" } : nil, shown: brain.shown)
        if let standIn { scene.waitingAt = slide; scene.up = standIn.welcome }
        scene.said = spoken ?? words.suffix(count).joined(separator: " ")
        scene.before = words.dropLast(count).joined(separator: " ")
        scene.staysHere = setup.scope != .service
        return scene
    }

    /// Each slide of what is up, for the AI: its words, or what its image shows.
    private func slideWords() -> [String] {
        let slides = store?.service.items.first { $0.id == brain.situation.currentItemID }?.slides ?? []
        return (brain.finder?.entries ?? []).prefix(24).map { entry in
            guard entry.words.isEmpty, let shown = slides.first(where: { $0.id == entry.slideID }).flatMap(pictures.shows) else { return entry.words.prefix(12).joined(separator: " ") }
            return "image of " + HeardWords.split(shown).joined(separator: " ")
        }
    }

    /// Where the words that may be talk start. An engine that starts over counts from nothing again.
    func talkStart(on voice: Voice, since read: Int) -> Int {
        let total = transcripts[voice]?.total ?? 0, sung = sung[voice, default: 0]
        return max(read > total ? 0 : read, sung > total ? 0 : sung)
    }

    /// Does what the AI understood, unless the service has moved on since it was asked.
    func understood(_ reading: DirectorTalk.Reading, _ question: Question) {
        let answer = reading.answer
        log(.heard, "“\(question.said)” while \(question.moment.name) was up: \(reading.steps.joined(separator: ", ")) (\(Int(Date().timeIntervalSince(question.date) * 1000)) ms)")
        if question.moment.now.map({ question.items[$0.number - 1].id }) == part.id { memory.add(reading.doing, question.said, at: Date()) }
        guard setup.enabled, !holding, Date().timeIntervalSince(question.date) < 8, isUp == question.up, decisions.first?.id == question.decided else { return }
        sync()
        if question.moment.passage == nil { brain.read(isPraying: reading.doing == .praying && !(reading.order.map { question.script.isBlessing($0, HeardWords.split(question.said), at: question.scene.up) } ?? false), HeardWords.split(question.said), isAnnounced: reading.order.map { $0.doing == .directing && $0.isSure && $0.command != .stay || question.script.isBlessing($0, HeardWords.split(question.said), at: question.scene.up) } ?? false) }
        if let order = reading.order { return obey(order, question) }
        if reading.doing == .praying { return take(brain.prayed(HeardWords.split(question.said), voice: question.voice, end: question.end, at: Date()), heardAt: question.date) }
        let action: DirectorAction? = switch answer.action {
        case "passage": SpokenReference.all(in: HeardWords.split(answer.target), books: knownBooks()).last.map { .passage($0) }
        case "bible": books.first { HeardWords.split($0.name) == HeardWords.split(answer.target) }.map { .openBible(book: $0.name) }
        case "item": Int(answer.target.filter(\.isNumber)).flatMap { question.items.indices.contains($0 - 1) ? question.items[$0 - 1] : nil }.flatMap { item in
            item.id == brain.situation.currentItemID ? nil : answer.slideID.map { .place(itemID: item.id, slideID: $0, title: item.title) } ?? .item(id: item.id, title: item.title)
        }
        case "section": brain.situation.sections.first { $0.caseInsensitiveCompare(answer.target) == .orderedSame }.map { .section($0) }
        case "slide": Int(answer.target.filter(\.isNumber)).flatMap { number in
            guard let finder = brain.finder, finder.entries.indices.contains(number - 1), finder.current != number - 1 else { return nil }
            let entry = finder.entries[number - 1]
            return .slide(id: entry.slideID, occurrence: entry.occurrence, name: entry.words.prefix(6).joined(separator: " "))
        }
        case "next_slide": .nextSlide
        case "previous_slide": .previousSlide
        case "go_back": .undo
        default: nil
        }
        let now = Date()
        if let action { take(brain.understood(action, sure: answer.sure, why: answer.why.isEmpty ? "understood from what was said" : answer.why, said: HeardWords.split(question.said), isSending: reading.doing == .turning || reading.doing == .directing, voice: question.voice, end: question.end, at: now), heardAt: question.date) }
        // It read the words behind the suggestion, and nobody asked for anything.
        else if answer.action == "none", let id = question.card { take(brain.leaveCard(id), heardAt: question.date) }
    }

    /// Does the one command of an AI that has read the whole service.
    private func obey(_ order: ServiceScript.Order, _ question: Question) {
        let now = Date(), said = HeardWords.split(question.said), current = brain.situation.currentItemID, isFollowed = brain.situation.live == .song || brain.situation.live == .reading
        var action: DirectorAction?
        switch order.command {
        case .stay: break
        // The words of a song or a reading are followed closer than any AI can answer. A reader who says "will you read it"
        // isn't asking for the next verse.
        case .next where brain.situation.live != .song && brain.isWordForWord: if said.contains("next") { action = .nextSlide }
        // Only somebody calling for it takes Next out of a part. A part that has just finished is stayed on until the next begins.
        case .next where order.doing == .directing || !(brain.isWordForWord || order.doing == .praying || question.script.isLast(question.scene.up)): action = .nextSlide
        case .back where !(brain.isWordForWord && order.doing != .directing): action = .previousSlide
        case .clear: action = .clearSlide
        case .bible(let text):
            let words = HeardWords.split(text)
            if let reference = SpokenReference.all(in: words, books: knownBooks()).last { action = !brain.isNew(reference, said: said) ? nil : brain.place(of: reference) ?? (brain.situation.hasBible ? .passage(reference) : nil) }
            else { action = books.first { HeardWords.split($0.name) == words }.map { .openBible(book: $0.name) } }
        case .go(let name):
            guard let to = question.script.slide(name) else { break }
            if to.item.id != current { action = .place(itemID: to.item.id, slideID: to.slide.id, title: to.item.title); break }
            // A song's own slides are the rules' to find, unless the leader called for one.
            guard to.slide.id != question.scene.up, !(isFollowed && order.doing != .directing) else { break }
            let at = brain.finder?.current ?? -1, entries = brain.finder?.entries ?? []
            let entry = entries.enumerated().first { $0.offset > at && $0.element.slideID == to.slide.id }?.element ?? entries.first { $0.slideID == to.slide.id }
            action = .slide(id: to.slide.id, occurrence: entry?.occurrence ?? 1, name: to.slide.section.isEmpty ? to.slide.words.split(separator: " ").prefix(6).joined(separator: " ") : to.slide.section)
        case .next, .back: break
        }
        if order.doing == .praying, !brain.situation.isGoingToPray(action, brain.cues), !question.script.isBlessing(order, said, at: question.scene.up) { return take(brain.prayed(said, voice: question.voice, end: question.end, at: now), heardAt: question.date) }
        if let action { take(brain.understood(action, sure: order.isSure, why: "understood from what was said", said: said, whole: true, isSending: order.doing == .directing, voice: question.voice, end: question.end, at: now), heardAt: question.date) }
        else if order.command == .stay, let id = question.card { take(brain.leaveCard(id), heardAt: question.date) }
    }

    /// Waits for the change of slide that time brings, as the brain works it out from the words so far.
    private func keepPace(_ voice: Voice) {
        // Another microphone's words don't stop the one being timed.
        if pacing == voice { pace?.cancel() }
        guard !holding, let transcript = transcripts[voice], let due = brain.due(voice, after: transcript, at: Date()) else { return }
        pace?.cancel()
        pacing = voice
        pace = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0.02, due.at.timeIntervalSinceNow)))
            guard let self, !Task.isCancelled, !self.holding, self.setup.enabled, let transcript = self.transcripts[voice] else { return }
            let changes = self.brain.change(due, voice, after: transcript, at: Date())
            guard !changes.isEmpty else { return }
            self.take(changes, heardAt: Date())
            // The one after it is timed from here.
            self.keepPace(voice)
        }
    }

    /// Checks which verse is being read against every Bible here, because the reader's may not be the one on screen.
    private func lookUpReading(_ transcript: HeardTranscript, _ voice: Voice) {
        let waiting: SpokenReference? = if case .passage(let reference) = card?.action { reference } else { nil }
        guard !lookingUp, let verses, waiting != nil || brain.situation.live == .reading else { return }
        let near = waiting.map { ($0.book.code, $0.chapter) } ?? brain.situation.open.map { ($0.book.code, $0.chapter) }
        // What was read before this verse came up was another verse, which would only be put back.
        let words = waiting == nil ? brain.sinceSlide(transcript, voice, most: 14) : transcript.last(14)
        guard words.count >= 4 else { return }
        lookingUp = true
        Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { verses.find(words, near: near.map { (code: $0.0, chapter: $0.1) }, limit: 1).first }.value
            guard let self else { return }
            self.lookingUp = false
            guard let found, !self.holding, self.setup.enabled, found.lead > 0.8 else { return }
            if let waiting = self.card, case .passage(let reference) = waiting.action, reference.book.code == found.code, reference.chapter == found.chapter, found.evidence > 5 {
                self.take(self.brain.isReading(reference.key), heardAt: Date())
            } else if let open = self.brain.situation.open, self.brain.situation.live == .reading, found.code == open.book.code, found.chapter == open.chapter,
                      found.evidence > 6.5, found.verse > open.last || found.verse < open.verse {
                let reference = SpokenReference(book: open.book, chapter: open.chapter, verse: found.verse, words: 0..<0)
                self.take([.act(.passage(reference), why: "this verse is being read")], heardAt: Date())
            }
        }
    }

    /// Finds the verse someone quoted before saying to put it on the screens. A verse it isn't sure of is left alone.
    private func lookUpQuoted(_ words: [String], _ voice: Voice) {
        guard let verses else { return }
        Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { verses.find(words, limit: 1).first }.value
            guard let self, let found, !self.holding, self.setup.enabled, found.evidence > 6.5, found.lead > 0.8,
                  let book = self.brain.situation.books.first(where: { $0.code == found.code }) else { return }
            self.take(self.brain.found(SpokenReference(book: book, chapter: found.chapter, verse: found.verse, words: 0..<0), voice: voice, at: Date()), heardAt: Date())
        }
    }

    private func tick() {
        take(brain.tick(at: Date()), heardAt: Date())
        if card == nil, !setup.enabled { ticker?.invalidate(); ticker = nil }
    }

    private func hold(_ on: Bool) {
        holding = on
        for (voice, transcript) in transcripts { brain.skip(voice, to: transcript.total) }
        if on, card != nil { take(brain.decide(false, why: ""), heardAt: Date()) }
    }

    // MARK: Knowing the service

    /// Tells the brain what is up now, whoever put it up. The operator always wins: Director carries on from there.
    func sync() {
        guard let store, setup.enabled else { return }
        ThisMac.$only.withValue(true) {
            learnService(store)
            var next = brain.situation
            let position = store.session.servicePlayback, slideID = store.session.currentServicePlaybackSlideID
            let item = slideID.flatMap { id in store.service.items.first { $0.slides.contains { $0.id == id } } }
            next.currentItemID = item?.id
            next.scope = setup.scope
            next.waitSeconds = setup.waitSeconds
            next.sections = item.map(Self.parts) ?? []
            if standIn?.take != position?.takeID { standIn = nil }
            next.behindPrayer = ScriptureBrowser.shared.liveSlideID(in: store) == nil ? slideID.flatMap { behindPrayer($0, store) } : nil
            next.open = nil
            let browser = ScriptureBrowser.shared
            if let live = browser.liveSlideID(in: store) {
                next.live = .reading
                let slides = browser.slides(in: store)
                if let slide = slides.first(where: { $0.id == live }), let named = SpokenReference.all(in: HeardWords.split(slide.label), books: books).first {
                    next.open = (named.book, named.chapter, named.verse ?? 1, named.endVerse ?? named.verse ?? 1)
                }
                brain.situation = next
                let chapter = browser.chapter(in: store)
                let isRange = browser.state.reference.flatMap { SpokenReference.all(in: HeardWords.split($0), books: books).first }.map { $0.endVerse != nil } ?? true
                brain.follow("bible|\(browser.state.reference ?? "")|\(slides.count)|\(chapter.slides.first?.id ?? "")") { Self.reading(chapter, readsOn: isRange) }
                brain.moved(to: live, occurrence: 1)
            } else if let item, let slideID {
                next.live = switch item.kind {
                case .song: .song
                case .scripture: .reading
                // A prayer, a welcome and a sermon are all presentations. What people do in it says which it is.
                case .message, .announcement: knowledge.parts.first { $0.number == number(of: item, in: store) }.flatMap(DirectorMind.shared.nature) == .sermon ? .sermon : .other
                }
                brain.situation = next
                let points = item.kind == .message || item.kind == .announcement
                brain.follow("item|\(item.id)|\(revision)") { PlaceFinder(style: points ? .points : .words, entries: PlaceFinder.entries(of: pictures.read(item), books: books)) }
                brain.moved(to: slideID, occurrence: position?.occurrence ?? 1)
            } else {
                next.live = .nothing
                brain.situation = next
                brain.follow(nil) { nil }
            }
        }
        if card != brain.card { card = brain.card }
        let live = brain.situation.live == .nothing ? nil : brain.situation.currentItemID
        if live != part.id {
            part = (live, transcripts.mapValues(\.total))
            memory.moved()
        }
        let slide = isUp
        if slide != lastSlide {
            if let slide, slide != ownSlide {
                let slides = store.service.items.flatMap { $0.slides.map(\.id) }
                brain.operatorPutUp(slide, after: Set(slides.firstIndex(of: slide).map { slides[($0 + 1)...] } ?? []))
                log(.operatorDid, "put up " + name(of: slide, in: store))
            }
            lastSlide = slide
        }
    }

    /// What an announcement that is up gives way to while someone prays: a welcome if the service has one, and otherwise only
    /// the slide is cleared. Anything else that is up stays (Jerry, December 2026).
    private func behindPrayer(_ slideID: String, _ store: StudioStore) -> DirectorAction? {
        guard setup.scope == .service, standIn == nil, let item = readItems.first(where: { $0.slides.contains { $0.id == slideID } }), let slide = item.slides.first(where: { $0.id == slideID }),
              DirectorMind.shared.purpose(of: item) == .news, !ServicePurpose.isWelcome(slide), !channels(of: slideID, store).isEmpty else { return nil }
        guard let welcome = ServicePurpose.welcome(in: readItems, purpose: DirectorMind.shared.purpose) else { return .clearSlide }
        return .standIn(slideID: welcome.slide.id, title: welcome.item.title)
    }

    /// The layers the slide that is up is on. One that is only a picture has it on the Media layer, so that picture comes
    /// down with the slide. Media that was playing before it stays.
    private func channels(of slideID: String, _ store: StudioStore) -> [String] {
        let outputs = store.ownOutputs.filter { $0.displayLook.followsService }
        let slide = store.service.items.lazy.flatMap(\.slides).first { $0.id == slideID }
        let isPicture = slide?.objects.allSatisfy { $0.hidden == true || ($0.text.isEmpty && $0.referencedMediaIDs.isEmpty) } ?? false
        return (outputs.contains { $0.isActive(.slide) } ? ["slide"] : []) + (isPicture && outputs.contains { $0.isActive(.media) && $0.channels?.mediaSourceSlideID == slideID } ? ["media"] : [])
    }

    private func number(of item: ServiceItem, in store: StudioStore) -> Int { (store.service.items.firstIndex { $0.id == item.id } ?? -1) + 1 }

    private func name(of slideID: String, in store: StudioStore) -> String {
        guard let item = store.service.items.first(where: { $0.slides.contains { $0.id == slideID } }), let index = item.slides.firstIndex(where: { $0.id == slideID }) else { return "Scripture " + (ScriptureBrowser.shared.state.reference ?? "") }
        return "\(item.title), slide \(index + 1)"
    }

    /// Says once why something was left alone, however many words repeat it.
    private func logLeftAlone(_ action: DirectorAction, _ why: String) {
        guard lastLeftAlone != action.key + why else { return }
        lastLeftAlone = action.key + why
        log(.heard, "left \(action.title) alone: \(why)")
    }

    func log(_ kind: DirectorLog.Line.Kind, _ text: String) { if AboutScreens.isForTesting { DirectorLog.shared.add(kind, text, writing: setup.keepsLog) } }

    /// The names of a presentation's sections, or its slides' labels where it has none.
    private static func parts(of item: ServiceItem) -> [String] {
        if let sections = item.sections, !sections.isEmpty { return sections.map(\.name) }
        var seen: Set<String> = []
        return item.slides.map(\.label).filter { !$0.isEmpty && $0 != "Slide" && seen.insert($0).inserted }
    }

    /// A chapter on the Bible page: the chosen passage plays through, and the rest is there when the reader goes on.
    private static func reading(_ chapter: ScriptureBrowser.Chapter, readsOn: Bool) -> PlaceFinder {
        var finder = PlaceFinder(style: .words, entries: chapter.slides.enumerated().map { index, slide in
            // Only the verse's own words: not its number, or a reference written beneath it.
            let object = slide.objects.first
            var text = object?.text ?? ""
            if let reference = object?.spans?.last { text = String(text.prefix(reference.start)) }
            return .init(slideID: slide.id, occurrence: 1, section: "chapter", words: HeardWords.normalized(text).filter { Int($0) == nil }, text: text, inOrder: chapter.chosen.contains(index), isRead: true)
        })
        finder.readsOn = readsOn
        return finder
    }

    private func learnService(_ store: StudioStore) {
        let bible = BibleLibrary.shared.inUse(store.showSetup.bible.translation)
        if let bible, knownBible != bible.id, let text = try? Bibles.text(bible) {
            knownBible = bible.id
            books = text.books.map { SpokenReference.Book(name: $0.name, code: $0.code, verses: $0.verseCounts) }
            brain.situation.books = books
            brain.situation.hasBible = true
            knownService = nil
        } else if books.isEmpty, brain.situation.books.isEmpty {
            // Verses on the service's own slides are still found when they are announced.
            brain.situation.books = BibleBooks.all
            brain.situation.hasBible = false
        }
        guard knownService != store.service else { return }
        knownService = store.service
        revision += 1
        pictures = PictureReader.shared.pictures(in: store.service)
        PictureReader.shared.look(at: store.service) { [weak self] in self?.sawPictures() }
        let items = store.service.items.map(pictures.read)
        brain.situation.items = items.map { .init(id: $0.id, title: $0.title, kind: $0.kind) }
        var prepared: Set<String> = []
        for item in items where item.kind != .song {
            let said = item.title + " " + item.slides.map { $0.label + " " + $0.text }.joined(separator: " ")
            for reference in SpokenReference.all(in: HeardWords.split(said), books: brain.situation.books) { prepared.insert("\(reference.book.code) \(reference.chapter)") }
        }
        brain.situation.prepared = prepared
        readItems = items
        knowledge = ServiceKnowledge(items, pictures: pictures)
        brain.cues = ServiceCues(items, books: brain.situation.books)
        DirectorMind.shared.learn(knowledge.parts, items, pictures: pictures)
        writeScript()
        log(.service, "read \(items.count) items: " + items.map(\.title).joined(separator: ", "))
        brain.knowledge = knowledge
        for listener in listeners.values { listener.expect(hints) }
    }

    private func writeScript() {
        let mind = DirectorMind.shared, parts = knowledge.parts, items = readItems
        script = ServiceScript(items, pictures: pictures) { index in
            switch parts.indices.contains(index) ? mind.nature(of: parts[index]) : nil {
            case .song: "song"
            case .reading: "Bible reading"
            case .prayer: "prayer"
            case .sermon: "sermon"
            case .other, nil: mind.purpose(of: items[index])?.words
            }
        }
    }

    /// The AI said what the parts of the service are for.
    func learned() {
        guard setup.enabled else { return }
        writeScript()
        sync()
    }

    /// More of the service's images have been read, so the service is read again with what they say.
    private func sawPictures() {
        guard let store, setup.enabled else { return }
        let now = PictureReader.shared.pictures(in: store.service)
        guard now != pictures else { return }
        for asset in store.service.media {
            guard let reading = now.readings[asset.id], reading != pictures.readings[asset.id] else { continue }
            let words = reading.words.replacingOccurrences(of: "\n", with: " ")
            log(.service, "looked at \(asset.name): " + (words.isEmpty ? "no words" : "“\(words)”") + (reading.shows.isEmpty ? "" : ", shows \(reading.shows)"))
        }
        knownService = nil
        sync()
    }

    /// Reads every Bible on this computer into memory, so a verse can be found from its words. Done once, off the screen's thread.
    func prepareVerses() {
        let bibles = BibleLibrary.shared.usable, ids = bibles.map(\.id)
        guard !ids.isEmpty, ids != versesFor, preparing == nil else { return }
        let texts = bibles.compactMap { bible in (try? Bibles.text(bible)).map { (id: bible.id, books: $0.searchable) } }
        preparing = Task { [weak self] in
            let finder = await Task.detached(priority: .utility) { VerseFinder(texts) }.value
            guard let self else { return }
            self.verses = finder
            self.versesFor = ids
            self.preparing = nil
            if self.finding?.listens == true { for transcript in self.transcripts.values { self.look(in: transcript) } }
        }
    }

    // MARK: Doing

    private func take(_ outcomes: [DirectorBrain.Outcome], heardAt: Date, from voice: Voice = 1) {
        for outcome in outcomes {
            switch outcome {
            case .act(let action, let why): act(action, why: why, heardAt: heardAt)
            // Having the chapter's slides made means showing one takes no time.
            case .prepare(let reference): if brain.situation.live != .reading, let store { _ = try? store.perform("get_scripture_passage", ["reference": reference.text]) }
            case .lookUp(let words): lookUpQuoted(words, voice)
            case .check(let cue): DirectorMind.shared.check(cue, on: voice)
            case .leftAlone(let action, let why): logLeftAlone(action, why)
            case .offered: if let card = brain.card { log(.heard, "asked whether to show \(card.action.title), because \(card.reasons.joined(separator: ", "))") }
            case .withdrawn: if let card { log(.heard, "took the question about \(card.action.title) away" + (Date() >= card.decidesAt ? ", because nobody answered in \(Int(setup.waitSeconds)) seconds" : "")) }
            }
        }
        if card != brain.card { card = brain.card }
        if card != nil, ticker == nil { apply() }
    }

    /// A hand sign was seen.
    func signed(_ sign: HandSignReader.Sign) {
        sync()
        guard setup.enabled, !holding, brain.situation.live == .song else { return }
        switch sign {
        case .circle: take(brain.repeatSection(at: Date()), heardAt: Date())
        case .headTap: act(.sectionStart, why: "a tap on the head", heardAt: Date())
        }
    }

    var isInSong: Bool { brain.situation.live == .song }

    private func act(_ action: DirectorAction, why: String, heardAt: Date) {
        guard let store else { return }
        do {
            if action == .undo {
                guard !history.isEmpty else { return }
                try undo()
            } else if case .openBible = action {
                try ThisMac.$only.withValue(true) { try run(action, in: store) }
            } else {
                let before = whatIsUp(store)
                try ThisMac.$only.withValue(true) { try run(action, in: store) }
                history = Array((history + [before]).suffix(20))
            }
            ownSlide = isUp
            note(action.title, why, ok: true, heardAt)
        } catch { note(action.title, error.localizedDescription, ok: false, heardAt) }
        sync()
    }

    private func note(_ title: String, _ why: String, ok: Bool, _ heardAt: Date) {
        let now = Date()
        decisions = Array(([Decision(date: now, title: title, why: why, ok: ok, milliseconds: Int(now.timeIntervalSince(heardAt) * 1000))] + decisions).prefix(50))
        ShowAutomation.shared.log("Director", title + ": " + why, ok: ok)
        log(ok ? .did : .problem, title + ", because " + why)
    }

    private func whatIsUp(_ store: StudioStore) -> Before {
        ThisMac.$only.withValue(true) {
            let browser = ScriptureBrowser.shared
            let scripture = browser.liveSlideID(in: store).flatMap { id in browser.state.reference.map { (id, $0) } }
            return Before(scripture: scripture, slide: store.session.currentServicePlaybackSlideID.map { ($0, store.session.servicePlayback?.occurrence ?? 1) })
        }
    }

    private func undo() throws {
        guard let store, let before = history.popLast() else { return }
        try ThisMac.$only.withValue(true) {
            if let scripture = before.scripture {
                try store.perform("show_scripture", ["reference": scripture.reference, "slide_id": scripture.id])
            } else if let slide = before.slide {
                try store.perform("take_service_slide", ["slide_id": slide.id, "occurrence": slide.occurrence])
            } else {
                try store.perform("clear_service_layers", ["channels": ["slide"]])
            }
        }
        for (voice, transcript) in transcripts { brain.skip(voice, to: transcript.total) }
        sync()
    }

    private func run(_ action: DirectorAction, in store: StudioStore) throws {
        let reading = ScriptureBrowser.shared.liveSlideID(in: store) != nil
        switch action {
        case .slide(let id, let occurrence, _):
            if id.hasPrefix(BibleSlides.idPrefix) { try store.perform("show_scripture", ["slide_id": id]) }
            else { try store.perform("take_service_slide", ["slide_id": id, "occurrence": occurrence]) }
        case .nextSlide: try reading ? store.perform("step_scripture", ["action": "next"]) : store.perform("step_service_playback", ["action": "next_slide"])
        case .previousSlide: try reading ? store.perform("step_scripture", ["action": "previous"]) : store.perform("step_service_playback", ["action": "previous_slide"])
        case .section(let name):
            if let finder = brain.finder, let target = finder.entry(named: name, after: finder.current ?? -1) {
                try store.perform("take_service_slide", ["slide_id": finder.entries[target].slideID, "occurrence": finder.entries[target].occurrence])
            } else { try store.perform("go_to_section", ["section": name]) }
        case .passage(let reference): try showPassage(reference, in: store)
        case .item(let id, _):
            try store.perform("select_item", ["item_id": id])
            if let first = store.service.items.first(where: { $0.id == id })?.arrangedSlides.first(where: { entry in !(store.service.items.first { $0.id == id }?.slides[entry.slideIndex].isDisabled ?? true) }) {
                try store.perform("take_service_slide", ["slide_id": first.slideID, "occurrence": first.occurrence])
            }
        case .place(let itemID, let slideID, _):
            try store.perform("select_item", ["item_id": itemID])
            try store.perform("take_service_slide", ["slide_id": slideID, "occurrence": 1])
        case .openBible(let book):
            // The page shows what is live while Scripture is up, so it stays there.
            guard !reading else { return }
            try store.perform("open_workspace_view", ["view": "bible"])
            try store.perform("set_scripture_browser", ["action": "preview", "reference": book + " 1"])
        case .sectionStart:
            guard let slideID = store.session.currentServicePlaybackSlideID, let item = store.service.items.first(where: { $0.slides.contains { $0.id == slideID } }) else { throw StudioError("No song is up.") }
            let entries = PlaceFinder.entries(of: item), occurrence = store.session.servicePlayback?.occurrence ?? 1
            guard var first = entries.firstIndex(where: { $0.slideID == slideID && $0.occurrence == occurrence }) ?? entries.firstIndex(where: { $0.slideID == slideID }) else { return }
            while first > 0, entries[first - 1].section == entries[first].section { first -= 1 }
            try store.perform("take_service_slide", ["slide_id": entries[first].slideID, "occurrence": entries[first].occurrence])
        case .standIn(let slideID, _):
            try store.perform("take_service_slide", ["slide_id": slideID, "keep_place": true])
            standIn = (slideID, store.session.servicePlayback?.takeID)
        case .clearSlide:
            guard let slideID = store.session.currentServicePlaybackSlideID else { return }
            let channels = channels(of: slideID, store)
            guard !channels.isEmpty else { return }
            try store.perform("clear_service_layers", ["channels": channels])
            standIn = (nil, store.session.servicePlayback?.takeID)
        case .undo: break
        }
    }

    /// Shows a passage. A verse of the chapter that is open keeps the range that was asked for.
    func showPassage(_ reference: SpokenReference, in store: StudioStore) throws {
        let browser = ScriptureBrowser.shared
        if let verse = reference.verse, reference.endVerse == nil, let open = brain.situation.open, browser.liveSlideID(in: store) != nil, open.book == reference.book, open.chapter == reference.chapter {
            let slide = browser.slides(in: store).first { slide in
                guard let named = SpokenReference.all(in: HeardWords.split(slide.label), books: books).first, named.chapter == reference.chapter else { return false }
                return (named.verse ?? 1)...(max(named.verse ?? 1, named.endVerse ?? named.verse ?? 1)) ~= verse
            }
            if let slide { try store.perform("show_scripture", ["slide_id": slide.id]); return }
        }
        try store.perform("show_scripture", ["reference": reference.text])
    }

    /// The books of the Bible in use, for Find Scripture with the rest of Director off.
    func knownBooks() -> [SpokenReference.Book] {
        if let store { ThisMac.$only.withValue(true) { learnService(store) } }
        return books
    }
}
