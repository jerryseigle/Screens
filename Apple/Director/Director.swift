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

    private(set) weak var store: StudioStore?
    private var brain = DirectorBrain()
    private var listeners: [Voice: SpeechListener] = [:]
    private(set) var transcripts: [Voice: HeardTranscript] = [:]
    private var observation: AnyCancellable?
    private var ticker: Timer?
    private var pace: Task<Void, Never>?
    private var pacing: Voice?
    /// Changes whenever the service does, so what is followed is made again.
    private var revision = 0
    private var knownService: ServicePlan?
    private var knownBible = ""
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
        let state = CommandField.structure([
            CommandField("director", "object", "Its settings, changed with set_director."), CommandField("listening", "object", "What each input channel it follows is doing."),
            CommandField("holding", "boolean", "Holding what is up."), CommandField("heard", "string", "The last words heard."),
            CommandField("following", "object", "What it follows: kind, title, the slide it believes the voice is on and how sure it is."),
            CommandField("card", "object", "The suggestion waiting for an answer, with its title, reasons, score and seconds_left.", required: false),
            CommandField("finding", "object", "Find Scripture: whether it is listening, what it found and the choices.", required: false),
            CommandField("decisions", "array", "What it did lately and why, newest first, with how many milliseconds each took.", items: ["type": "object"]),
            CommandField("can_undo", "boolean", "undo_director can put back what was up."), CommandField("issue", "string", "What needs attention.", required: false)
        ])
        store.registerNativeTool(name: "get_director", description: "Read Director: its settings, what it hears, where it thinks the service is and how sure it is, the suggestion waiting for an answer, and what it did and why.",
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
            let voice = (args["channel"] as? NSNumber)?.intValue ?? band.followedChannels.first ?? 1
            let before = transcripts[voice] ?? HeardTranscript()
            var said = before.words.map(\.text), count = before.total
            for word in HeardWords.split(args["text"] as? String ?? "") {
                said.append(word); count += 1
                hear(SpeechHeard(tail: Array(said.suffix(60)), count: count), from: voice)
            }
            return record
        }
        registerFinding(in: store, state: state)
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
        Task { await SpeechEngines.shared.refresh(); apply() }
        observation = store.sessionChanges.throttle(for: .milliseconds(100), scheduler: RunLoop.main, latest: true).sink { [weak self] _ in
            self?.apply()
            self?.sync()
        }
    }

    /// The words an engine should expect, for one that can be told.
    private var hints: [String] {
        guard let store else { return [] }
        var hints = store.service.items.first { $0.id == brain.situation.currentItemID }?.slides.flatMap { $0.text.components(separatedBy: .newlines) } ?? []
        hints = Array(hints.prefix(40)) + store.service.items.map(\.title).prefix(15)
        return hints + books.map(\.name).prefix(66)
    }

    /// Opens and closes microphones to match the settings: one listener for each channel that is followed, so two people
    /// talking at once are never mixed into one.
    func apply() {
        let on = setup.enabled, language = band.language
        // The checks give words themselves and never open a microphone.
        let channels = (on || finding?.listens == true) && observation != nil ? band.followedChannels : []
        for voice in Set(listeners.keys).union(channels).sorted() {
            let key = channels.contains(voice) ? "\(band.vocalDeviceUID)#\(voice)#\(language)" : nil
            guard listeners[voice]?.key != key else { continue }
            listeners[voice]?.stop()
            listeners[voice] = nil
            listening[voice] = nil
            transcripts[voice] = nil
            guard let key else { continue }
            transcripts[voice] = HeardTranscript()
            brain.startedListening(voice)
            DirectorMind.shared.forget(voice)
            let listener = SpeechListener(key: key, deviceUID: band.vocalDeviceUID, channel: voice, language: language, hints: hints) { [weak self] in self?.hear($0, from: voice) }
            listeners[voice] = listener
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

    /// Opens the microphones again, after a permission, a device or the engine changed.
    func listenAgain() {
        for listener in listeners.values { listener.stop() }
        listeners = [:]
        apply()
    }

    func hear(_ new: SpeechHeard, from voice: Voice) {
        let now = Date()
        var transcript = transcripts[voice] ?? HeardTranscript()
        // The last minute is kept, in memory only, so Find Scripture can reach back to a reference that was missed.
        transcript.update(tail: new.tail, count: new.count, at: now, keeping: 60)
        transcripts[voice] = transcript
        let words = transcript.last(14).joined(separator: " ")
        if heard != words { heard = words }
        if finding?.listens == true { look(in: transcript) }
        guard setup.enabled else { return }
        sync()
        guard !holding else { brain.skip(voice, to: transcript.total); DirectorMind.shared.forget(voice, to: transcript.total); return }
        if DirectorMind.shared.thinking == .autonomous {
            // The AI decides everything, and none of the rules below are used.
            brain.isAutonomous = true
            brain.count(transcript, voice: voice)
            guard DirectorMind.shared.service != nil else {
                if problem != Self.needsAI { problem = Self.needsAI }
                return
            }
            if problem == Self.needsAI { problem = nil }
            if brain.situation.live == .song || brain.situation.live == .reading { DirectorMind.shared.follow(voice) }
            readOn(voice)
            return
        }
        brain.isAutonomous = false
        take(brain.hear(transcript, voice: voice, at: now), heardAt: now)
        keepPace(transcript, voice)
        lookUpReading(transcript)
    }

    // MARK: Following with AI

    private static let needsAI = "Autonomous needs an AI. Set one up in Settings › Director › AI Engine, or choose Super Fast."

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
        guard setup.enabled, !holding, DirectorMind.shared.thinking == .autonomous else { return true }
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
        if let move = answer.move { guessed = move.entry }
        take(brain.placed(answer.move, isOnSlide: answer.move == nil && place.isOnSlide, voice: voice, at: Date()), heardAt: askedAt)
        return true
    }

    // MARK: Understanding talk

    /// Something for the AI to read: the words and where the service is, and what must still be so when it answers.
    struct Question { let said: String; let about: String; let picks: [DirectorMind.Pick]; let voice: Voice; let end: Int; let up: String?; let card: String?; let items: [DirectorSituation.Item]; let date: Date; let decided: UUID? }

    private var isUp: String? {
        guard let store else { return nil }
        return ThisMac.$only.withValue(true) { ScriptureBrowser.shared.liveSlideID(in: store) ?? store.session.currentServicePlaybackSlideID }
    }

    /// Hands talk to the AI. Words that belong to the song or reading that is up aren't talk.
    func readOn(_ voice: Voice) {
        guard setup.enabled, !holding, let transcript = transcripts[voice] else { return }
        guard DirectorMind.shared.thinking == .autonomous else { return }
        if brain.situation.live == .song, card == nil {
            if songQuestion(on: voice, since: DirectorMind.shared.lastRead(voice)) != nil { DirectorMind.shared.heardInSong(on: voice) }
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
        let situation = brain.situation, words = transcript.last(90)
        var fresh = min(60, transcript.total - read)
        // The end of the passage, still being read as the AI answered, isn't talk.
        if situation.live == .reading, spoken == nil, let finder = brain.finder {
            let said = HeardWords.normalized(Array(words.suffix(fresh))), read = finder.sung(said).prefix { $0 }.count
            fresh = min(fresh, said.count - read)
            guard fresh > 0 else { return nil }
        }
        var lines: [String] = []
        switch situation.live {
        case .nothing: lines.append("On the screens: nothing")
        case .reading: lines.append("On the screens: Bible, " + (situation.open.map { "\($0.book.name) \($0.chapter):\($0.verse)" } ?? "a passage"))
        default:
            lines.append("On the screens: " + (situation.items.first { $0.id == situation.currentItemID }.map { "\($0.kind.rawValue) \"\($0.title)\"" } ?? "a slide"))
            if let current = brain.finder?.current, let entry = brain.finder?.entries[current] { lines.append("Its words: " + entry.words.prefix(30).joined(separator: " ")) }
        }
        let current = brain.finder?.current
        let slides = situation.live == .sermon || situation.live == .other ? Array((brain.finder?.entries ?? []).prefix(24)) : []
        if slides.count > 1 {
            lines.append("Slides of what is up:")
            lines += slides.enumerated().map { "slide \($0.offset + 1): " + $0.element.words.prefix(12).joined(separator: " ") + ($0.offset == current ? " (on now)" : "") }
        }
        let items = setup.scope == .service ? Array(situation.items.prefix(40)) : []
        if !items.isEmpty {
            lines.append("The service:")
            lines += items.map { "- \($0.kind.rawValue) \($0.title)" + beginning(of: $0.id) + ($0.id == situation.currentItemID ? " (on now)" : "") }
        }
        if let card { lines.append("Waiting to be decided: \(card.action.title)") }
        let earlier = words.dropLast(fresh).suffix(24).joined(separator: " ")
        if !earlier.isEmpty { lines.append("Said before that, and already dealt with: \"\(earlier)\"") }
        let picks = DirectorMind.picks(items: items.enumerated().filter { $0.element.id != situation.currentItemID }.map { (number: $0.offset + 1, title: $0.element.title) },
                                       slides: slides.count, sections: situation.live == .song ? situation.sections : [])
        return Question(said: spoken ?? words.suffix(fresh).joined(separator: " "), about: lines.joined(separator: "\n"), picks: picks, voice: voice, end: transcript.total, up: isUp, card: card?.id, items: items, date: Date(), decided: decisions.first?.id)
    }

    /// Where the words that may be talk start. An engine that starts over counts from nothing again.
    func talkStart(on voice: Voice, since read: Int) -> Int {
        let total = transcripts[voice]?.total ?? 0, sung = sung[voice, default: 0]
        return max(read > total ? 0 : read, sung > total ? 0 : sung)
    }

    /// How a song or reading begins, so the AI can tell when one does.
    private func beginning(of itemID: String) -> String {
        guard let item = store?.service.items.first(where: { $0.id == itemID }), item.kind == .song || item.kind == .scripture,
              let first = item.slides.first(where: { !$0.isDisabled && HeardWords.normalized($0.text).count >= 3 }) else { return "" }
        return ", first words: " + HeardWords.normalized(first.text).prefix(8).joined(separator: " ")
    }

    /// Does what the AI understood, unless the service has moved on since it was asked.
    func understood(_ answer: DirectorMind.Answer, _ question: Question) {
        guard setup.enabled, !holding, Date().timeIntervalSince(question.date) < 8, isUp == question.up, decisions.first?.id == question.decided else { return }
        sync()
        let action: DirectorAction? = switch answer.action {
        case "passage": SpokenReference.all(in: HeardWords.split(answer.target), books: knownBooks()).last.map { .passage($0) }
        case "bible": books.first { HeardWords.split($0.name) == HeardWords.split(answer.target) }.map { .openBible(book: $0.name) }
        case "item": Int(answer.target.filter(\.isNumber)).flatMap { question.items.indices.contains($0 - 1) ? question.items[$0 - 1] : nil }.flatMap { $0.id == brain.situation.currentItemID ? nil : .item(id: $0.id, title: $0.title) }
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
        if let action { take(brain.understood(action, sure: answer.sure, why: answer.why.isEmpty ? "understood from what was said" : answer.why, voice: question.voice, end: question.end, at: now), heardAt: question.date) }
        // It read the words behind the suggestion, and nobody asked for anything.
        else if answer.action == "none", let id = question.card { take(brain.leaveCard(id), heardAt: question.date) }
    }

    /// In steady words, the change is timed to the end of the slide's last word, because the engine gives a word a
    /// moment after it is said.
    private func keepPace(_ transcript: HeardTranscript, _ voice: Voice) {
        // Another microphone's words don't stop the one being timed.
        if pacing == voice { pace?.cancel() }
        guard brain.isOnLastWord(voice), !holding else { return }
        let times = transcript.words.suffix(6).map(\.at)
        let gaps = zip(times, times.dropFirst()).map { $1.timeIntervalSince($0) }.filter { $0 > 0.05 }.sorted()
        guard gaps.count >= 3 else { return }
        let gap = gaps[gaps.count / 2]
        guard gap < 1.2 else { return }
        pace?.cancel()
        pacing = voice
        pace = Task { [weak self] in
            // The engine is about a quarter of a second behind the voice.
            try? await Task.sleep(for: .seconds(max(0.12, gap - 0.25)))
            guard let self, !Task.isCancelled, !self.holding, self.setup.enabled else { return }
            self.take(self.brain.finishByPace(voice, at: Date()), heardAt: Date())
        }
    }

    /// Checks which verse is being read against every Bible here, because the reader's may not be the one on screen.
    private func lookUpReading(_ transcript: HeardTranscript) {
        let waiting: SpokenReference? = if case .passage(let reference) = card?.action { reference } else { nil }
        guard !lookingUp, let verses, waiting != nil || brain.situation.live == .reading else { return }
        let near = waiting.map { ($0.book.code, $0.chapter) } ?? brain.situation.open.map { ($0.book.code, $0.chapter) }
        let words = transcript.last(14)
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
    private func sync() {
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
                brain.follow("bible|\(browser.state.reference ?? "")|\(slides.count)|\(chapter.slides.first?.id ?? "")") { Self.reading(chapter) }
                brain.moved(to: live, occurrence: 1)
            } else if let item, let slideID {
                next.live = switch item.kind { case .song: .song; case .scripture: .reading; case .message: .sermon; case .announcement: .other }
                brain.situation = next
                let points = item.kind == .message || item.kind == .announcement
                brain.follow("item|\(item.id)|\(revision)") { PlaceFinder(style: points ? .points : .words, entries: PlaceFinder.entries(of: item)) }
                brain.moved(to: slideID, occurrence: position?.occurrence ?? 1)
            } else {
                next.live = .nothing
                brain.situation = next
                brain.follow(nil) { nil }
            }
        }
        if card != brain.card { card = brain.card }
    }

    /// The names of a presentation's sections, or its slides' labels where it has none.
    private static func parts(of item: ServiceItem) -> [String] {
        if let sections = item.sections, !sections.isEmpty { return sections.map(\.name) }
        var seen: Set<String> = []
        return item.slides.map(\.label).filter { !$0.isEmpty && $0 != "Slide" && seen.insert($0).inserted }
    }

    /// A chapter on the Bible page: the chosen passage plays through, and the rest is there when the reader goes on.
    private static func reading(_ chapter: ScriptureBrowser.Chapter) -> PlaceFinder {
        PlaceFinder(style: .words, entries: chapter.slides.enumerated().map { index, slide in
            // Only the verse's own words: not its number, or a reference written beneath it.
            let object = slide.objects.first
            var text = object?.text ?? ""
            if let reference = object?.spans?.last { text = String(text.prefix(reference.start)) }
            return .init(slideID: slide.id, occurrence: 1, section: "chapter", words: HeardWords.normalized(text).filter { Int($0) == nil }, text: text, inOrder: chapter.chosen.contains(index))
        })
    }

    private func learnService(_ store: StudioStore) {
        let bible = BibleLibrary.shared.inUse(store.showSetup.bible.translation)
        if let bible, knownBible != bible.id, let text = try? Bibles.text(bible) {
            knownBible = bible.id
            books = text.books.map { SpokenReference.Book(name: $0.name, code: $0.code, verses: $0.verseCounts) }
            brain.situation.books = books
            knownService = nil
        }
        guard knownService != store.service else { return }
        knownService = store.service
        revision += 1
        let items = store.service.items
        brain.situation.items = items.map { .init(id: $0.id, title: $0.title, kind: $0.kind) }
        var prepared: Set<String> = []
        for item in items where item.kind != .song {
            let said = item.title + " " + item.slides.map { $0.label + " " + $0.text }.joined(separator: " ")
            for reference in SpokenReference.all(in: HeardWords.split(said), books: books) { prepared.insert("\(reference.book.code) \(reference.chapter)") }
        }
        brain.situation.prepared = prepared
        // How each song and reading begins, to notice when one does.
        brain.setOpenings(items.filter { $0.kind == .song || $0.kind == .scripture }.compactMap { item in
            guard let first = item.slides.first(where: { !$0.isDisabled && HeardWords.normalized($0.text).count >= 3 }) else { return nil }
            return (.init(id: item.id, title: item.title, kind: item.kind), HeardWords.normalized(first.text))
        })
        for listener in listeners.values { listener.expect(hints) }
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

    private func take(_ outcomes: [DirectorBrain.Outcome], heardAt: Date) {
        for outcome in outcomes {
            switch outcome {
            case .act(let action, let why): act(action, why: why, heardAt: heardAt)
            // Having the chapter's slides made means showing one takes no time.
            case .prepare(let reference): if brain.situation.live != .reading, let store { _ = try? store.perform("get_scripture_passage", ["reference": reference.text]) }
            case .offered, .withdrawn: break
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
            note(action.title, why, ok: true, heardAt)
        } catch { note(action.title, error.localizedDescription, ok: false, heardAt) }
        sync()
    }

    private func note(_ title: String, _ why: String, ok: Bool, _ heardAt: Date) {
        let now = Date()
        decisions = Array(([Decision(date: now, title: title, why: why, ok: ok, milliseconds: Int(now.timeIntervalSince(heardAt) * 1000))] + decisions).prefix(50))
        ShowAutomation.shared.log("Director", title + ": " + why, ok: ok)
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
