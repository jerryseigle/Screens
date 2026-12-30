import AVFoundation
import Foundation
import Speech
@testable import Screens

/// Measures how soon a listening engine gives each word of a sound file, feeding it at the speed it would be said and
/// playing nothing. Usage: SpeechEngineTiming <live|classic|nemotron> <file>
@main
@MainActor
struct SpeechEngineTiming {
    static func main() async throws {
        let kind = SpeechEngineKind(rawValue: CommandLine.arguments[1])!, url = URL(fileURLWithPath: CommandLine.arguments[2])
        if #available(macOS 26, *), kind == .live { print(kind.rawValue, "is", await AppleLiveSpeech.readiness(language: "en-US").title) }
        let file = try AVAudioFile(forReading: url), format = file.processingFormat
        let engine = SpeechEngines.make(kind)
        var began = Date(), last: [String] = []
        try await engine.start(language: "en-US", hints: [], format: format) { heard in
            guard heard.tail != last else { return }
            last = heard.tail
            print(String(format: "%6.2f", Date().timeIntervalSince(began)), heard.count, heard.tail.suffix(6).joined(separator: " "))
        }
        began = Date()
        let step = AVAudioFrameCount(format.sampleRate / 50)
        while file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: step) else { break }
            try file.read(into: buffer, frameCount: step)
            engine.hear(buffer)
            let due = began.addingTimeInterval(Double(file.framePosition) / format.sampleRate).timeIntervalSinceNow
            if due > 0 { try await Task.sleep(for: .seconds(due)) }
        }
        print(String(format: "%6.2f the sound ended", Date().timeIntervalSince(began)))
        // A room is never cut off, so quiet follows.
        for _ in 0..<75 {
            guard let quiet = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: step) else { break }
            quiet.frameLength = step
            engine.hear(quiet)
            try await Task.sleep(for: .milliseconds(20))
        }
        engine.stop()
    }
}
