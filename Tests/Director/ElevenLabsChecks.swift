import AVFoundation
import Network
@testable import Screens

/// Checks the ElevenLabs engine against a stand-in for its service on this computer. No sound is played or heard, and
/// nothing is sent over the internet.
@main @MainActor struct ElevenLabsChecks {
    /// Answers as the service does, and remembers what it was sent.
    final class Service: @unchecked Sendable {
        private let listener: NWListener, queue = DispatchQueue(label: "service")
        private var line: NWConnection?
        private(set) var lines = 0, seconds = 0.0, commits = 0, port: UInt16 = 0
        var answer: (Int) -> [String] = { _ in [] }

        init() throws {
            let options = NWProtocolWebSocket.Options(), parameters = NWParameters.tcp
            parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
            parameters.requiredInterfaceType = .loopback
            listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] line in
                guard let self else { return }
                self.line = line; self.lines += 1
                line.start(queue: self.queue)
                self.say(#"{"message_type":"session_started","session_id":"1","config":{}}"#)
                self.read(line, 0)
            }
            listener.start(queue: queue)
        }
        func ready() async { while port == 0 { port = listener.port?.rawValue ?? 0; try? await Task.sleep(for: .milliseconds(20)) } }
        func read(_ line: NWConnection, _ count: Int) {
            line.receiveMessage { [weak self] data, _, _, error in
                guard let self, error == nil, let data, let sent = try? JSONSerialization.jsonObject(with: data) as? [String: Any], sent["message_type"] as? String == "input_audio_chunk", sent["sample_rate"] as? Int == 16000 else { return }
                self.seconds += Double(Data(base64Encoded: sent["audio_base_64"] as? String ?? "")?.count ?? 0) / 32000
                if sent["commit"] as? Bool == true { self.commits += 1 }
                self.answer(count).forEach(self.say)
                self.read(line, count + 1)
            }
        }
        func say(_ text: String) {
            line?.send(content: Data(text.utf8), contentContext: .init(identifier: "text", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)]), completion: .idempotent)
        }
        func hangUp() { line?.forceCancel() }
    }

    static func main() async throws {
        guard CommandLine.arguments.contains("--screens-ui-test") else { throw StudioError("Run this check with its script, which keeps it away from the real keys.") }
        var failed = 0
        func check(_ isRight: Bool, _ what: String) { print(isRight ? "ok   " : "WRONG", what); if !isRight { failed += 1 } }

        var words = ElevenLabsWords()
        check(words.take("Leaning on", isFinal: false)?.tail == ["leaning", "on"] && words.take("Leaning on the", isFinal: false)?.count == 3, "a line grows as it is sung")
        check(words.take("", isFinal: false) == nil && words.take("(music) Leaning on the", isFinal: false) == nil, "sounds that aren't words are left out")
        check(words.take("Leaning on the everlasting arms.", isFinal: true)?.count == 5 && words.take("What", isFinal: false)?.tail.last == "what", "a finished line stays and the next follows it")
        for index in 0..<200 { _ = words.take("word \(index)", isFinal: true) }
        check(words.take("end", isFinal: true)?.count == 406, "no word is lost from the count as old ones are forgotten")

        let service = try Service()
        await service.ready()
        ElevenLabs.address = "ws://127.0.0.1:\(service.port)/"
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let engine = ElevenLabsSpeech()
        do { try await engine.start(language: "en-US", hints: [], format: format) { _ in }; check(false, "it needs a key") } catch { check(true, "it needs a key") }
        ElevenLabs.save(key: "test")
        let request = ElevenLabs.request(key: "test", language: "en-US")
        check(request.value(forHTTPHeaderField: "xi-api-key") == "test" && request.url!.query!.contains("scribe_v3_live") && request.url!.query!.contains("language_code=en") && !request.url!.query!.contains("keyterms"), "it asks for the live model, with no words to expect")

        /// Gives sound at the speed it would arrive.
        func play(_ seconds: Double, loud: Bool) async {
            for _ in 0..<Int(seconds * 50) {
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960)!
                buffer.frameLength = 960
                for frame in 0..<960 { buffer.floatChannelData![0][frame] = loud ? 0.3 * sin(Float(frame) * 0.05) : 0 }
                engine.hear(buffer)
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        var heard: [SpeechHeard] = [], stopped: (String, Bool)?
        engine.closesAfter = 1
        engine.gaveUp = { stopped = ($0, $1) }
        service.answer = { [#"{"message_type":"partial_transcript","text":"holy"}"#, #"{"message_type":"committed_transcript","text":"Holy, holy"}"#].dropFirst($0 == 2 ? 0 : $0 == 4 ? 1 : 2).prefix(1).map { $0 } }
        try await engine.start(language: "en-US", hints: [], format: format) { heard.append($0) }
        await play(1, loud: false)
        check(service.lines == 0, "nothing is sent while the microphones are silent")
        await play(2, loud: true)
        check(service.lines == 1 && service.seconds > 1.2 && service.seconds < 3, "sound is sent once there is some \(service.seconds)")
        check(heard.map(\.tail) == [["holy"], ["holy", "holy"]], "and its words come back \(heard.map(\.tail))")
        service.hangUp()
        await play(2, loud: true)
        check(service.lines == 2 && stopped == nil && heard.last?.count == 4, "a line that drops is opened again and the words go on \(service.lines) \(heard.last?.count ?? 0)")
        await play(3, loud: false)
        let sent = service.seconds
        await play(1, loud: false)
        check(service.commits == 1 && service.seconds == sent, "the line closes after a silence, with the last words asked for")
        service.answer = { _ in [#"{"message_type":"quota_exceeded","error":"none left"}"#] }
        await play(2, loud: true)
        check(stopped?.0.contains("credits") == true && stopped?.1 == false && service.lines == 3, "with no credits left it stops and says so \(String(describing: stopped))")
        engine.stop()
        exit(failed == 0 ? 0 : 1)
    }
}
