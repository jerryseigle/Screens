import AVFoundation
import Network
@testable import Screens

/// Checks ElevenLabs' engine against a stand-in on this computer. No sound is played or heard, and nothing is sent over the
/// internet.
@main @MainActor struct ElevenLabsChecks {
    /// Answers as ElevenLabs does, and remembers what it was sent.
    final class StandIn: @unchecked Sendable {
        private let listener: NWListener, queue = DispatchQueue(label: "service")
        private var line: NWConnection?
        private(set) var lines = 0, seconds = 0.0, ends = 0, port: UInt16 = 0
        /// What it says to each piece of sound, by the line and how many pieces came on it before.
        var answer: (_ line: Int, _ piece: Int) -> [String] = { _, _ in [] }
        /// What it says when asked to end a sentence.
        var ending: (_ line: Int, _ end: Int) -> [String] = { _, _ in [] }

        init() throws {
            let options = NWProtocolWebSocket.Options(), parameters = NWParameters.tcp
            parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
            parameters.requiredInterfaceType = .loopback
            listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] line in
                guard let self else { return }
                self.line = line; self.lines += 1
                line.start(queue: self.queue)
                self.say(#"{"message_type":"session_started","session_id":"1","config":{}}"#, on: line)
                self.read(line, self.lines, 0, 0)
            }
            listener.start(queue: queue)
        }
        func ready() async { while port == 0 { port = listener.port?.rawValue ?? 0; try? await Task.sleep(for: .milliseconds(20)) } }
        private func read(_ line: NWConnection, _ number: Int, _ pieces: Int, _ ended: Int) {
            line.receiveMessage { [weak self] data, _, _, error in
                guard let self, error == nil, let data else { return }
                guard let sent = try? JSONSerialization.jsonObject(with: data) as? [String: Any], sent["message_type"] as? String == "input_audio_chunk", sent["sample_rate"] as? Int == 16000 else { return self.read(line, number, pieces, ended) }
                self.seconds += Double(Data(base64Encoded: sent["audio_base_64"] as? String ?? "")?.count ?? 0) / 32000
                if sent["commit"] as? Bool == true {
                    self.ends += 1
                    self.ending(number, ended).forEach { self.say($0, on: line) }
                    self.read(line, number, pieces, ended + 1)
                } else {
                    self.answer(number, pieces).forEach { self.say($0, on: line) }
                    self.read(line, number, pieces + 1, ended)
                }
            }
        }
        private func say(_ text: String, on line: NWConnection) {
            line.send(content: Data(text.utf8), contentContext: .init(identifier: "text", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)]), completion: .idempotent)
        }
        func hangUp() { line?.forceCancel() }
    }

    static func open(_ text: String) -> String { #"{"message_type":"partial_transcript","text":"\#(text)"}"# }
    static func final(_ text: String) -> String { #"{"message_type":"committed_transcript","text":"\#(text)"}"# }
    static var failed = 0
    static func check(_ isRight: Bool, _ what: String) { print(isRight ? "ok   " : "WRONG", what); if !isRight { failed += 1 } }

    /// One engine with a stand-in of its own, so the slow checks can run together.
    @MainActor final class Desk {
        let standIn: StandIn, engine = ElevenLabsSpeech(), format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        var heard: [SpeechHeard] = [], stopped: (String, Bool)?, asked: [Int?] = []
        var length = 300
        var none: DirectorPremium.NoPass?

        init() async throws {
            standIn = try StandIn()
            await standIn.ready()
            let address = "ws://127.0.0.1:\(standIn.port)/"
            engine.request = { ElevenLabsSpeech.request(token: $0, language: $1, address: address) }
            engine.pass = { [weak self] seconds in
                guard let self else { throw CancellationError() }
                self.asked.append(seconds)
                if let none = self.none { throw none }
                return .init(token: "pass\(self.asked.count)", seconds: self.length)
            }
            engine.gaveUp = { [weak self] in self?.stopped = ($0, $1) }
        }
        func start() async throws { try await engine.start(language: "en-US", hints: [], format: format) { [weak self] in self?.heard.append($0) } }
        /// Gives sound at the speed it would arrive, with a breath now and then.
        func play(_ seconds: Double, loud: Bool, level: Float = 0.3, from role: MicrophoneRole = .lead) async {
            let began = Date()
            for piece in 0..<Int(seconds * 50) {
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960)!
                buffer.frameLength = 960
                for frame in 0..<960 { buffer.floatChannelData![0][frame] = loud && piece % 50 < 40 ? level * sin(Float(frame) * 0.05) : 0 }
                engine.hear(buffer, from: role)
                try? await Task.sleep(for: .seconds(max(0, Double(piece + 1) / 50 - Date().timeIntervalSince(began))))
            }
        }
    }

    static func main() async throws {
        guard CommandLine.arguments.contains("--screens-ui-test") else { throw StudioError("Run this check with its script.") }
        words()
        mixing()
        // Sound has to arrive at its own speed, so these run together.
        async let one: Void = following(), two: Void = handingOver(), three: Void = twoPeople(), four: Void = runningOut(), five: Void = wentQuiet(), six: Void = blocked()
        _ = try await (one, two, three, four, five, six)
        exit(failed == 0 ? 0 : 1)
    }

    static func words() {
        var words = ServiceWords()
        check(words.take("Leaning on", isFinal: false, sentence: 0)?.tail == ["leaning", "on"] && words.take("Leaning on the", isFinal: false, sentence: 0)?.count == 3, "a line grows as it is sung")
        check(words.take("", isFinal: false, sentence: 0) == nil && words.take("(music) Leaning on the", isFinal: false, sentence: 0) == nil, "sounds that aren't words are left out")
        check(words.take("Leaning on the everlasting arms.", isFinal: true, sentence: 0)?.count == 5 && words.take("What", isFinal: false, sentence: 1)?.tail.last == "what", "a finished line stays and the next follows it")
        check(words.take("What a fellowship", isFinal: false, sentence: 1)?.count == 8 && words.take("what a joy", isFinal: false, sentence: 100_000)?.count == 11 && words.take("What a fellowship divine", isFinal: true, sentence: 1)?.tail.suffix(7) == ["what", "a", "fellowship", "divine", "what", "a", "joy"], "the last of one line stays before the first of the next")
        check(words.take("late", isFinal: false, sentence: 1) == nil, "a late piece of a finished line is left out")
        words.end(upTo: 100_000)
        for index in 0..<200 { _ = words.take("word \(index)", isFinal: true, sentence: 200_000 + index) }
        check(words.take("end", isFinal: true, sentence: 300_000)?.count == 413, "no word is lost from the count as old ones are forgotten")

        let asked = ElevenLabsSpeech.request(token: "one-time", language: "en-US"), query = asked.url!.query!
        check(asked.url!.host == "api.elevenlabs.io" && query.contains("scribe_v3_live") && query.contains("language_code=en") && query.contains("token=one-time") && asked.value(forHTTPHeaderField: "xi-api-key") == nil, "it goes straight to ElevenLabs with a pass, and no key is on this computer")
    }

    /// Several microphones, and one feed.
    static func mixing() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!, four = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, interleaved: false, channelLayout: AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 4)!)
        func sound(_ levels: [Float]) -> AVAudioPCMBuffer {
            let buffer = AVAudioPCMBuffer(pcmFormat: four, frameCapacity: 960)!
            buffer.frameLength = 960
            for (channel, level) in levels.enumerated() { for frame in 0..<960 { buffer.floatChannelData![channel][frame] = level } }
            return buffer
        }
        let turns = MicrophoneTurns()
        turns.hears([.lead, .background])
        let mix = MicrophoneMix([.lead: [1, 2], .background: [3]], format: format, turns: turns)
        var given = mix.take(sound([0.25, 0.125, 0, 0]))
        check(given.count == 1 && given[0].role == .lead && given[0].sound.floatChannelData![0][100] == 0.375, "the leading microphones are one feed when nobody else is heard")
        var first: [MicrophoneRole] = [], start: Float = 0
        for _ in 0..<30 where first.isEmpty { given = mix.take(sound([0.25, 0, 0.5, 0.4])); if given.last?.role == .background { first = given.map(\.role); start = given[given.count - 2].sound.floatChannelData![0][0] } }
        check(first.count > 10 && Set(first) == [.background] && start == 0.5, "the choir's first word is sent too \(first.count)")
        for _ in 0..<30 { given = mix.take(sound([0.25, 0, 0.5, 0.4])) }
        check(given.count == 1 && given[0].role == .background && given[0].sound.floatChannelData![0][100] == 0.5, "only the choir is sent while it sings, never both, and never the control room")
    }

    static func following() async throws {
        let desk = try await Desk()
        desk.standIn.answer = { line, piece in piece == 2 ? [open("holy")] : piece == 4 ? [final("Holy, holy")] : [] }
        try await desk.start()
        await desk.play(1, loud: false)
        check(desk.standIn.lines == 0 && desk.asked.isEmpty, "nothing is asked for or sent while the microphones are silent")
        await desk.play(2, loud: true)
        check(desk.standIn.lines == 1 && desk.standIn.seconds > 1.2 && desk.standIn.seconds < 3, "sound is sent once there is some \(desk.standIn.seconds)")
        check(desk.heard.map(\.tail) == [["holy"], ["holy", "holy"]], "and its words come back \(desk.heard.map(\.tail))")
        desk.standIn.hangUp()
        await desk.play(2, loud: true)
        check(desk.standIn.lines == 2 && desk.stopped == nil && desk.heard.last?.count == 4 && desk.asked == [nil, 60], "a line that drops is opened again with a short pass, and the words go on \(desk.asked)")
        desk.engine.stop()
        // What was sent just before may still be on its way.
        try await Task.sleep(for: .seconds(0.3))
        let sent = desk.standIn.seconds
        await desk.play(1, loud: true)
        check(desk.standIn.seconds == sent, "nothing is sent after it stops")
    }

    static func handingOver() async throws {
        let desk = try await Desk()
        desk.length = 12
        desk.standIn.answer = { line, piece in piece % 5 == 0 ? [open((0...(piece / 5)).map { "w\(line)x\($0)" }.joined(separator: " "))] : [] }
        desk.standIn.ending = { line, _ in [final("end\(line)")] }
        try await desk.start()
        await desk.play(10, loud: true)
        check(desk.standIn.lines == 2 && desk.asked.count == 2 && desk.stopped == nil, "the next pass takes over before the last one ends \(desk.standIn.lines)")
        check(desk.standIn.seconds > 9 && desk.standIn.seconds < 10.6, "no sound is lost or sent twice as it does \(desk.standIn.seconds)")
        let last = desk.heard.last?.tail ?? []
        check(last.first == "end1" && last.contains { $0.hasPrefix("w2") }, "and the words stay in order \(last.prefix(4))")
        desk.engine.stop()
    }

    static func twoPeople() async throws {
        let desk = try await Desk()
        desk.standIn.answer = { _, piece in piece == 3 ? [open("amazing")] : piece == 25 ? [open("go to")] : [] }
        desk.standIn.ending = { _, end in [final(end == 0 ? "amazing grace" : "go to the chorus")] }
        try await desk.start()
        await desk.play(1.5, loud: true)
        await desk.play(2.5, loud: true, from: .background)
        await desk.play(1, loud: true)
        check(desk.heard.map { "\($0.role?.rawValue ?? "nobody"): \($0.tail.joined(separator: " "))" } == ["lead: amazing", "lead: amazing grace", "background: go to", "background: go to the chorus"], "each one's words are kept apart, on one line \(desk.heard.map(\.tail)) \(desk.standIn.lines)")
        desk.engine.stop()
    }

    static func runningOut() async throws {
        let desk = try await Desk()
        desk.length = 5
        desk.standIn.answer = { _, piece in piece % 10 == 0 ? [open("word \(piece)")] : [] }
        try await desk.start()
        await desk.play(1, loud: true)
        desk.none = .init(why: "The free test of ElevenLabs is over.", comesBack: false)
        await desk.play(2, loud: true)
        check(desk.standIn.lines <= 2 && desk.stopped == nil, "the time left is used first")
        await desk.play(7, loud: true)
        let sent = desk.standIn.seconds
        check(desk.stopped?.0 == "The free test of ElevenLabs is over." && desk.stopped?.1 == false, "then it stops and says why \(String(describing: desk.stopped))")
        await desk.play(1, loud: true)
        check(desk.standIn.seconds == sent && sent < 10.6, "and sends nothing more \(sent)")
    }

    static func wentQuiet() async throws {
        let desk = try await Desk()
        desk.engine.goesQuietAfter = 1
        try await desk.start()
        await desk.play(2, loud: true, level: 0.005)
        check(desk.standIn.lines == 1 && desk.stopped == nil, "a quiet room without words is left alone")
        await desk.play(4.5, loud: true)
        check(desk.standIn.lines == 2 && desk.stopped?.0.contains("stopped giving words") == true && desk.stopped?.1 == true, "when its words stop it is tried once more, then another engine takes over for a while \(desk.standIn.lines)")
        desk.engine.stop()
    }

    static func blocked() async throws {
        let desk = try await Desk()
        desk.engine.request = { ElevenLabsSpeech.request(token: $0, language: $1, address: "ws://127.0.0.1:9/") }
        try await desk.start()
        await desk.play(4, loud: true)
        check(desk.stopped?.0.contains("can't be reached") == true && desk.stopped?.1 == true && desk.asked == [nil, 60, 60], "a network that blocks it uses up little time \(desk.asked)")
        desk.engine.stop()
    }
}
