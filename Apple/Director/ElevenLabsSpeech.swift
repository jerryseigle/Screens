import AVFoundation
import Foundation

/// The church's own ElevenLabs account. Its key is kept in the Keychain on this computer and never shown.
enum ElevenLabs {
    private static let account = "elevenlabs.apiKey"
    static let keyPage = URL(string: "https://elevenlabs.io/app/developers/api-keys")!
    static var hasKey: Bool { Keychain.has(account) }
    static var key: String? { Keychain.get(account) }
    static func save(key: String) { Keychain.set(account, key.trimmingCharacters(in: .whitespacesAndNewlines)) }

    /// Only the checks change it, to a stand-in on this computer.
    nonisolated(unsafe) static var address = "wss://api.elevenlabs.io/v1/speech-to-text/realtime"

    static func request(key: String, language: String) -> URLRequest {
        var parts = URLComponents(string: address)!
        parts.queryItems = [
            URLQueryItem(name: "model_id", value: "scribe_v3_live"),
            URLQueryItem(name: "audio_format", value: "pcm_16000"),
            URLQueryItem(name: "language_code", value: Locale(identifier: language).language.languageCode?.identifier ?? "en"),
            // It ends a sentence at a pause by itself. No words are given to expect, so it is judged by what it hears.
            URLQueryItem(name: "commit_strategy", value: "vad")
        ]
        var request = URLRequest(url: parts.url!, timeoutInterval: 10)
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        return request
    }

    /// What the service says, in the parts Screens uses.
    enum Message: Equatable {
        case started, words(String, isFinal: Bool), refused(String), dropped(String), other

        init(_ data: Data) {
            guard let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let type = fields["message_type"] as? String else { self = .other; return }
            let why = fields["error"] as? String ?? type
            switch type {
            case "session_started": self = .started
            case "partial_transcript": self = .words(fields["text"] as? String ?? "", isFinal: false)
            case "committed_transcript": self = .words(fields["text"] as? String ?? "", isFinal: true)
            // Trying again can't put these right.
            case "auth_error": self = .refused("ElevenLabs didn't accept the key. Paste a new one in Settings › Director › Sound Engine.")
            case "quota_exceeded": self = .refused("The ElevenLabs account has no credits left.")
            case "unaccepted_terms": self = .refused("ElevenLabs' terms need to be accepted on its website first.")
            case "invalid_request", "input_error": self = .refused("ElevenLabs couldn't use the sound: \(why)")
            case "error", "transcriber_error", "rate_limited", "queue_overflow", "resource_exhausted", "session_time_limit_exceeded", "chunk_size_exceeded", "insufficient_audio_activity", "commit_throttled":
                self = .dropped(why)
            default: self = .other
            }
        }
    }
}

/// Puts what ElevenLabs says together: the sentences it has finished, then the one it may still change.
struct ElevenLabsWords {
    private var settled: [String] = [], open: [String] = []
    private var forgotten = 0

    /// Nil when nothing changed.
    mutating func take(_ text: String, isFinal: Bool) -> SpeechHeard? {
        // It describes sounds that aren't words, such as (music), which nobody said.
        let words = HeardWords.split(text.replacingOccurrences(of: #"\([^)]*\)|\[[^\]]*\]"#, with: " ", options: .regularExpression))
        // An empty one that isn't final only says the line is still open.
        guard isFinal || !words.isEmpty else { return nil }
        let before = settled + open
        if isFinal { settled += words; open = [] } else { open = words }
        guard settled + open != before else { return nil }
        if settled.count > 80 { forgotten += settled.count - 60; settled = Array(settled.suffix(60)) }
        let all = settled + open
        return SpeechHeard(tail: Array(all.suffix(60)), count: forgotten + all.count)
    }

    /// The line dropped, so the sentence it was in stays as it was.
    mutating func keepOpenWords() { settled += open; open = [] }
}

/// Words from ElevenLabs Scribe, over the internet. It is the one engine that sends sound away, and it costs money for
/// each second sent, so it is given all the microphones as one and nothing at all while they are silent.
@MainActor
final class ElevenLabsSpeech: SpeechEngine {
    nonisolated static let rate = 16_000.0

    /// Hands sound from the input's thread to the line, in the form the service wants.
    final class Feed: @unchecked Sendable {
        private let lock = NSLock()
        private var converter: AVAudioConverter?
        private var format: AVAudioFormat?
        private var waiting: [Int16] = []
        private var lastSound = Date.distantPast
        private var isOpen = false
        /// Below this is an input with nothing playing into it, about 60 dB down.
        private static let silence: Int16 = 33

        func open(from: AVAudioFormat) throws {
            guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: ElevenLabsSpeech.rate, channels: 1, interleaved: true),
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

        func give(_ buffer: AVAudioPCMBuffer) {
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
                let new = UnsafeBufferPointer(start: samples[0], count: Int(out.frameLength))
                if new.contains(where: { $0 > Self.silence || $0 < -Self.silence }) { lastSound = Date() }
                waiting += new
                let most = Int(ElevenLabsSpeech.rate * (isOpen ? 10 : 0.5))
                if waiting.count > most { waiting.removeFirst(waiting.count - most) }
            }
        }

        /// The sound that has arrived, at most a second of it, as the service wants it.
        func take() -> Data? {
            lock.withLock {
                guard !waiting.isEmpty else { return nil }
                let piece = Array(waiting.prefix(Int(ElevenLabsSpeech.rate)))
                waiting.removeFirst(piece.count)
                return piece.withUnsafeBufferPointer { Data(buffer: $0) }
            }
        }
    }

    private struct Refused: LocalizedError { let why: String; var errorDescription: String? { why } }
    private struct Dropped: LocalizedError { let why: String; var errorDescription: String? { why } }

    private nonisolated let feed = Feed()
    private var running: Task<Void, Never>?
    private var words = ElevenLabsWords()
    private var failures = 0
    /// Seconds without any sound before the line is closed.
    var closesAfter = 20.0
    /// It gave up, with the reason and whether it is worth trying again later. Another engine takes over.
    var gaveUp: (String, Bool) -> Void = { SpeechEngines.shared.elevenLabsStopped($0, comesBack: $1) }

    func start(language: String, hints: [String], format: AVAudioFormat, heard: @escaping (SpeechHeard) -> Void) async throws {
        guard let key = ElevenLabs.key else { throw StudioError("Paste an ElevenLabs key in Settings › Director › Sound Engine.") }
        try feed.open(from: format)
        let request = ElevenLabs.request(key: key, language: language)
        running = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.feed.quietFor > 1 { try? await Task.sleep(for: .milliseconds(50)); continue }
                do { try await self.talk(request, heard) } catch {
                    if Task.isCancelled { return }
                    self.words.keepOpenWords()
                    if let refused = error as? Refused { return self.gaveUp(refused.why, false) }
                    self.failures += 1
                    if self.failures > 4 { return self.gaveUp("ElevenLabs can't be reached.", true) }
                    try? await Task.sleep(for: .milliseconds(300 * self.failures))
                }
            }
        }
    }

    /// One line to the service, from the first sound until the microphones fall silent.
    private func talk(_ request: URLRequest, _ heard: @escaping (SpeechHeard) -> Void) async throws {
        let line = URLSession.shared.webSocketTask(with: request)
        line.resume()
        feed.sends = true
        defer { line.cancel(with: .normalClosure, reason: nil); feed.sends = false }
        let feed = feed, closesAfter = closesAfter
        try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    while feed.quietFor < closesAfter {
                        if let sound = feed.take() {
                            do { try await line.send(.string(Self.message(sound, commit: false))) } catch {
                                // The service says why before it hangs up, so that is given a moment to arrive.
                                try await Task.sleep(for: .seconds(1))
                                throw error
                            }
                        }
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    // The last words are asked for before the line is closed.
                    try await line.send(.string(Self.message(Data(), commit: true)))
                    try await Task.sleep(for: .seconds(1))
                }
                group.addTask { [weak self] in
                    while !Task.isCancelled {
                        let data: Data
                        do {
                            switch try await line.receive() {
                            case .string(let text): data = Data(text.utf8)
                            case .data(let raw): data = raw
                            @unknown default: continue
                            }
                        } catch {
                            // A key it doesn't know is turned away before the line opens.
                            if let code = (line.response as? HTTPURLResponse)?.statusCode, code == 401 || code == 403 { throw Refused(why: "ElevenLabs didn't accept the key. Paste a new one in Settings › Director › Sound Engine.") }
                            throw error
                        }
                        try await self?.take(ElevenLabs.Message(data), heard)
                    }
                }
                try await group.next()
                group.cancelAll()
                line.cancel(with: .normalClosure, reason: nil)
            }
        } onCancel: { line.cancel(with: .normalClosure, reason: nil) }
    }

    private func take(_ message: ElevenLabs.Message, _ heard: (SpeechHeard) -> Void) throws {
        guard running?.isCancelled == false else { return }
        switch message {
        case .started: break
        case .words(let text, let isFinal):
            failures = 0
            if let new = words.take(text, isFinal: isFinal) { heard(new) }
        case .refused(let why): throw Refused(why: why)
        case .dropped(let why): throw Dropped(why: why)
        case .other: break
        }
    }

    private nonisolated static func message(_ sound: Data, commit: Bool) -> String {
        #"{"message_type":"input_audio_chunk","audio_base_64":"\#(sound.base64EncodedString())","commit":\#(commit),"sample_rate":16000}"#
    }

    nonisolated func hear(_ buffer: AVAudioPCMBuffer) { feed.give(buffer) }

    /// It can be told what to expect for an extra charge. It isn't yet, so it is judged by what it hears.
    func expect(_ hints: [String]) {}

    func stop() {
        running?.cancel()
        feed.close()
    }
}
