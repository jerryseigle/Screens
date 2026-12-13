import AVFoundation
import os

/// The sound of a stream or recording, in stereo at 48 kHz.
///
/// Sound arrives in whatever size and rate its device uses, and leaves as one unbroken run of samples timed to the
/// Mac's clock, as the picture is. A sound device's clock is never exactly the Mac's, so the difference is taken out a
/// sample at a time where nobody can hear it. Left alone it would pull the sound away from the picture over a long service.
final class StreamSound: @unchecked Sendable {
    static let rate = 48000.0
    static let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
    static let delayRange = 0.0...2000.0

    /// What the stream's left and right read, after its level.
    let peaks = PeakMeter(channels: 2)

    private let lock = OSAllocatedUnfairLock()
    private var active = false
    private var left = 1
    private var right = 2
    private var level: Float = 1
    private var delayFrames: Int64 = 0

    /// Samples waiting to be sent, and the place of the first one on the Mac's clock.
    private var waiting: [[Float]] = [[], []]
    private var waitingStart: Int64 = 0
    /// The next sample to send.
    private var next: Int64?
    /// How far the device's clock is from the Mac's, smoothed.
    private var drift = 0.0
    private var converter: AVAudioConverter?
    /// How long to wait for sound before sending silence in its place: a device unplugged must not stall the stream.
    private static let patience: Int64 = 19200
    private static let largestChunk = 4096

    static func place(_ hostTime: UInt64) -> Int64 { Int64((AVAudioTime.seconds(forHostTime: hostTime) * rate).rounded()) }

    /// Starts collecting sound. The first sample sent is the one heard now.
    func start() {
        lock.withLockUnchecked {
            active = true
            waiting = [[], []]
            next = nil
            drift = 0
            converter = nil
        }
    }

    func stop() {
        lock.withLockUnchecked {
            active = false
            waiting = [[], []]
            next = nil
        }
    }

    /// Which channels go left and right, from 1, how loud, and how late. Zero sends silence on that side.
    func configure(left: Int, right: Int, level: Float, delayMS: Double) {
        lock.withLockUnchecked {
            self.left = left
            self.right = right
            self.level = level
            delayFrames = Int64(min(max(delayMS, Self.delayRange.lowerBound), Self.delayRange.upperBound) / 1000 * Self.rate)
        }
    }

    /// Takes sound from a device's thread. A single channel plays on both sides.
    func push(_ planar: [UnsafePointer<Float>], frames: Int, rate: Double, hostTime: UInt64) {
        guard frames > 0, rate > 0, !planar.isEmpty else { return }
        lock.withLockUnchecked {
            guard active, let (samples, count) = stereo(planar, frames: frames, rate: rate) else { return }
            add(samples, count: count, at: Self.place(hostTime))
        }
    }

    private func stereo(_ planar: [UnsafePointer<Float>], frames: Int, rate: Double) -> ([[Float]], Int)? {
        let sides = (planar.count == 1 ? [1, 1] : [left, right]).map { side in
            (1...planar.count).contains(side) ? Array(UnsafeBufferPointer(start: planar[side - 1], count: frames)).map { $0 * level } : [Float](repeating: 0, count: frames)
        }
        for side in 0..<2 { peaks.record(side, sides[side], frames: frames) }
        guard rate != Self.rate else { return (sides, frames) }
        if converter?.inputFormat.sampleRate != rate {
            guard let input = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { return nil }
            converter = AVAudioConverter(from: input, to: Self.format)
        }
        guard let converter, let input = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: AVAudioFrameCount(frames)),
              let output = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(Double(frames) * Self.rate / rate) + 64) else { return nil }
        input.frameLength = AVAudioFrameCount(frames)
        for side in 0..<2 { input.floatChannelData![side].update(from: sides[side], count: frames) }
        var given = false
        converter.convert(to: output, error: nil) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : input
        }
        let count = Int(output.frameLength)
        return ((0..<2).map { Array(UnsafeBufferPointer(start: output.floatChannelData![$0], count: count)) }, count)
    }

    private func add(_ samples: [[Float]], count: Int, at place: Int64) {
        guard count > 0 else { return }
        if waiting[0].isEmpty, next == nil || waitingStart < next! {
            // Nothing is waiting, so this sound sets the place.
            waitingStart = place
            drift = 0
        }
        var samples = samples
        let difference = place - (waitingStart + Int64(waiting[0].count))
        if difference > 2400 {
            for side in 0..<2 { waiting[side].append(contentsOf: repeatElement(0, count: Int(min(difference, 480_000)))) }
            drift = 0
        } else if difference < -2400 {
            // The device started over with sound that is already waiting.
            let extra = min(Int(-difference), count)
            samples = samples.map { Array($0.dropFirst(extra)) }
            drift = 0
        } else {
            drift += (Double(difference) - drift) * 0.05
            if abs(drift) > 24, count > 64 {
                let step = drift > 0 ? 1 : -1
                samples = samples.map { Self.stretch($0, to: count + step) }
                drift -= Double(step)
            }
        }
        for side in 0..<2 { waiting[side].append(contentsOf: samples[side]) }
        // A stalled sender keeps the newest ten seconds.
        let surplus = waiting[0].count - 480_000
        if surplus > 0 { drop(surplus) }
    }

    private func drop(_ count: Int) {
        for side in 0..<2 { waiting[side].removeFirst(count) }
        waitingStart += Int64(count)
    }

    /// The same sound one sample longer or shorter.
    private static func stretch(_ samples: [Float], to count: Int) -> [Float] {
        let ratio = Double(samples.count - 1) / Double(count - 1)
        return (0..<count).map { index in
            let place = Double(index) * ratio
            let at = min(Int(place), samples.count - 1)
            let t = Float(place - Double(at))
            let (a, b) = (samples[max(0, at - 1)], samples[at])
            let (c, d) = (samples[min(samples.count - 1, at + 1)], samples[min(samples.count - 1, at + 2)])
            return b + 0.5 * t * (c - a + t * (2 * a - 5 * b + 4 * c - d + t * (3 * (b - c) + d - a)))
        }
    }

    /// The sound due by `now`, in order and with no gaps, ready for the encoders.
    func take(now: UInt64 = mach_absolute_time()) -> [CMSampleBuffer] {
        let (sides, start, shift) = lock.withLockUnchecked { () -> ([[Float]], Int64, Int64) in
            guard active else { return ([[], []], 0, 0) }
            let due = Self.place(now) - delayFrames
            guard let from = next else {
                next = due
                return ([[], []], due, delayFrames)
            }
            // Sound older than what has been sent has no place any more.
            if waitingStart < from, !waiting[0].isEmpty { drop(min(waiting[0].count, Int(from - waitingStart))) }
            let arrived = waiting[0].isEmpty ? from : max(from, waitingStart + Int64(waiting[0].count))
            let end = min(due, max(arrived, due - Self.patience))
            // After the Mac sleeps, carry on from the present.
            let begin = max(from, end - 480_000)
            guard end > begin else { return ([[], []], from, delayFrames) }
            var result = [[Float](repeating: 0, count: Int(end - begin)), [Float](repeating: 0, count: Int(end - begin))]
            if !waiting[0].isEmpty, waitingStart < end {
                let offset = Int(max(0, waitingStart - begin))
                let skipped = Int(max(0, begin - waitingStart))
                let count = min(waiting[0].count - skipped, Int(end - begin) - offset)
                if count > 0 {
                    for side in 0..<2 { result[side].replaceSubrange(offset..<offset + count, with: waiting[side][skipped..<skipped + count]) }
                    drop(skipped + count)
                }
            }
            next = end
            return (result, begin, delayFrames)
        }
        return stride(from: 0, to: sides[0].count, by: Self.largestChunk).compactMap { offset in
            let end = min(sides[0].count, offset + Self.largestChunk)
            return Self.sample(sides.map { $0[offset..<end] }, at: start + Int64(offset) + shift)
        }
    }

    private static func sample(_ sides: [ArraySlice<Float>], at place: Int64) -> CMSampleBuffer? {
        let count = sides[0].count
        guard let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { return nil }
        pcm.frameLength = AVAudioFrameCount(count)
        for side in 0..<2 { sides[side].withUnsafeBufferPointer { pcm.floatChannelData![side].update(from: $0.baseAddress!, count: count) } }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Int32(rate)), presentationTimeStamp: CMTime(value: place, timescale: Int32(rate)), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                                   formatDescription: format.formatDescription, sampleCount: count, sampleTimingEntryCount: 1,
                                   sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample) == noErr, let sample,
              CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: pcm.audioBufferList) == noErr,
              CMSampleBufferSetDataReady(sample) == noErr else { return nil }
        return sample
    }
}
