import Accelerate
import AVFoundation

/// Keeps MicrophoneOrder for the microphones that are open. Their loudness comes from the sound input's own thread, and
/// their words from the main one.
final class MicrophoneTurns: @unchecked Sendable {
    private let lock = NSLock()
    private var order = MicrophoneOrder()

    var control: MicrophoneOrder.Control { lock.withLock { order.control } }
    func hears(_ roles: Set<MicrophoneRole>) { lock.withLock { if order.hears != roles { order.hears = roles } } }
    func level(_ role: MicrophoneRole, _ decibels: Float, seconds: Double) { lock.withLock { order.level(role, decibels, seconds: seconds, at: Date()) } }
    func turn() -> MicrophoneRole { lock.withLock { order.turn(at: Date()) } }
    func words(_ fresh: Int, from role: MicrophoneRole) -> MicrophoneOrder.Verdict { lock.withLock { order.words(fresh, from: role, at: Date()) } }
    func give(to control: MicrophoneOrder.Control) { lock.withLock { order.give(to: control, at: Date()) } }
    /// Director was turned on, so nobody has control yet.
    func begin() { lock.withLock { let hears = order.hears; order = MicrophoneOrder(); order.hears = hears } }
}

/// Turns a sound input's channels into what an engine hears: each kind of microphone mixed by itself, and then only whoever
/// comes first. Two kinds are never mixed together. It is used on the input's thread alone.
final class MicrophoneMix: @unchecked Sendable {
    private let groups: [(role: MicrophoneRole, channels: [Int])]
    private let format: AVAudioFormat
    private let turns: MicrophoneTurns?
    private var last: MicrophoneRole?
    /// The last half second of each kind, so someone's first word isn't cut when their turn comes.
    private var before: [MicrophoneRole: [AVAudioPCMBuffer]] = [:]

    /// Channels count from 1.
    init(_ groups: [MicrophoneRole: [Int]], format: AVAudioFormat, turns: MicrophoneTurns?) {
        self.groups = MicrophoneRole.allCases.compactMap { role in groups[role].map { (role, Set($0).sorted()) } }
        self.format = format
        self.turns = turns
    }

    /// What the engine should be given now, oldest first.
    func take(_ buffer: AVAudioPCMBuffer) -> [(role: MicrophoneRole, sound: AVAudioPCMBuffer)] {
        guard let samples = buffer.floatChannelData, buffer.frameLength > 0 else { return [] }
        let count = Int(buffer.format.channelCount), isInterleaved = buffer.format.isInterleaved, step = isInterleaved ? count : 1, seconds = Double(buffer.frameLength) / format.sampleRate
        var now: [MicrophoneRole: AVAudioPCMBuffer] = [:]
        for (role, channels) in groups {
            guard let mixed = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength) else { return [] }
            mixed.frameLength = buffer.frameLength
            let into = mixed.floatChannelData![0]
            for (index, pick) in Set(channels.map { max(0, min(count - 1, $0 - 1)) }).sorted().enumerated() {
                let from = isInterleaved ? samples[0] + pick : samples[pick]
                for frame in 0..<Int(buffer.frameLength) { into[frame] = index == 0 ? from[frame * step] : max(-1, min(1, into[frame] + from[frame * step])) }
            }
            var peak: Float = 0
            vDSP_maxmgv(into, 1, &peak, vDSP_Length(buffer.frameLength))
            turns?.level(role, peak > 0 ? max(-120, 20 * log10f(peak)) : -120, seconds: seconds)
            now[role] = mixed
        }
        guard groups.count > 1, let turns else { return groups.first.flatMap { group in now[group.role].map { [(group.role, $0)] } } ?? [] }
        let role = turns.turn()
        var given: [(role: MicrophoneRole, sound: AVAudioPCMBuffer)] = []
        // The lead is what is heard when nobody else has a turn, so its half second has been heard already.
        if let last, role != last, role != .lead { given = (before[role] ?? []).map { (role, $0) } }
        last = role
        if let sound = now[role] { given.append((role, sound)) }
        let kept = max(1, Int(0.5 / seconds))
        for (role, sound) in now { before[role] = Array(((before[role] ?? []) + [sound]).suffix(kept)) }
        return given
    }
}
