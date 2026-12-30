import AVFoundation
@preconcurrency import CoreML

/// NVIDIA's speech model once it is loaded. Every microphone shares it, and each keeps its own place (NemotronEar).
/// The model is NVIDIA Nemotron Speech Streaming in FluidInference's version for Apple's Neural Engine.
final class NemotronModel: @unchecked Sendable {
    let encoder: MLModel, decoder: MLModel
    /// The pieces of words it answers with. One that starts a word begins with ▁.
    let pieces: [Int: String]

    private init(encoder: MLModel, decoder: MLModel, pieces: [Int: String]) { self.encoder = encoder; self.decoder = decoder; self.pieces = pieces }

    @MainActor private static var loading: Task<NemotronModel, Error>?

    /// The loaded model. The first time on a computer takes longest, because the Neural Engine gets the model ready.
    @MainActor static func shared() async throws -> NemotronModel {
        let task = loading ?? Task.detached(priority: .userInitiated) { [folder = NemotronFiles.folder] in try await load(folder) }
        loading = task
        do { return try await task.value } catch { loading = nil; throw error }
    }
    /// Gives its memory back once nothing listens with it.
    @MainActor static func forget() { loading = nil }

    static func load(_ folder: URL) async throws -> NemotronModel {
        let settings = MLModelConfiguration()
        settings.computeUnits = .cpuAndNeuralEngine
        let names = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: folder.appendingPathComponent("tokenizer.json")))
        let model = NemotronModel(
            encoder: try await MLModel.load(contentsOf: folder.appendingPathComponent("encoder.mlmodelc"), configuration: settings),
            decoder: try await MLModel.load(contentsOf: folder.appendingPathComponent("decoder.mlmodelc"), configuration: settings),
            pieces: Dictionary(uniqueKeysWithValues: names.compactMap { name, piece in Int(name).map { ($0, piece) } }))
        // The Neural Engine can fail to start and answer only zeros without an error, which would look like silence.
        guard try await NemotronEar(model).answers() else { throw StudioError("NVIDIA Nemotron couldn't start on this \(SystemWords.device). Restart Screens, or choose another engine in Settings › Director › Sound Engine.") }
        return model
    }
}

/// One microphone's place in what it hears: what the model remembers of its sound and of the words so far.
actor NemotronEar {
    struct Piece: Sendable { let text: String, end: Double }

    /// Measurements in each piece of sound, and the ones repeated from the piece before it.
    static let measurements = 56, repeated = 9
    static let blank = 1024
    private static let secondsPerAnswer = 0.08
    /// How far "nobody is saying anything" must beat the best word. The model is unsure of long sung words, and taking
    /// nothing whenever it scored highest left up to a minute of a song unheard. Measured on a real service: at 2 a song
    /// went from 25% to 49% of its words and a sermon stayed at 98%. At 3 and above it starts making words up.
    private static let doubt: Float = 2

    private let model: NemotronModel
    private var before = [[Float]](repeating: [Float](repeating: 0, count: NemotronSound.pitches), count: repeated)
    private var channels, times, length, first, second: MLMultiArray
    private var last = blank
    private var answered = 0

    init(_ model: NemotronModel) throws {
        self.model = model
        func empty(_ shape: [NSNumber]) throws -> MLMultiArray {
            let array = try MLMultiArray(shape: shape, dataType: .float32)
            array.withUnsafeMutableBytes { bytes, _ in _ = bytes.initializeMemory(as: UInt8.self, repeating: 0) }
            return array
        }
        channels = try empty([1, 24, 70, 1024])
        times = try empty([1, 24, 1024, 8])
        first = try empty([2, 1, 640])
        second = try empty([2, 1, 640])
        // One step of silence, because the model can't start from a memory with nothing in it.
        length = try Self.number(1)
    }

    private static func number(_ value: Int, _ shape: [NSNumber] = [1]) throws -> MLMultiArray {
        let array = try MLMultiArray(shape: shape, dataType: .int32)
        array[0] = NSNumber(value: value)
        return array
    }

    /// Takes the next piece of sound and gives the pieces of words in it.
    func hear(_ sound: [[Float]]) async throws -> [Piece] {
        let heard = try await listen(sound)
        var result: [Piece] = []
        for (index, answer) in heard.enumerated() {
            // More than ten pieces in 80 milliseconds is the model going round in circles.
            for _ in 0..<10 {
                let output = try await model.decoder.prediction(from: MLDictionaryFeatureProvider(dictionary: [
                    "encoder": answer, "token": Self.number(last, [1, 1]), "token_length": Self.number(1), "h_in": first, "c_in": second
                ]))
                guard let scores = output.featureValue(for: "logits")?.multiArrayValue, let firstOut = output.featureValue(for: "h_out")?.multiArrayValue,
                      let secondOut = output.featureValue(for: "c_out")?.multiArrayValue else { throw StudioError("NVIDIA Nemotron gave no answer.") }
                let best = Self.highest(scores)
                if best == Self.blank { break }
                (last, first, second) = (best, firstOut, secondOut)
                if let piece = model.pieces[best], !piece.hasPrefix("<") { result.append(Piece(text: piece, end: Double(answered + index + 1) * Self.secondsPerAnswer)) }
            }
        }
        answered += heard.count
        return result
    }

    /// Whether the model says anything at all when it is given sound.
    func answers() async throws -> Bool {
        let sound = (0..<Self.measurements).map { step in (0..<NemotronSound.pitches).map { Float((step + $0) % 17) * 0.01 + 0.1 } }
        return try await listen(sound).contains { answer in (0..<answer.count).contains { answer[$0].floatValue != 0 } }
    }

    private func listen(_ sound: [[Float]]) async throws -> [MLMultiArray] {
        let all = before + sound, input = try MLMultiArray(shape: [1, NSNumber(value: NemotronSound.pitches), NSNumber(value: all.count)], dataType: .float32)
        input.withUnsafeMutableBufferPointer(ofType: Float.self) { values, strides in
            for (step, pitches) in all.enumerated() { for (pitch, value) in pitches.enumerated() { values[pitch * strides[1] + step * strides[2]] = value } }
        }
        let output = try await model.encoder.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "mel": input, "mel_length": Self.number(all.count), "cache_channel": channels, "cache_time": times, "cache_len": length
        ]))
        guard let encoded = output.featureValue(for: "encoded")?.multiArrayValue, let nextChannels = output.featureValue(for: "cache_channel_out")?.multiArrayValue,
              let nextTimes = output.featureValue(for: "cache_time_out")?.multiArrayValue, let nextLength = output.featureValue(for: "cache_len_out")?.multiArrayValue
        else { throw StudioError("NVIDIA Nemotron gave no answer.") }
        (channels, times, length, before) = (nextChannels, nextTimes, nextLength, Array(all.suffix(Self.repeated)))
        let width = encoded.shape[1].intValue
        return try (0..<encoded.shape[2].intValue).map { step in
            let answer = try MLMultiArray(shape: [1, NSNumber(value: width), 1], dataType: .float32)
            encoded.withUnsafeBufferPointer(ofType: Float.self) { from in
                let across = encoded.strides[1].intValue, along = encoded.strides[2].intValue
                answer.withUnsafeMutableBufferPointer(ofType: Float.self) { to, strides in for index in 0..<width { to[index * strides[1]] = from[index * across + step * along] } }
            }
            return answer
        }
    }

    private static func highest(_ scores: MLMultiArray) -> Int {
        scores.withUnsafeBufferPointer(ofType: Float.self) { highest($0) }
    }

    static func highest(_ scores: UnsafeBufferPointer<Float>) -> Int {
        var best = 0
        for index in 1..<blank where scores[index] > scores[best] { best = index }
        return scores[blank] - doubt > scores[best] ? blank : best
    }
}

/// Words from NVIDIA's model, about half a second after they are said. It runs on this computer and is given one
/// microphone at a time, never a mix of them.
@MainActor
final class NemotronSpeech: SpeechEngine {
    /// Hands sound from the input's thread to the model, at the speed the model wants.
    private final class Feed: @unchecked Sendable {
        private let lock = NSLock()
        private var converter: AVAudioConverter?
        private var format: AVAudioFormat?
        private var waiting: [Float] = []
        private var given = 0
        private var ready: AsyncStream<Void>.Continuation?
        /// Seconds of sound handed over so far.
        var seconds: Double { lock.withLock { Double(given) / NemotronSound.rate } }

        func open(from: AVAudioFormat, _ ready: AsyncStream<Void>.Continuation) throws {
            guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: NemotronSound.rate, channels: 1, interleaved: false),
                  let converter = AVAudioConverter(from: from, to: format) else { throw StudioError("This engine can't use this sound input.") }
            // Waiting to fill the converter would hold back the newest sound.
            converter.primeMethod = .none
            lock.withLock { self.format = format; self.converter = converter; self.ready = ready }
        }

        func close() { lock.withLock { ready?.finish(); ready = nil; converter = nil; waiting = [] } }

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
                guard out.frameLength > 0, let samples = out.floatChannelData else { return }
                waiting += UnsafeBufferPointer(start: samples[0], count: Int(out.frameLength))
                given += Int(out.frameLength)
                ready?.yield()
            }
        }

        func take() -> [Float] { lock.withLock { defer { waiting = [] }; return waiting } }
    }

    private nonisolated let feed = Feed()
    private var reading: Task<Void, Never>?
    private var words = NemotronWords()

    func start(language: String, hints: [String], format: AVAudioFormat, heard: @escaping (SpeechHeard) -> Void) async throws {
        guard NemotronFiles.knows(language) else { throw StudioError("NVIDIA Nemotron knows only English. Choose another engine in Settings › Director › Sound Engine.") }
        guard NemotronFiles.isComplete else { throw StudioError("Download NVIDIA Nemotron in Settings › Director › Sound Engine.") }
        let ear = try NemotronEar(try await NemotronModel.shared())
        let (ready, more) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        try feed.open(from: format, more)
        let feed = feed
        reading = Task.detached(priority: .userInitiated) { [weak self] in
            let sound = NemotronSound()
            for await _ in ready {
                sound.add(feed.take())
                while !Task.isCancelled, let next = sound.next(NemotronEar.measurements) {
                    guard let pieces = try? await ear.hear(next) else { continue }
                    if !pieces.isEmpty { await self?.take(pieces, heard) }
                    sound.add(feed.take())
                }
            }
        }
    }

    private func take(_ pieces: [NemotronEar.Piece], _ heard: (SpeechHeard) -> Void) {
        guard reading?.isCancelled == false else { return }
        for piece in pieces { words.add(piece.text, end: piece.end) }
        heard(words.heard(now: feed.seconds))
    }

    nonisolated func hear(_ buffer: AVAudioPCMBuffer) { feed.give(buffer) }

    /// This engine isn't told what to expect.
    func expect(_ hints: [String]) {}

    func stop() {
        feed.close()
        reading?.cancel()
    }
}

/// Puts the model's pieces together as words, each with when it ended.
struct NemotronWords {
    private var words: [(text: String, end: Double)] = []
    private var forgotten = 0

    mutating func add(_ piece: String, end: Double) {
        if piece.hasPrefix("▁") || words.isEmpty {
            words.append((String(piece.drop { $0 == "▁" }), end))
        } else {
            words[words.count - 1].text += piece
            words[words.count - 1].end = end
        }
        if words.count > 80 {
            forgotten += words.prefix(20).reduce(0) { $0 + HeardWords.split($1.text).count }
            words.removeFirst(20)
        }
    }

    func heard(now: Double) -> SpeechHeard {
        // One of these can be two words, such as 3:16, or none, such as a comma by itself.
        let all = words.flatMap { word in HeardWords.split(word.text).map { (text: $0, end: word.end) } }
        return SpeechHeard(tail: all.suffix(60).map(\.text), count: forgotten + all.count, ages: all.suffix(60).map { max(0, now - $0.end) })
    }
}
