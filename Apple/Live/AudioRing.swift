import Accelerate
import AudioToolbox
import AVFoundation
#if os(macOS)
import CoreAudio
#endif
import Foundation
import os

/// A ring of planar float samples: one thread writes (an input device, or a video's sound) and any number of readers
/// each keep their own place (the main output's render). A reader holds back a little sound as a cushion, plus any
/// delay it asks for, and waits in silence for the cushion after it runs dry rather than repeating sound.
final class AudioRing: @unchecked Sendable {
    let channels: Int
    let capacity: Int
    let sampleRate: Double
    private let storage: [UnsafeMutablePointer<Float>]
    private var written: Int64 = 0
    private let lock = OSAllocatedUnfairLock()

    init(channels: Int, sampleRate: Double, seconds: Double = 2.5) {
        self.channels = max(1, channels)
        self.sampleRate = sampleRate
        capacity = max(4096, Int(sampleRate * seconds))
        storage = (0..<max(1, channels)).map { _ in
            let buffer = UnsafeMutablePointer<Float>.allocate(capacity: max(4096, Int(sampleRate * seconds)))
            buffer.initialize(repeating: 0, count: max(4096, Int(sampleRate * seconds)))
            return buffer
        }
    }

    deinit { storage.forEach { $0.deallocate() } }

    /// Adds frames from planar channel pointers. Missing channels are written as silence.
    func write(_ source: [UnsafePointer<Float>], frames: Int) {
        guard frames > 0 else { return }
        lock.withLockUnchecked {
            let start = Int(written % Int64(capacity))
            for channel in 0..<channels {
                let target = storage[channel]
                let first = min(frames, capacity - start)
                if channel < source.count {
                    (target + start).update(from: source[channel], count: first)
                    if first < frames { target.update(from: source[channel] + first, count: frames - first) }
                } else {
                    (target + start).update(repeating: 0, count: first)
                    if first < frames { target.update(repeating: 0, count: frames - first) }
                }
            }
            written += Int64(frames)
        }
    }

    /// Adds frames of interleaved samples.
    func write(interleaved source: UnsafePointer<Float>, channels sourceChannels: Int, frames: Int) {
        guard frames > 0, sourceChannels > 0 else { return }
        lock.withLockUnchecked {
            let start = Int(written % Int64(capacity))
            for frame in 0..<frames {
                let position = (start + frame) % capacity
                for channel in 0..<channels {
                    storage[channel][position] = channel < sourceChannels ? source[frame * sourceChannels + channel] : 0
                }
            }
            written += Int64(frames)
        }
    }

    /// One reader's place in the ring.
    final class Reader: @unchecked Sendable {
        fileprivate var position: Int64 = -1
        fileprivate var waiting = true
    }

    /// Copies frames for one reader into planar destinations, holding back `cushion` frames plus `delay` frames.
    /// Returns false (and fills silence) while the reader waits for enough sound.
    @discardableResult
    func read(_ reader: Reader, into destination: [UnsafeMutablePointer<Float>], frames: Int, cushion: Int, delay: Int) -> Bool {
        lock.withLockUnchecked {
            let hold = Int64(min(capacity - frames - 1, max(0, cushion + delay)))
            var available = written - reader.position
            if reader.position < 0 || available < 0 || available > Int64(capacity - frames) || available > hold + Int64(cushion * 3 + frames) {
                // First read, fallen too far behind, or drifted ahead: start again the cushion behind the writer.
                reader.position = max(0, written - hold)
                reader.waiting = written < hold
                available = written - reader.position
            } else if !reader.waiting && available + Int64(cushion) < hold {
                // The delay grew: hold back until there is enough sound to play it late.
                reader.waiting = true
            }
            if reader.waiting {
                guard available >= hold, available >= Int64(frames) else {
                    destination.forEach { $0.update(repeating: 0, count: frames) }
                    return false
                }
                reader.waiting = false
            }
            if available < Int64(frames) {
                // Ran dry: wait in silence for the cushion to build again rather than repeat sound.
                reader.waiting = true
                destination.forEach { $0.update(repeating: 0, count: frames) }
                return false
            }
            let start = Int(reader.position % Int64(capacity))
            let first = min(frames, capacity - start)
            for (channel, target) in destination.enumerated() {
                guard channel < channels else { target.update(repeating: 0, count: frames); continue }
                target.update(from: storage[channel] + start, count: first)
                if first < frames { (target + first).update(from: storage[channel], count: frames - first) }
            }
            reader.position += Int64(frames)
            return true
        }
    }
}

/// How loud one channel reads on a meter, in dBFS: 0 is the loudest a sample can be, and -120 is silence.
struct MeterReading: Equatable, Sendable {
    /// The level now. It jumps up with each peak and falls back at 20 dB a second, as a mixer's meter does.
    var level: Float
    /// The loudest recent peak, held for a moment and then falling, as a mixer's peak light does.
    var hold: Float

    static let silent = MeterReading(level: PeakMeter.floor, hold: PeakMeter.floor)

    /// The louder of two readings, for one meter showing several channels.
    func louder(_ other: MeterReading) -> MeterReading { MeterReading(level: max(level, other.level), hold: max(hold, other.hold)) }

    /// The same reading after a gain, such as a channel's trim and an input's level.
    func adjusted(by decibels: Float) -> MeterReading {
        MeterReading(level: max(PeakMeter.floor, level + decibels), hold: max(PeakMeter.floor, hold + decibels))
    }

    /// The sound reached full scale (0 dBFS) within the last moment. Digital audio cannot go louder, so it was clipped
    /// and distorted, and a mixer's clip light shows it.
    var clipped: Bool { hold >= 0 }

    /// The level rounded to a tenth of a decibel, for commands.
    var decibels: Double { (Double(level) * 10).rounded() / 10 }
}

/// A peak meter for each channel that works as a mixer's does: every sample counts, the level jumps up at once and
/// falls back at 20 dB a second, and the loudest peak holds for a second and a half before it falls too. The sound
/// thread records; any number of meters on screen read it without taking anything away from each other.
final class PeakMeter: @unchecked Sendable {
    static let floor: Float = -120
    static let fallPerSecond: Float = 20
    static let holdSeconds = 1.5

    private let lock = OSAllocatedUnfairLock()
    private var levels: [Float]
    private var times: [Double]
    private var holds: [Float]
    private var holdUntil: [Double]

    init(channels: Int) {
        let count = max(0, channels)
        levels = Array(repeating: Self.floor, count: count)
        times = Array(repeating: 0, count: count)
        holds = Array(repeating: Self.floor, count: count)
        holdUntil = Array(repeating: 0, count: count)
    }

    static func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }

    private static func fallen(_ level: Float, since: Double, now: Double) -> Float {
        max(floor, level - fallPerSecond * Float(max(0, now - since)))
    }

    private func held(_ channel: Int, _ now: Double) -> Float {
        now <= holdUntil[channel] ? holds[channel] : Self.fallen(holds[channel], since: holdUntil[channel], now: now)
    }

    /// Measures one buffer of a channel: the loudest of all its samples.
    func record(_ channel: Int, _ samples: UnsafePointer<Float>, frames: Int) {
        guard frames > 0 else { return }
        var peak: Float = 0
        vDSP_maxmgv(samples, 1, &peak, vDSP_Length(frames))
        let level = peak > 0 ? max(Self.floor, 20 * log10f(peak)) : Self.floor
        let now = Self.now()
        lock.withLockUnchecked {
            guard channel < levels.count else { return }
            levels[channel] = max(Self.fallen(levels[channel], since: times[channel], now: now), level)
            times[channel] = now
            if level >= held(channel, now) {
                holds[channel] = level
                holdUntil[channel] = now + Self.holdSeconds
            }
        }
    }

    /// What each channel reads now.
    func read() -> [MeterReading] {
        let now = Self.now()
        return lock.withLockUnchecked {
            levels.indices.map { channel in
                let level = Self.fallen(levels[channel], since: times[channel], now: now)
                return MeterReading(level: level, hold: max(level, held(channel, now)))
            }
        }
    }

    /// The loudest of every channel, for one meter showing them all.
    func loudest() -> MeterReading { read().reduce(MeterReading.silent) { $0.louder($1) } }
}

#if os(macOS)
/// One sound device's input, read straight from Core Audio so it reaches the main output with little delay. Each
/// device is opened once and shared by every input that uses it. It needs the operator's microphone permission.
final class AudioCapture: @unchecked Sendable {
    let uid: String
    private(set) var channels = 0
    private(set) var sampleRate = 48000.0
    private(set) var ring: AudioRing
    /// Peaks for each of the device's channels.
    private(set) var peaks: PeakMeter
    private var unit: AudioUnit?
    private var buffers: UnsafeMutableAudioBufferListPointer?
    private var maxFrames = 4096

    init?(uid: String) {
        self.uid = uid
        ring = AudioRing(channels: 1, sampleRate: 48000)
        peaks = PeakMeter(channels: 0)
        guard let device = AudioDevices.deviceID(for: uid) else { return nil }
        var description = AudioComponentDescription(componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput,
                                                    componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &description) else { return nil }
        var instance: AudioUnit?
        guard AudioComponentInstanceNew(component, &instance) == noErr, let unit = instance else { return nil }
        var on: UInt32 = 1, off: UInt32 = 0
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &on, UInt32(MemoryLayout<UInt32>.size))
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &off, UInt32(MemoryLayout<UInt32>.size))
        var deviceID = device
        guard AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &deviceID, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr else {
            AudioComponentInstanceDispose(unit)
            return nil
        }
        // The device's own format is on the input side of the input element; Screens asks for planar floats at its rate.
        var hardware = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hardware, &size) == noErr, hardware.mChannelsPerFrame > 0 else {
            AudioComponentInstanceDispose(unit)
            return nil
        }
        channels = Int(hardware.mChannelsPerFrame)
        sampleRate = hardware.mSampleRate > 0 ? hardware.mSampleRate : 48000
        var client = AudioStreamBasicDescription(mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
                                                 mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: UInt32(channels),
                                                 mBitsPerChannel: 32, mReserved: 0)
        AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &client, size)
        var slice: UInt32 = 0
        var sliceSize = UInt32(MemoryLayout<UInt32>.size)
        if AudioUnitGetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &slice, &sliceSize) == noErr, slice > 0 {
            maxFrames = Int(slice)
        }
        ring = AudioRing(channels: channels, sampleRate: sampleRate)
        let list = AudioBufferList.allocate(maximumBuffers: channels)
        for index in 0..<channels {
            let data = UnsafeMutableRawPointer.allocate(byteCount: maxFrames * 4, alignment: 16)
            list[index] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(maxFrames * 4), mData: data)
        }
        buffers = list
        self.unit = unit
        peaks = PeakMeter(channels: channels)
        var callback = AURenderCallbackStruct(inputProc: audioCaptureCallback, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size))
        guard AudioUnitInitialize(unit) == noErr, AudioOutputUnitStart(unit) == noErr else {
            stop()
            return nil
        }
    }

    fileprivate func capture(flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, time: UnsafePointer<AudioTimeStamp>, frames: UInt32) -> OSStatus {
        guard let unit, let buffers, Int(frames) <= maxFrames else { return noErr }
        for index in 0..<buffers.count { buffers[index].mDataByteSize = frames * 4 }
        let status = AudioUnitRender(unit, flags, time, 1, frames, buffers.unsafeMutablePointer)
        guard status == noErr else { return status }
        let planar = (0..<buffers.count).compactMap { buffers[$0].mData.map { UnsafePointer($0.assumingMemoryBound(to: Float.self)) } }
        ring.write(planar, frames: Int(frames))
        for (channel, samples) in planar.enumerated() { peaks.record(channel, samples, frames: Int(frames)) }
        return noErr
    }

    func stop() {
        if let unit {
            AudioOutputUnitStop(unit)
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
        }
        unit = nil
        if let buffers {
            for index in 0..<buffers.count { buffers[index].mData?.deallocate() }
            free(buffers.unsafeMutablePointer)
        }
        buffers = nil
    }

    deinit { stop() }
}

private let audioCaptureCallback: AURenderCallback = { refCon, flags, time, _, frames, _ in
    Unmanaged<AudioCapture>.fromOpaque(refCon).takeUnretainedValue().capture(flags: flags, time: time, frames: frames)
}
#endif

#if os(iOS)
/// One sound input on iPad: the built-in microphone, or an interface or mixer on USB-C, read through the audio
/// session's input as the Mac reads a device through Core Audio. iPadOS records from one input at a time, so opening an
/// input makes it the one the session uses. It needs the operator's microphone permission.
final class AudioCapture: @unchecked Sendable {
    let uid: String
    private(set) var channels = 0
    private(set) var sampleRate = 48000.0
    private(set) var ring: AudioRing
    /// Peaks for each of the input's channels.
    private(set) var peaks: PeakMeter
    private let engine = AVAudioEngine()

    init?(uid: String) {
        self.uid = uid
        ring = AudioRing(channels: 1, sampleRate: 48000)
        peaks = PeakMeter(channels: 0)
        let session = AVAudioSession.sharedInstance()
        guard let port = session.availableInputs?.first(where: { $0.uid == uid }) else { return nil }
        do {
            if session.category != .playAndRecord {
                try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            }
            try session.setPreferredInput(port)
            try session.setActive(true)
        } catch { return nil }
        let input = engine.inputNode
        let format = input.inputFormat(forBus: 0)
        guard format.channelCount > 0 else { return nil }
        channels = Int(format.channelCount)
        sampleRate = format.sampleRate > 0 ? format.sampleRate : 48000
        ring = AudioRing(channels: channels, sampleRate: sampleRate)
        peaks = PeakMeter(channels: channels)
        input.installTap(onBus: 0, bufferSize: 256, format: format) { [weak self] buffer, _ in
            guard let self, let data = buffer.floatChannelData else { return }
            let frames = Int(buffer.frameLength)
            let planar = (0..<min(self.channels, Int(buffer.format.channelCount))).map { UnsafePointer(data[$0]) }
            self.ring.write(planar, frames: frames)
            for (channel, samples) in planar.enumerated() { self.peaks.record(channel, samples, frames: frames) }
        }
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            return nil
        }
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    deinit { stop() }
}
#endif
