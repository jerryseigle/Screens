import AVFoundation
import Foundation

/// Puts what ElevenLabs says together: the sentences it has finished, then any it may still change.
struct ServiceWords {
    private struct Sentence { let number: Int; var words: [String]; var isDone: Bool }
    private var settled: [String] = []
    /// Usually one. While one line takes over from another, the last of the old and the first of the new are both open.
    private var open: [Sentence] = []
    private var settledUpTo = -1
    private var forgotten = 0

    /// Nil when nothing changed. Sentences are numbered in the order they were said.
    mutating func take(_ text: String, isFinal: Bool, sentence number: Int) -> SpeechHeard? {
        guard number > settledUpTo else { return nil }
        // Some describe sounds that aren't words, such as (music), which nobody said.
        let words = HeardWords.split(text.replacingOccurrences(of: #"\([^)]*\)|\[[^\]]*\]"#, with: " ", options: .regularExpression))
        // An empty one that isn't final only says the line is still open.
        guard isFinal || !words.isEmpty else { return nil }
        let before = settled + open.flatMap(\.words), next = Sentence(number: number, words: words, isDone: isFinal)
        if let place = open.firstIndex(where: { $0.number == number }) { open[place] = next } else { open.insert(next, at: open.firstIndex { $0.number > number } ?? open.count) }
        settle()
        guard settled + open.flatMap(\.words) != before else { return nil }
        if settled.count > 80 { forgotten += settled.count - 60; settled = Array(settled.suffix(60)) }
        let all = settled + open.flatMap(\.words)
        return SpeechHeard(tail: Array(all.suffix(60)), count: forgotten + all.count)
    }

    /// They stay in the order they were said, whichever is finished first.
    private mutating func settle() {
        while let first = open.first, first.isDone { settled += first.words; settledUpTo = first.number; open.removeFirst() }
    }

    /// The line these came on has ended, so they stay as they are.
    mutating func end(upTo number: Int) {
        for index in open.indices where open[index].number <= number { open[index].isDone = true }
        settle()
    }
}

/// ElevenLabs Scribe v3 Live, the premium engine. It is the only one that sends sound away, and it costs money for the time
/// it listens. So it gets one microphone feed, whoever comes first in MicrophoneOrder, and nothing at all while that is
/// silent. Each line to it is opened with a pass from Screens Cloud (DirectorPremium) that lasts a few minutes, and the
/// next takes over between two words.
@MainActor
final class ElevenLabsSpeech: SpeechEngine {
    struct Piece { let role: MicrophoneRole; let sound: Data }

    /// Hands sound from the input's thread to the line, as 16-bit samples, 16,000 a second.
    final class Feed: @unchecked Sendable {
        static let rate = 16_000.0
        private let lock = NSLock()
        private var converter: AVAudioConverter?
        private var format: AVAudioFormat?
        private var waiting: [(role: MicrophoneRole, samples: [Int16])] = []
        private var lastSound = Date.distantPast
        private var isOpen = false
        private var loud = 0.0, softFor = 0.0, level = 0.0
        /// Below this is an input with nothing playing into it, about 60 dB down.
        private static let silence: Int16 = 33
        /// Someone talking or singing is above this, about 40 dB down, and the noise of an empty room is below it.
        private static let voice: Int16 = 328
        /// Seconds of sound loud enough to be a voice since this was last set.
        var loudFor: Double { get { lock.withLock { loud } } set { lock.withLock { loud = newValue } } }
        /// A breath between two words, where nothing is lost by changing lines.
        var isBetweenWords: Bool { lock.withLock { softFor > 0.12 } }

        func open(from: AVAudioFormat) throws {
            guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Self.rate, channels: 1, interleaved: true),
                  let converter = AVAudioConverter(from: from, to: format) else { throw StudioError("This engine can't use this sound input.") }
            // Waiting to fill the converter would hold back the newest sound.
            converter.primeMethod = .none
            lock.withLock { self.format = format; self.converter = converter }
        }
        func close() { lock.withLock { converter = nil; waiting = [] } }

        /// While nothing is being sent, half a second is kept so the first word isn't cut. While it is, ten seconds are,
        /// so a line that drops for a moment loses nothing.
        var sends: Bool { get { lock.withLock { isOpen } } set { lock.withLock { isOpen = newValue } } }
        var quietFor: Double { lock.withLock { Date().timeIntervalSince(lastSound) } }

        func give(_ buffer: AVAudioPCMBuffer, from role: MicrophoneRole) {
            lock.withLock {
                guard let converter, let format,
                      let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate + 16)) else { return }
                var used = false
                converter.convert(to: out, error: nil) { _, status in
                    status.pointee = used ? .noDataNow : .haveData
                    defer { used = true }
                    return used ? nil : buffer
                }
                guard out.frameLength > 0, let samples = out.int16ChannelData else { return }
                let new = UnsafeBufferPointer(start: samples[0], count: Int(out.frameLength)), seconds = Double(new.count) / Self.rate
                if new.contains(where: { $0 > Self.silence || $0 < -Self.silence }) { lastSound = Date() }
                if new.contains(where: { $0 > Self.voice || $0 < -Self.voice }) { loud += seconds }
                let now = (new.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(new.count)).squareRoot()
                softFor = now < max(level * 0.35, Double(Self.voice) / 3) ? softFor + seconds : 0
                level += (now - level) * min(1, seconds / 2)
                if waiting.last?.role == role { waiting[waiting.count - 1].samples += new } else { waiting.append((role, Array(new))) }
                var extra = waiting.reduce(0) { $0 + $1.samples.count } - Int(Self.rate * (isOpen ? 10 : 0.5))
                while extra > 0, let first = waiting.first {
                    if first.samples.count <= extra { waiting.removeFirst() } else { waiting[0].samples.removeFirst(extra) }
                    extra -= first.samples.count
                }
            }
        }

        /// The sound that has arrived, at most a second of it.
        func take() -> Piece? {
            lock.withLock {
                guard let first = waiting.first else { return nil }
                let samples = Array(first.samples.prefix(Int(Self.rate)))
                if samples.count == first.samples.count { waiting.removeFirst() } else { waiting[0].samples.removeFirst(samples.count) }
                return Piece(role: first.role, sound: samples.withUnsafeBufferPointer { Data(buffer: $0) })
            }
        }
    }

    enum Message: Equatable {
        /// A sentence so far, or as it ended.
        case words(String, isFinal: Bool)
        case refused(String), dropped(String), other
    }

    static func message(_ data: Data) -> Message {
        guard let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .other }
        let type = fields["message_type"] as? String ?? "", why = fields["error"] as? String ?? type
        switch type {
        case "partial_transcript": return .words(fields["text"] as? String ?? "", isFinal: false)
        case "committed_transcript": return .words(fields["text"] as? String ?? "", isFinal: true)
        // Trying again can't put these right.
        case "quota_exceeded", "unaccepted_terms": return .refused("ElevenLabs isn't available right now.")
        case "invalid_request", "input_error": return .refused("ElevenLabs couldn't use the sound: \(why)")
        // A pass that was used or is too old. The next one is new.
        case "auth_error", "error", "transcriber_error", "rate_limited", "queue_overflow", "resource_exhausted", "session_time_limit_exceeded", "chunk_size_exceeded", "insufficient_audio_activity":
            return .dropped(why)
        // Including commit_throttled: there was too little new sound to end a sentence with.
        default: return .other
        }
    }

    static func request(token: String, language: String, address: String = "wss://api.elevenlabs.io/v1/speech-to-text/realtime") -> URLRequest {
        var parts = URLComponents(string: address)!
        parts.queryItems = [
            URLQueryItem(name: "model_id", value: "scribe_v3_live"), URLQueryItem(name: "audio_format", value: "pcm_16000"),
            // It ends a sentence at a pause by itself.
            URLQueryItem(name: "language_code", value: Locale(identifier: language).language.languageCode?.identifier ?? "en"), URLQueryItem(name: "commit_strategy", value: "vad"),
            URLQueryItem(name: "token", value: token)
        ]
        return URLRequest(url: parts.url!, timeoutInterval: 10)
    }

    /// One line to ElevenLabs, for as long as its pass lasts.
    private final class Line {
        let number: Int, socket: URLSessionWebSocketTask, ends: Date
        var failure: Error?
        /// ElevenLabs has answered on it.
        var isUp = false
        var isClosing = false
        var sentence = 0
        /// Whose sound is being sent, whose words are coming back, and who comes next once the sentence before has ended.
        var sending: MicrophoneRole?, saying: MicrophoneRole?
        var next: (role: MicrophoneRole, at: Date)?
        var id: Int { number * 100_000 + sentence }

        init(number: Int, request: URLRequest, seconds: Int) {
            self.number = number
            socket = URLSession.shared.webSocketTask(with: request)
            ends = Date().addingTimeInterval(Double(seconds))
            socket.resume()
        }

        /// Sound isn't waited for, so a slow line never holds up the rest.
        func send(_ sound: Data, endsSentence: Bool = false) {
            socket.send(.string(#"{"message_type":"input_audio_chunk","audio_base_64":"\#(sound.base64EncodedString())","commit":\#(endsSentence),"sample_rate":16000}"#)) { _ in }
        }

        func send(_ piece: Piece) {
            if let sending, sending != piece.role {
                // Two people's words are never put into one sentence.
                send(Data(), endsSentence: true)
                next = (piece.role, Date())
            }
            if saying == nil { saying = piece.role }
            sending = piece.role
            send(piece.sound)
        }

        /// Asks for the last words, and closes once they have had time to come.
        func finish() {
            isClosing = true
            send(Data(), endsSentence: true)
            let socket = socket
            Task { try? await Task.sleep(for: .seconds(1.5)); socket.cancel(with: .normalClosure, reason: nil) }
        }
        func hangUp() { isClosing = true; socket.cancel(with: .normalClosure, reason: nil) }
    }

    private struct Refused: LocalizedError { let why: String; let comesBack: Bool; var errorDescription: String? { why } }
    private struct Dropped: LocalizedError { let why: String; var errorDescription: String? { why } }
    private struct WentQuiet: Error {}

    private nonisolated let feed = Feed()
    private var running: Task<Void, Never>?
    private var words: [MicrophoneRole: ServiceWords] = [:]
    private var lines = 0
    private var failures = 0
    /// Seconds of sound without a word before the line is opened again. ElevenLabs can stop answering with its line still
    /// open. The other engines seldom go longer than this in a service.
    var goesQuietAfter = 15.0
    /// The line was opened again because no words came, and none have come since.
    private var triedAgain = false
    /// Where it answers. Only the checks change it, to a stand-in on this computer.
    var request: (_ token: String, _ language: String) -> URLRequest = { ElevenLabsSpeech.request(token: $0, language: $1) }
    var pass: (_ seconds: Int?) async throws -> DirectorPremium.Pass = { try await DirectorPremium.shared.pass(seconds: $0) }
    /// It gave up, with the reason and whether it is worth trying again later. Another engine takes over.
    var gaveUp: (String, Bool) -> Void = { SpeechEngines.shared.stopped(.elevenLabs, $0, comesBack: $1) }

    func start(language: String, hints: [String], format: AVAudioFormat, heard: @escaping (SpeechHeard) -> Void) async throws {
        try feed.open(from: format)
        running = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.feed.quietFor > 1 { try? await Task.sleep(for: .milliseconds(50)); continue }
                do { try await self.listen(language, heard) } catch {
                    if Task.isCancelled { return }
                    if error is WentQuiet {
                        Director.shared.log(.problem, "Premium gave no words for \(Int(self.goesQuietAfter)) seconds of sound. " + (self.triedAgain ? "Opening its line again didn't help." : "Its line is opened again."))
                        if self.triedAgain { return self.gaveUp("Premium's sound engine stopped giving words.", true) }
                        self.triedAgain = true
                        continue
                    }
                    if let refused = error as? Refused { return self.gaveUp(refused.why, refused.comesBack) }
                    self.failures += 1
                    // Each try uses up a pass, so a network that blocks ElevenLabs isn't tried for long.
                    if self.failures > 2 { return self.gaveUp("Premium's sound engine can't be reached from here.", true) }
                    try? await Task.sleep(for: .milliseconds(300 * self.failures))
                }
            }
        }
    }

    private func open(_ language: String, _ heard: @escaping (SpeechHeard) -> Void) async throws -> Line {
        let pass: DirectorPremium.Pass
        // After trouble a short one is asked for, because a pass is used up whether its line works or not.
        do { pass = try await self.pass(failures > 0 || triedAgain ? 60 : nil) } catch let none as DirectorPremium.NoPass { throw Refused(why: none.why, comesBack: none.comesBack) }
        try Task.checkCancellation()
        lines += 1
        let line = Line(number: lines, request: request(pass.token, language), seconds: pass.seconds)
        Task { [weak self] in
            do {
                while true {
                    let data: Data
                    switch try await line.socket.receive() {
                    case .string(let text): data = Data(text.utf8)
                    case .data(let raw): data = raw
                    @unknown default: continue
                    }
                    guard let self else { return }
                    line.isUp = true
                    try self.take(Self.message(data), line, heard)
                }
            } catch { if line.failure == nil { line.failure = error } }
            // Whatever it had said so far stays as it was.
            self?.endWords(of: line)
        }
        return line
    }

    private func endWords(of line: Line) { for role in words.keys { words[role]?.end(upTo: line.number * 100_000 + 99_999) } }

    /// Listens from the first sound until a pass ends in silence, going from one line to the next without missing a word.
    private func listen(_ language: String, _ heard: @escaping (SpeechHeard) -> Void) async throws {
        feed.sends = true
        defer { feed.sends = false }
        var line = try await open(language, heard)
        feed.loudFor = 0
        var coming: Task<Line, Error>?, ready: Line?, refusal: Error?
        defer {
            if !line.isClosing { line.hangUp() }
            ready?.hangUp()
            if let coming { coming.cancel(); Task { try? await coming.value.hangUp() } }
        }
        while true {
            try Task.checkCancellation()
            if let failure = line.failure { throw failure }
            if feed.loudFor > goesQuietAfter { throw WentQuiet() }
            while let piece = feed.take() { line.send(piece) }
            let left = line.ends.timeIntervalSinceNow
            // Both run while they overlap, so not sooner than it takes to open one.
            if left < 6, coming == nil, ready == nil, refusal == nil, feed.quietFor < 5 {
                let task = Task { try await self.open(language, heard) }
                coming = task
                Task { do { ready = try await task.value } catch { refusal = error }; coming = nil }
            }
            if let next = ready, next.failure == nil, next.isUp, feed.isBetweenWords || left < 1.5 {
                line.finish()
                line = next
                ready = nil
                feed.loudFor = 0
            } else if left < 0.5 {
                line.finish()
                // The last of the time is used before another engine takes over.
                if let refusal { throw refusal }
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    private func take(_ message: Message, _ line: Line, _ heard: (SpeechHeard) -> Void) throws {
        guard running?.isCancelled == false else { return }
        switch message {
        case .words(let text, let isFinal):
            failures = 0
            if !text.isEmpty { feed.loudFor = 0; triedAgain = false }
            // The sentence before was never ended, because there was too little of it.
            if let next = line.next, Date().timeIntervalSince(next.at) > 1.5 { line.saying = next.role; line.next = nil }
            let role = line.saying ?? .lead
            if var new = words[role, default: ServiceWords()].take(text, isFinal: isFinal, sentence: line.id) { new.role = role; heard(new) }
            if isFinal {
                line.sentence += 1
                if let next = line.next { line.saying = next.role; line.next = nil }
            }
        case .refused(let why): throw Refused(why: why, comesBack: true)
        case .dropped(let why): if !line.isClosing { throw Dropped(why: why) }
        case .other: break
        }
    }

    nonisolated func hear(_ buffer: AVAudioPCMBuffer) { feed.give(buffer, from: .lead) }
    nonisolated func hear(_ buffer: AVAudioPCMBuffer, from role: MicrophoneRole) { feed.give(buffer, from: role) }

    /// It can be told what to expect. It isn't yet, because it hears well without it.
    func expect(_ hints: [String]) {}

    func stop() {
        running?.cancel()
        feed.close()
    }
}
