import AVFoundation
import AppKit
@testable import Screens

/// The stream's sound: left and right stay apart, other sample rates and mono arrive whole, a device that runs fast or
/// stops never breaks the stream, and an input kept out of the room reaches only the stream.
@main
struct StreamSoundChecks {
    static let start: UInt64 = 1_000_000_000_000
    static func host(_ seconds: Double) -> UInt64 { start + AVAudioTime.hostTime(forSeconds: seconds) }

    @MainActor
    static func main() async throws {
        if CommandLine.arguments.contains("--output-guardian") { while true { try await Task.sleep(for: .seconds(60)) } }
        setvbuf(stdout, nil, _IONBF, 0)
        for (rate, speed) in [(48000.0, 1.0), (44100, 1.0), (96000, 1.0), (48000, 1.0005), (44100, 0.9995)] {
            let (left, right) = run(rate: rate, speed: speed, seconds: 20)
            precondition(abs(Double(left.count) / 48000 - 20) < 0.6, "The stream covers the whole time.")
            precondition(power(left, 440) > 0.1 && power(left, 1000) < 0.002 && power(right, 1000) > 0.1 && power(right, 440) < 0.002,
                         "Left and right stay apart at \(rate).")
            precondition(clicks(left, 440) == 0, "No clicks at \(rate), speed \(speed): \(clicks(left, 440)).")
        }
        let (monoLeft, monoRight) = run(rate: 48000, speed: 1, seconds: 4, mono: true)
        precondition(power(monoLeft, 440) > 0.1 && power(monoRight, 440) > 0.1, "One channel plays on both sides.")
        let (cut, _) = run(rate: 48000, speed: 1, seconds: 10, silentFrom: 3, silentTo: 6)
        precondition(abs(Double(cut.count) / 48000 - 10) < 0.6, "Silence fills in while a device is gone.")
        precondition(power(Array(cut[192_000..<240_000]), 440) < 0.002 && power(Array(cut[384_000..<432_000]), 440) > 0.1, "Sound comes back in its place.")
        print("Verified stereo, 44.1 and 96 kHz devices, drifting clocks, mono and a device that stops.")
        try await checkMixes()
        exit(0)
    }

    static func run(rate: Double, speed: Double, seconds: Double, mono: Bool = false, silentFrom: Double = 0, silentTo: Double = 0) -> ([Float], [Float]) {
        let sound = StreamSound()
        sound.configure(left: 1, right: 2, level: 1, delayMS: 0)
        sound.start()
        var out: ([Float], [Float]) = ([], [])
        var last: Int64?
        _ = sound.take(now: host(0))
        let size = 1024
        var made = 0
        var at = 0.0
        while at < seconds {
            let left = (0..<size).map { Float(0.5 * sin(2 * .pi * 440 * Double(made + $0) / rate)) }
            let right = (0..<size).map { Float(0.5 * sin(2 * .pi * 1000 * Double(made + $0) / rate)) }
            if at < silentFrom || at >= silentTo {
                left.withUnsafeBufferPointer { l in right.withUnsafeBufferPointer { r in
                    sound.push(mono ? [l.baseAddress!] : [l.baseAddress!, r.baseAddress!], frames: size, rate: rate, hostTime: host(at + Double.random(in: 0...0.0005)))
                } }
            }
            made += size
            at = Double(made) / (rate * speed)
            for sample in sound.take(now: host(at)) {
                let time = sample.presentationTimeStamp.value
                if let last { precondition(time == last, "The samples follow each other with no gap.") }
                last = time + Int64(sample.numSamples)
                try! sample.withAudioBufferList { list, _ in
                    out.0 += UnsafeBufferPointer(start: list[0].mData!.assumingMemoryBound(to: Float.self), count: sample.numSamples)
                    out.1 += UnsafeBufferPointer(start: list[1].mData!.assumingMemoryBound(to: Float.self), count: sample.numSamples)
                }
            }
        }
        return out
    }

    /// How much of one tone is in the sound, measured in short windows so a drifting clock doesn't cancel itself out.
    static func power(_ samples: [Float], _ hz: Double) -> Double {
        let size = 4800
        let parts = stride(from: size, to: samples.count - 2 * size, by: size).map { from -> Double in
            var (a, b) = (0.0, 0.0)
            for i in 0..<size {
                let angle = 2 * Double.pi * hz * Double(i) / 48000
                a += Double(samples[from + i]) * cos(angle); b += Double(samples[from + i]) * sin(angle)
            }
            return (a * a + b * b).squareRoot() / Double(size)
        }
        return parts.isEmpty ? 0 : parts.reduce(0, +) / Double(parts.count)
    }

    /// Places where a pure tone stops being one.
    static func clicks(_ samples: [Float], _ hz: Double) -> Int {
        let k = 2 * cos(2 * Double.pi * hz / 48000)
        return (2400..<samples.count - 2400).filter { abs(Double(samples[$0 + 2]) - k * Double(samples[$0 + 1]) + Double(samples[$0])) > 0.01 }.count
    }

    /// Two sounds start while the engine runs, connected as inputs are: one kept out of the room, one in both mixes.
    @MainActor
    static func checkMixes() async throws {
        let audio = ScreensAudio.shared
        try ScreensSession.store.perform("set_audio_routing", ["master_level": 0])
        try audio.start()
        func tone(_ channel: Int, to mixes: [AVAudioMixerNode]) {
            let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
            let source = AVAudioSourceNode(format: format) { _, _, frames, list in
                for (index, buffer) in UnsafeMutableAudioBufferListPointer(list).enumerated() {
                    let data = buffer.mData!.assumingMemoryBound(to: Float.self)
                    for i in 0..<Int(frames) { data[i] = index == channel - 1 ? (i % 2 == 0 ? 0.25 : -0.25) : 0 }
                }
                return noErr
            }
            audio.engine.attach(source)
            audio.engine.connect(source, to: mixes.map { AVAudioConnectionPoint(node: $0, bus: $0.nextAvailableInputBus) }, fromBus: 0, format: format)
        }
        tone(1, to: [audio.streamMix])
        tone(2, to: [audio.streamMix, audio.roomMix])
        try await Task.sleep(for: .seconds(1))
        let stream = [audio.streamMeter(1), audio.streamMeter(2)].map(\.level)
        let status = try ScreensSession.store.perform("get_audio_output_status")
        let room = (status["meters"] as? [Any])?.compactMap { ($0 as? NSNumber)?.doubleValue } ?? []
        print("stream", stream, "room", room)
        precondition(stream.allSatisfy { $0 > -20 }, "Both inputs reach the stream.")
        precondition(room.count >= 2 && room[0] < -80 && room[1] > -20, "Only the second is heard in the room.")
        print("Verified an input kept out of the room reaches only the stream.")
    }
}
