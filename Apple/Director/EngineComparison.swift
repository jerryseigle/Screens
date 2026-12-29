import AVFoundation
import Foundation

/// Scores engines that heard the same sound: how many of the slides' words each one gave, at first and in the end, which
/// gave a word first, and what each changed after giving it. Director and its AI act on the first words, so a word that
/// is put right a second later came a second late.
struct EngineScore {
    /// What one engine gave for one microphone.
    struct Ear {
        struct Word { var text: String, given: Date, sentence: Int }
        struct Change { let from: String, to: String, after: Double }
        /// Words between two pauses, as they were first given.
        struct Sentence { let number: Int, text: String, began: Date, ended: Date }

        /// The words as they are now, and as each was first given.
        private(set) var words: [Word] = [], firsts: [Word] = []
        private(set) var total = 0
        private(set) var changed = 0
        /// Seconds between giving words and changing them.
        private(set) var delays: [Double] = []
        /// How many words have been compared with each other engine's.
        var compared: [SpeechEngineKind: Int] = [:]
        private var sentence = 0, lastNew = Date.distantPast
        private var settled: [Int: Date] = [:]
        private var closed: [Sentence] = []
        var first: Int { total - words.count }

        /// Takes the engine's latest words and gives what it changed. A word that only moved keeps the time it was given.
        mutating func hear(tail: [String], count: Int, at now: Date) -> [Change] {
            let start = count - tail.count, from = max(0, min(words.count, start - first)), old = Array(words.dropFirst(from)), new = Array(tail.dropFirst(max(0, first - start)))
            var next = Array(words.prefix(from)), changes: [Change] = [], i = 0, j = 0
            for (a, b) in EngineScore.pairs(old.map(\.text), new) + [(old.count, new.count)] {
                let was = Array(old[i..<a]), isEnd = a == old.count
                var then = Array(new[j..<b])
                // At the end, more words than there were are new ones. The rest take the place of what was there.
                let added = isEnd && then.count > was.count ? Array(then.dropFirst(was.count)) : []
                then.removeLast(added.count)
                if isEnd, was.count == 1, then.count == 1, was[0].text.allSatisfy(\.isLetter), then[0].hasPrefix(was[0].text), now.timeIntervalSince(was[0].given) < 1.5 {
                    // The rest of a word that was still being said, which isn't a change of mind.
                    if let index = firsts.lastIndex(where: { $0.text == was[0].text && $0.given == was[0].given }) { firsts[index].text = then[0]; firsts[index].given = now }
                    next.append(Word(text: then[0], given: now, sentence: was[0].sentence))
                } else if !was.isEmpty || !then.isEmpty {
                    let number = was.first?.sentence ?? next.last?.sentence ?? sentence, given = was.first?.given ?? next.last?.given ?? now
                    // A word on each side, so the change can be read.
                    let before = next.last.map { [$0.text] } ?? [], after = b < new.count ? [new[b]] : []
                    changes.append(Change(from: (before + was.map(\.text) + after).joined(separator: " "), to: (before + then + after).joined(separator: " "), after: now.timeIntervalSince(given)))
                    changed += max(was.count, then.count)
                    delays.append(now.timeIntervalSince(given))
                    settled[number] = now
                    next += then.map { Word(text: $0, given: now, sentence: number) }
                }
                if !added.isEmpty {
                    let words = added.map { Word(text: $0, given: now, sentence: sentence) }
                    next += words
                    firsts += words
                    lastNew = now
                }
                if a < old.count { next.append(old[a]) }
                (i, j) = (a + 1, b + 1)
            }
            words = next.suffix(400)
            firsts = firsts.suffix(400)
            total = count
            return changes
        }

        /// The sentence that just ended, at a pause or after a good many words without one.
        mutating func finishedSentence(at now: Date) -> Sentence? {
            let said = firsts.filter { $0.sentence == sentence }
            guard let one = said.first, let last = said.last, now.timeIntervalSince(lastNew) > 1.2 || said.count >= 25 else { return nil }
            let result = Sentence(number: sentence, text: said.map(\.text).joined(separator: " "), began: one.given, ended: last.given)
            sentence += 1
            closed.append(result)
            return result
        }

        /// A sentence that won't change any more, with its last words and how long after it ended it was changed.
        mutating func settledSentence(at now: Date) -> (first: Sentence, text: String, after: Double?)? {
            guard let one = closed.first, now.timeIntervalSince(one.ended) > 5 else { return nil }
            closed.removeFirst()
            return (one, words.filter { $0.sentence == one.number }.map(\.text).joined(separator: " "), settled.removeValue(forKey: one.number).map { $0.timeIntervalSince(one.ended) })
        }

        static func text(_ words: [Word], from: Date, to: Date) -> [String] { words.filter { $0.given >= from && $0.given <= to }.map(\.text) }
    }

    /// Words right when they were first given, right in the end, and how many there were to get.
    struct Right { var atFirst = 0, atLast = 0 }
    struct Total { var right = Right(), of = 0 }
    /// Two engines' speed against each other.
    struct Race {
        let one: SpeechEngineKind, two: SpeechEngineKind
        /// Seconds from the first engine giving a word to the second giving the same one.
        fileprivate(set) var gaps: [Double] = []
        fileprivate(set) var first = (one: 0, two: 0)
        /// The middle gap, which a few odd ones don't move. Above zero, the first engine is sooner.
        var gap: Double? { gaps.isEmpty ? nil : gaps.sorted()[gaps.count / 2] }
        var words: String? {
            guard let gap else { return nil }
            let sooner = abs(gap) <= 0.05 ? "\(one.title) and \(two.title) are about the same" : String(format: "%@ is usually %.1f seconds sooner than %@", (gap > 0 ? one : two).title, abs(gap), (gap > 0 ? two : one).title)
            return sooner + " (first with \(gap > 0 ? first.one : first.two) of \(gaps.count) words, against \(gap > 0 ? first.two : first.one))"
        }
    }

    let engines: [SpeechEngineKind]
    private(set) var totals: [SpeechEngineKind: Total] = [:]
    private(set) var races: [Race]
    var ears: [Int: [SpeechEngineKind: Ear]] = [:]
    /// What microphones that were opened again had changed.
    private var changedBefore: [SpeechEngineKind: (count: Int, delays: [Double])] = [:]

    init(_ engines: [SpeechEngineKind]) {
        self.engines = engines
        races = engines.indices.flatMap { one in engines[(one + 1)...].map { Race(one: engines[one], two: $0) } }
    }

    mutating func hear(_ engine: SpeechEngineKind, tail: [String], count: Int, voice: Int, at now: Date) -> [Ear.Change] {
        ears[voice, default: [:]][engine, default: Ear()].hear(tail: tail, count: count, at: now)
    }

    /// A microphone was opened again, so its engines count from nothing.
    mutating func open(_ voice: Int) {
        for (engine, ear) in ears[voice] ?? [:] { changedBefore[engine, default: (0, [])].count += ear.changed; changedBefore[engine]!.delays += ear.delays }
        ears[voice] = nil
    }
    /// These engines hear it now, so one that gives no word at all is still scored.
    mutating func listen(_ voice: Int, _ engines: [SpeechEngineKind]) { for engine in engines where ears[voice]?[engine] == nil { ears[voice, default: [:]][engine] = Ear() } }

    func changed(_ engine: SpeechEngineKind) -> Int { (changedBefore[engine]?.count ?? 0) + ears.values.reduce(0) { $0 + ($1[engine]?.changed ?? 0) } }
    /// How long after giving words it usually changes them.
    func changesAfter(_ engine: SpeechEngineKind) -> Double? {
        let delays = (changedBefore[engine]?.delays ?? []) + ears.values.flatMap { $0[engine]?.delays ?? [] }
        return delays.isEmpty ? nil : delays.sorted()[delays.count / 2]
    }

    /// Scores a slide's words against what was heard while it was up. Nil when no engine heard it, so words nobody
    /// sang count against none.
    mutating func slide(_ words: [String], voice: Int, from: Date, to: Date) -> [SpeechEngineKind: Right]? {
        // Words come a little after they are said, and a slide goes up a little before.
        let words = Self.spelled(words), from = from.addingTimeInterval(-2), to = to.addingTimeInterval(2.5)
        func right(_ heard: [Ear.Word]?) -> Int { Self.pairs(words, Self.spelled(HeardWords.normalized(Ear.text(heard ?? [], from: from, to: to)))).count }
        let right = Dictionary(uniqueKeysWithValues: (ears[voice] ?? [:]).keys.map { ($0, Right(atFirst: right(ears[voice]?[$0]?.firsts), atLast: right(ears[voice]?[$0]?.words))) })
        guard words.count >= 4, right.values.contains(where: { $0.atLast >= 3 || $0.atFirst >= 3 }) else { return nil }
        for (engine, right) in right { totals[engine, default: Total()].right.atFirst += right.atFirst; totals[engine]!.right.atLast += right.atLast; totals[engine]!.of += words.count }
        return right
    }

    /// One engine writes 3 and another three, and both are right.
    static func spelled(_ words: [String]) -> [String] {
        let numbers = NumberFormatter()
        numbers.numberStyle = .spellOut
        numbers.locale = Locale(identifier: "en-US")
        return words.flatMap { word in Int(word).flatMap { numbers.string(from: NSNumber(value: $0)) }.map(HeardWords.split) ?? [word] }
    }

    /// Finds the words two engines both gave, once neither will change them, and which gave each first.
    mutating func compare(before: Date) {
        for voice in ears.keys {
            for index in races.indices {
                let race = races[index]
                guard var one = ears[voice]?[race.one], var two = ears[voice]?[race.two] else { continue }
                func fresh(_ ear: Ear, _ other: SpeechEngineKind) -> [Ear.Word] { ear.words.dropFirst(max(0, ear.compared[other, default: 0] - ear.first)).prefix { $0.given < before } }
                let first = fresh(one, race.two), second = fresh(two, race.one), pairs = Self.pairs(first.map(\.text), second.map(\.text))
                for (a, b) in pairs {
                    let gap = second[b].given.timeIntervalSince(first[a].given)
                    // Further apart than this, it is the same word said another time.
                    guard abs(gap) < 4 else { continue }
                    races[index].gaps.append(gap)
                    if gap > 0.05 { races[index].first.one += 1 } else if gap < -0.05 { races[index].first.two += 1 }
                }
                guard let last = pairs.last else { continue }
                one.compared[race.two] = max(one.compared[race.two, default: 0], one.first) + last.0 + 1
                two.compared[race.one] = max(two.compared[race.one, default: 0], two.first) + last.1 + 1
                ears[voice]?[race.one] = one
                ears[voice]?[race.two] = two
            }
        }
    }

    static func percent(_ right: Int, _ of: Int) -> Int { of == 0 ? 0 : Int((Double(right) / Double(of) * 100).rounded()) }

    /// The engines that have been scored, the best first.
    private func scored(_ which: KeyPath<Right, Int>) -> [(engine: SpeechEngineKind, right: Int, of: Int)] {
        engines.compactMap { engine in totals[engine].flatMap { $0.of > 0 ? (engine, $0.right[keyPath: which], $0.of) : nil } }.sorted { $0.1 * $1.2 > $1.1 * $0.2 }
    }
    func accuracy(_ which: KeyPath<Right, Int>, _ between: String = ", ") -> String {
        let all = scored(which)
        return all.isEmpty ? "No song or reading has been scored yet" : all.map { "\($0.engine.title) \(Self.percent($0.right, $0.of))% (\($0.right) of \($0.of) words)" }.joined(separator: between)
    }
    func speed(_ between: String = "; ") -> String { races.contains { $0.gap != nil } ? races.compactMap(\.words).joined(separator: between) : "No word has been given by two engines yet" }
    func changes(_ between: String = "; ") -> String {
        engines.filter { engine in totals[engine] != nil || ears.values.contains { $0[engine] != nil } || changedBefore[engine] != nil }
            .map { "\($0.title) \(changed($0))" + (changesAfter($0).map { String(format: ", usually %.1f seconds later", $0) } ?? "") }.joined(separator: between)
    }
    var summary: String { "Right when first given: \(accuracy(\.atFirst)). Right in the end: \(accuracy(\.atLast)). First with the right word: \(speed()). Words changed afterward: \(changes())." }

    /// The words two lists share in order, as places in each.
    static func pairs(_ a: [String], _ b: [String]) -> [(Int, Int)] {
        guard !a.isEmpty, !b.isEmpty else { return [] }
        var best = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in a.indices.reversed() { for j in b.indices.reversed() { best[i][j] = a[i] == b[j] ? best[i + 1][j + 1] + 1 : max(best[i + 1][j], best[i][j + 1]) } }
        var result: [(Int, Int)] = [], i = 0, j = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] { result.append((i, j)); i += 1; j += 1 } else if best[i + 1][j] >= best[i][j + 1] { i += 1 } else { j += 1 }
        }
        return result
    }
}

/// Compares ElevenLabs, NVIDIA Nemotron and Apple Fast while a service runs, whichever are ready. All hear the same sound.
/// The engine chosen in Sound Engine runs the slides, the others only listen, and Director's log says how each did.
@MainActor
final class EngineComparison: ObservableObject {
    static let shared = EngineComparison()
    static let engines: [SpeechEngineKind] = [.elevenLabs, .nemotron, .live]

    @Published private(set) var score = EngineScore(engines)
    /// Microphones every engine compared hears, and since when.
    private var together: [Int: Date] = [:]
    private var working = EngineScore(engines)
    private struct Slide { let key: String, name: String, words: [String], from: Date; var to: Date? }
    private var up: Slide?
    private var ended: [Slide] = []
    private var nextPublish = Date.distantPast

    func register(in store: StudioStore) {
        guard AboutScreens.isForTesting else { return }
        let state = CommandField.structure([
            CommandField("on", "boolean", "The engines all listen. set_director changes it with compare_engines."), CommandField("listening", "array", "Input channels they are all hearing now. Several heard as one go by the first.", items: ["type": "integer"]),
            CommandField("engines", "array", "Each engine with slide_words (in songs and readings), right_at_first and percent_right_at_first (as each word was first given, which is what Director acts on), right_in_the_end and percent_right_in_the_end, changed (words it changed after giving them) and changes_after (how many seconds later it usually does).", items: ["type": "object"]),
            CommandField("speeds", "array", "Each two engines against each other: engine and against, words (that both gave), first (how many of them engine gave sooner), against_first, and sooner_by, the seconds engine is usually ahead, below zero when it is behind.", items: ["type": "object"]),
            CommandField("summary", "string", "The scores in words.")
        ])
        func record() -> JSONRecord {
            publish(at: Date())
            var result: JSONRecord = ["on": store.showSetup.director.comparesEngines, "listening": together.keys.sorted(), "summary": score.summary]
            result["engines"] = score.engines.filter { score.totals[$0] != nil }.map { engine -> JSONRecord in
                let total = score.totals[engine] ?? .init()
                var result: JSONRecord = ["engine": engine.rawValue, "title": engine.title, "slide_words": total.of, "right_at_first": total.right.atFirst, "percent_right_at_first": EngineScore.percent(total.right.atFirst, total.of),
                                          "right_in_the_end": total.right.atLast, "percent_right_in_the_end": EngineScore.percent(total.right.atLast, total.of), "changed": score.changed(engine)]
                result["changes_after"] = score.changesAfter(engine).map { ($0 * 100).rounded() / 100 }
                return result
            }
            result["speeds"] = score.races.compactMap { race in race.gap.map { ["engine": race.one.rawValue, "against": race.two.rawValue, "words": race.gaps.count, "first": race.first.one, "against_first": race.first.two, "sooner_by": ($0 * 100).rounded() / 100] as JSONRecord } }
            return result
        }
        store.registerNativeTool(name: "get_engine_comparison", description: "Read how ElevenLabs, NVIDIA Nemotron and Apple Fast compare on the same sound, as Settings › Director › Sound Engine shows: how many of the slides' words each got right at first and in the end, which gives words sooner, and what each changed afterward. get_director_log has every slide's score, each sentence as it was first given and in the end, and every change with how late it came.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { _ in record() }
        store.registerNativeTool(name: "restart_engine_comparison", description: "Start the comparison of the sound engines over from nothing, as Start over does. The log keeps the earlier scores.",
                                 inputs: CommandField.structure([]), outputSchema: state) { [self] _ in restart(); return record() }
    }

    private func restart() {
        if working.races.contains(where: { !$0.gaps.isEmpty }) || !working.totals.isEmpty { Director.shared.log(.compared, "started over") }
        let listening = working.ears.mapValues { Array($0.keys) }
        working = EngineScore(Self.engines)
        ended = []
        for (voice, engines) in listening { working.listen(voice, engines) }
        for voice in together.keys { together[voice] = Date() }
        if up != nil { up = Slide(key: up!.key, name: up!.name, words: up!.words, from: Date()) }
        score = working
    }

    func opened(_ voice: Int) { working.open(voice); together[voice] = nil }
    func closed(_ voice: Int) { together[voice] = nil }
    func allHear(_ voice: Int, _ engines: [SpeechEngineKind]) {
        working.listen(voice, engines)
        together[voice] = Date()
        Director.shared.log(.compared, engines.map(\.title).joined(separator: ", ") + " all hear channel \(voice)")
    }
    func couldNotStart(_ engine: SpeechEngineKind, _ why: String) { Director.shared.log(.problem, "\(engine.title) isn't being compared: \(why)") }

    func hear(_ engine: SpeechEngineKind, _ heard: SpeechHeard, voice: Int) {
        for change in working.hear(engine, tail: heard.tail, count: heard.count, voice: voice, at: Date()) {
            Director.shared.log(.compared, "\(engine.title), channel \(voice), changed “\(change.from)” to “\(change.to)”, " + String(format: "%.1f seconds later", change.after))
        }
    }

    /// The song or Scripture slide that is up, or nil.
    func show(_ key: String?, name: @autoclosure () -> String, words: @autoclosure () -> [String]) {
        guard !together.isEmpty || up != nil, key != up?.key else { return }
        if var slide = up { slide.to = Date(); ended.append(slide) }
        up = together.isEmpty ? nil : key.map { Slide(key: $0, name: name(), words: words(), from: Date()) }
    }

    /// Scores slides once the engines have had time to finish their words, and writes what each heard.
    func tick() {
        let now = Date()
        guard !together.isEmpty || !ended.isEmpty else { return }
        while let slide = ended.first, let to = slide.to, now.timeIntervalSince(to) > 3 {
            ended.removeFirst()
            for (voice, since) in together.sorted(by: { $0.key < $1.key }) where slide.from >= since {
                guard let right = working.slide(slide.words, voice: voice, from: slide.from, to: to) else { continue }
                Director.shared.log(.compared, "\(slide.name), channel \(voice): " + working.engines.compactMap { engine in right[engine].map { "\(engine.title) \($0.atFirst) right at first and \($0.atLast) in the end" } }.joined(separator: ", ") + ", of \(slide.words.count)")
                publish(at: now)
                Director.shared.log(.compared, "so far: " + score.summary)
            }
        }
        for voice in together.keys.sorted() {
            for engine in working.engines {
                let name = "\(engine.title), channel \(voice), "
                if let said = working.ears[voice]?[engine]?.finishedSentence(at: now) {
                    Director.shared.log(.compared, name + "first gave “\(said.text)”, from \(DirectorLog.clock(said.began)) to \(DirectorLog.clock(said.ended))")
                }
                if let done = working.ears[voice]?[engine]?.settledSentence(at: now), done.text != done.first.text {
                    Director.shared.log(.compared, name + "ended with “\(done.text)”, not “\(done.first.text)”" + (done.after.map { $0 > 0 ? String(format: ". Its last change came %.1f seconds after the words ended", $0) : ". It had settled before the words ended" } ?? ""))
                }
            }
        }
        guard now >= nextPublish else { return }
        nextPublish = now.addingTimeInterval(10)
        publish(at: now)
    }

    private func publish(at now: Date) {
        working.compare(before: now.addingTimeInterval(-5))
        score = working
    }
}

/// Several engines hearing one microphone's same sound. The first one's words are used, and the others' are only scored.
@MainActor
final class ComparedSpeech: SpeechEngine {
    private nonisolated let used: SpeechEngine, others: [SpeechEngine]
    private let kind: SpeechEngineKind, otherKinds: [SpeechEngineKind], voice: Int
    private var stopped = false

    init(_ used: SpeechEngineKind, _ others: [SpeechEngineKind], voice: Int) {
        kind = used
        otherKinds = others
        self.voice = voice
        self.used = SpeechEngines.make(used)
        self.others = others.map(SpeechEngines.make)
    }

    func start(language: String, hints: [String], format: AVAudioFormat, heard: @escaping (SpeechHeard) -> Void) async throws {
        let comparison = EngineComparison.shared, voice = voice, kind = kind
        comparison.opened(voice)
        try await used.start(language: language, hints: hints, format: format) { words in
            comparison.hear(kind, words, voice: voice)
            heard(words)
        }
        // Director never waits for the engines that only listen, or stops because of them.
        Task {
            var listening = [kind]
            for (kind, engine) in zip(otherKinds, others) {
                do {
                    try await engine.start(language: language, hints: hints, format: format) { comparison.hear(kind, $0, voice: voice) }
                    listening.append(kind)
                } catch { comparison.couldNotStart(kind, error.localizedDescription) }
            }
            if stopped { others.forEach { $0.stop() } } else { comparison.allHear(voice, listening) }
        }
    }

    nonisolated func hear(_ buffer: AVAudioPCMBuffer) { used.hear(buffer); for other in others { other.hear(buffer) } }
    func expect(_ hints: [String]) { used.expect(hints); others.forEach { $0.expect(hints) } }
    func stop() {
        stopped = true
        used.stop()
        others.forEach { $0.stop() }
        EngineComparison.shared.closed(voice)
    }
}
