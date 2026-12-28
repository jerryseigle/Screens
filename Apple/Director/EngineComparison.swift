import AVFoundation
import Foundation

/// Scores engines that heard the same sound: how many of the slides' words each one gave, which gave a word first, and
/// how often each took a word back.
struct EngineScore {
    /// What one engine gave for one microphone.
    struct Ear {
        struct Word { let text: String, given: Date }
        private(set) var words: [Word] = []
        private(set) var total = 0
        private(set) var tookBack = 0
        /// How many words have been compared with the other engine's, and written in the log.
        var compared = 0, written = 0
        var first: Int { total - words.count }

        /// Takes the engine's latest words. A word that only moved keeps the time it was first given.
        mutating func hear(tail: [String], count: Int, at now: Date) {
            let start = count - tail.count, from = max(0, start - first), old = words
            func near(_ text: String, _ index: Int, _ texts: (Int) -> String?) -> Int? { [0, -1, 1, -2, 2].map { index + $0 }.first { texts($0) == text } }
            var next = Array(old.prefix(from))
            for (offset, text) in tail.enumerated() where start + offset >= first {
                let index = start + offset - first
                next.append(near(text, index) { $0 >= from && old.indices.contains($0) ? old[$0].text : nil }.map { old[$0] } ?? Word(text: text, given: now))
            }
            for index in old.indices where index >= from && near(old[index].text, index, { next.indices.contains($0) ? next[$0].text : nil }) == nil { tookBack += 1 }
            words = next.suffix(400)
            total = count
        }

        func text(from: Date, to: Date) -> [String] { words.filter { $0.given >= from && $0.given <= to }.map(\.text) }
    }

    struct Total { var right = 0, of = 0, first = 0 }

    let engines: [SpeechEngineKind]
    private(set) var totals: [SpeechEngineKind: Total] = [:]
    /// Seconds from the first engine giving a word to the second giving the same one.
    private(set) var gaps: [Double] = []
    var ears: [Int: [SpeechEngineKind: Ear]] = [:]
    private var tookBack: [SpeechEngineKind: Int] = [:]

    init(_ engines: [SpeechEngineKind]) { self.engines = engines }

    mutating func hear(_ engine: SpeechEngineKind, tail: [String], count: Int, voice: Int, at now: Date) {
        ears[voice, default: [:]][engine, default: Ear()].hear(tail: tail, count: count, at: now)
    }

    /// A microphone was opened again, so its engines count from nothing.
    mutating func open(_ voice: Int) {
        for (engine, ear) in ears[voice] ?? [:] { tookBack[engine, default: 0] += ear.tookBack }
        ears[voice] = nil
    }

    func changed(_ engine: SpeechEngineKind) -> Int { tookBack[engine, default: 0] + ears.values.reduce(0) { $0 + ($1[engine]?.tookBack ?? 0) } }

    /// Scores a slide's words against what was heard while it was up. Nil when neither engine heard it, so words nobody
    /// sang count against neither.
    mutating func slide(_ words: [String], voice: Int, from: Date, to: Date) -> [SpeechEngineKind: Int]? {
        let words = Self.spelled(words), right = Dictionary(uniqueKeysWithValues: engines.map { engine in
            // Words come a little after they are said, and a slide goes up a little before.
            (engine, Self.pairs(words, Self.spelled(HeardWords.normalized(ears[voice]?[engine]?.text(from: from.addingTimeInterval(-2), to: to.addingTimeInterval(2.5)) ?? []))).count)
        })
        guard words.count >= 4, right.values.contains(where: { $0 >= 3 }) else { return nil }
        for engine in engines { totals[engine, default: Total()].right += right[engine]!; totals[engine, default: Total()].of += words.count }
        return right
    }

    /// One engine writes 3 and another three, and both are right.
    static func spelled(_ words: [String]) -> [String] {
        let numbers = NumberFormatter()
        numbers.numberStyle = .spellOut
        numbers.locale = Locale(identifier: "en-US")
        return words.flatMap { word in Int(word).flatMap { numbers.string(from: NSNumber(value: $0)) }.map(HeardWords.split) ?? [word] }
    }

    /// Finds the words both gave, once neither will change them, and which gave each first.
    mutating func compare(before: Date) {
        for voice in ears.keys {
            guard engines.count == 2, var one = ears[voice]?[engines[0]], var two = ears[voice]?[engines[1]] else { continue }
            func fresh(_ ear: Ear) -> [Ear.Word] { ear.words.dropFirst(max(0, ear.compared - ear.first)).prefix { $0.given < before } }
            let first = fresh(one), second = fresh(two), pairs = Self.pairs(first.map(\.text), second.map(\.text))
            for (a, b) in pairs {
                let gap = second[b].given.timeIntervalSince(first[a].given)
                // Further apart than this, it is the same word said another time.
                guard abs(gap) < 4 else { continue }
                gaps.append(gap)
                if abs(gap) > 0.05 { totals[engines[gap > 0 ? 0 : 1], default: Total()].first += 1 }
            }
            guard let last = pairs.last else { continue }
            one.compared = max(one.compared, one.first) + last.0 + 1
            two.compared = max(two.compared, two.first) + last.1 + 1
            ears[voice]?[engines[0]] = one
            ears[voice]?[engines[1]] = two
        }
    }

    /// Words an engine has settled on and that aren't in the log yet.
    mutating func unwritten(_ engine: SpeechEngineKind, voice: Int, before: Date) -> String {
        guard var ear = ears[voice]?[engine] else { return "" }
        let new = ear.words.dropFirst(max(0, ear.written - ear.first)).prefix { $0.given < before }
        ear.written = max(ear.written, ear.first) + new.count
        ears[voice]?[engine] = ear
        return new.map(\.text).joined(separator: " ")
    }

    /// The middle gap, which a few odd ones don't move. Above zero, the first engine is sooner.
    var gap: Double? { gaps.isEmpty ? nil : gaps.sorted()[gaps.count / 2] }

    static func percent(_ total: Total) -> Int { total.of == 0 ? 0 : Int((Double(total.right) / Double(total.of) * 100).rounded()) }

    var accuracy: String {
        engines.allSatisfy { totals[$0]?.of ?? 0 == 0 } ? "No song or reading has been scored yet."
            : engines.map { let total = totals[$0] ?? Total(); return "\($0.title) \(Self.percent(total))% (\(total.right) of \(total.of) words)" }.joined(separator: ", ")
    }
    var speed: String {
        guard let gap else { return "No word has been given by both yet." }
        let sooner = abs(gap) <= 0.05 ? "about the same" : String(format: "%@ is usually %.1f seconds sooner", engines[gap > 0 ? 0 : 1].title, abs(gap))
        return sooner + " (first with " + engines.map { "\($0.title) \(totals[$0]?.first ?? 0)" }.joined(separator: ", ") + " of \(gaps.count) words)"
    }
    var changes: String { engines.map { "\($0.title) \(changed($0))" }.joined(separator: ", ") }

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

/// Compares NVIDIA Nemotron with Apple Fast while a service runs. Both hear the same sound. The engine chosen in Sound
/// Engine runs the slides, the other only listens, and Director's log says how each did.
@MainActor
final class EngineComparison: ObservableObject {
    static let shared = EngineComparison()
    static let engines: [SpeechEngineKind] = [.nemotron, .live]

    @Published private(set) var score = EngineScore(engines)
    /// Microphones both engines hear, and since when.
    private var both: [Int: Date] = [:]
    private var working = EngineScore(engines)
    private struct Slide { let key: String, name: String, words: [String], from: Date; var to: Date? }
    private var up: Slide?
    private var ended: [Slide] = []
    private var nextWrite = Date.distantPast

    func register(in store: StudioStore) {
        let state = CommandField.structure([
            CommandField("on", "boolean", "Both engines listen. set_director changes it with compare_engines."), CommandField("listening", "array", "Input channels both are hearing now.", items: ["type": "integer"]),
            CommandField("engines", "array", "Each engine with slide_words_right, slide_words (in songs and readings), percent_right, given_first (words it gave before the other) and changed (words it took back or changed after giving them).", items: ["type": "object"]),
            CommandField("words_compared", "integer", "Words both gave."), CommandField("nemotron_sooner_by", "number", "Seconds NVIDIA Nemotron is usually ahead of Apple Fast. Below zero, Apple Fast is ahead.", required: false),
            CommandField("summary", "string", "The scores in words.")
        ])
        func record() -> JSONRecord {
            publish(at: Date())
            var result: JSONRecord = ["on": store.showSetup.director.comparesEngines, "listening": both.keys.sorted(), "words_compared": score.gaps.count, "summary": "Accuracy: \(score.accuracy). Speed: \(score.speed). Words changed afterward: \(score.changes)."]
            result["engines"] = score.engines.map { engine -> JSONRecord in
                let total = score.totals[engine] ?? .init()
                return ["engine": engine.rawValue, "title": engine.title, "slide_words_right": total.right, "slide_words": total.of, "percent_right": EngineScore.percent(total), "given_first": total.first, "changed": score.changed(engine)]
            }
            result["nemotron_sooner_by"] = score.gap.map { ($0 * 100).rounded() / 100 }
            return result
        }
        store.registerNativeTool(name: "get_engine_comparison", description: "Read how NVIDIA Nemotron and Apple Fast compare on the same sound, as Settings › Director › Sound Engine shows: how many of the slides' words each got right in songs and readings, which gives words sooner, and how many each changed afterward. get_director_log has every slide's score and what each heard.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { _ in record() }
        store.registerNativeTool(name: "restart_engine_comparison", description: "Start the comparison of NVIDIA Nemotron and Apple Fast over from nothing, as Start over does. The log keeps the earlier scores.",
                                 inputs: CommandField.structure([]), outputSchema: state) { [self] _ in restart(); return record() }
    }

    private func restart() {
        if !working.gaps.isEmpty || !working.totals.isEmpty { Director.shared.log(.compared, "started over") }
        working = EngineScore(Self.engines)
        ended = []
        for voice in both.keys { both[voice] = Date() }
        if up != nil { up = Slide(key: up!.key, name: up!.name, words: up!.words, from: Date()) }
        score = working
    }

    func opened(_ voice: Int) { working.open(voice); both[voice] = nil }
    func closed(_ voice: Int) { both[voice] = nil }
    func bothHear(_ voice: Int) {
        both[voice] = Date()
        Director.shared.log(.compared, "NVIDIA Nemotron and Apple Fast both hear channel \(voice)")
    }
    func couldNotStart(_ engine: SpeechEngineKind, _ why: String) { Director.shared.log(.problem, "\(engine.title) isn't being compared: \(why)") }

    func hear(_ engine: SpeechEngineKind, _ heard: SpeechHeard, voice: Int) {
        working.hear(engine, tail: heard.tail, count: heard.count, voice: voice, at: Date())
    }

    /// The song or Scripture slide that is up, or nil.
    func show(_ key: String?, name: @autoclosure () -> String, words: @autoclosure () -> [String]) {
        guard !both.isEmpty || up != nil, key != up?.key else { return }
        if var slide = up { slide.to = Date(); ended.append(slide) }
        up = both.isEmpty ? nil : key.map { Slide(key: $0, name: name(), words: words(), from: Date()) }
    }

    /// Scores slides once both engines have had time to finish their words, and writes what each heard.
    func tick() {
        let now = Date()
        guard !both.isEmpty || !ended.isEmpty else { return }
        while let slide = ended.first, let to = slide.to, now.timeIntervalSince(to) > 3 {
            ended.removeFirst()
            for (voice, since) in both.sorted(by: { $0.key < $1.key }) where slide.from >= since {
                guard let right = working.slide(slide.words, voice: voice, from: slide.from, to: to) else { continue }
                Director.shared.log(.compared, "\(slide.name), channel \(voice): " + working.engines.map { "\($0.title) \(right[$0] ?? 0) of \(slide.words.count)" }.joined(separator: ", "))
                publish(at: now)
                Director.shared.log(.compared, "so far: \(score.accuracy). \(score.speed). Changed afterward: \(score.changes)")
            }
        }
        guard now >= nextWrite else { return }
        nextWrite = now.addingTimeInterval(10)
        for voice in both.keys.sorted() {
            for engine in working.engines {
                let text = working.unwritten(engine, voice: voice, before: now.addingTimeInterval(-4))
                if !text.isEmpty { Director.shared.log(.compared, "\(engine.title), channel \(voice), heard: \(text)") }
            }
        }
        publish(at: now)
    }

    private func publish(at now: Date) {
        working.compare(before: now.addingTimeInterval(-5))
        score = working
    }
}

/// Two engines hearing one microphone's same sound. The first one's words are used, and the other's are only scored.
@MainActor
final class ComparedSpeech: SpeechEngine {
    private nonisolated let used: SpeechEngine, other: SpeechEngine
    private let kinds: (used: SpeechEngineKind, other: SpeechEngineKind), voice: Int
    private var stopped = false

    init(_ used: SpeechEngineKind, _ other: SpeechEngineKind, voice: Int) {
        kinds = (used, other)
        self.voice = voice
        self.used = SpeechEngines.make(used)
        self.other = SpeechEngines.make(other)
    }

    func start(language: String, hints: [String], format: AVAudioFormat, heard: @escaping (SpeechHeard) -> Void) async throws {
        let comparison = EngineComparison.shared, voice = voice, kinds = kinds, other = other
        comparison.opened(voice)
        try await used.start(language: language, hints: hints, format: format) { words in
            comparison.hear(kinds.used, words, voice: voice)
            heard(words)
        }
        // Director never waits for the engine that only listens, or stops because of it.
        Task {
            do {
                try await other.start(language: language, hints: hints, format: format) { comparison.hear(kinds.other, $0, voice: voice) }
                if stopped { other.stop() } else { comparison.bothHear(voice) }
            } catch { comparison.couldNotStart(kinds.other, error.localizedDescription) }
        }
    }

    nonisolated func hear(_ buffer: AVAudioPCMBuffer) { used.hear(buffer); other.hear(buffer) }
    func expect(_ hints: [String]) { used.expect(hints); other.expect(hints) }
    func stop() {
        stopped = true
        used.stop()
        other.stop()
        EngineComparison.shared.closed(voice)
    }
}
