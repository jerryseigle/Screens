import AVFoundation
import MediaToolbox
import os

/// A video's sound, taken from its player and played through Screens' sound engine so it follows the main output's
/// routing, delay, mute and solo, reaches the Listen output and NDI, and sits in the same mix as music and inputs. The
/// player keeps the clock, so picture and sound stay together. If the engine cannot start, the player plays the sound
/// itself as before.
final class VideoSound: @unchecked Sendable {
    private enum Route { case waiting, engine, direct }

    private let lock = OSAllocatedUnfairLock()
    private var ring: AudioRing?
    private var interleaved = false
    private var route = Route.waiting
    private var gain: Float = 1
    private var node: AVAudioSourceNode?
    private var closed = false

    /// Installs the tap on an item's sound. The item plays silently until the tap is ready.
    @MainActor
    static func attach(to item: AVPlayerItem, player: AVPlayer) -> VideoSound {
        let sound = VideoSound()
        Task { @MainActor in
            let tracks: [AVAssetTrack]
            do { tracks = try await item.asset.loadTracks(withMediaType: .audio) } catch { sound.useDirect(); return }
            guard let track = tracks.first else { return }
            var callbacks = MTAudioProcessingTapCallbacks(
                version: kMTAudioProcessingTapCallbacksVersion_0,
                clientInfo: Unmanaged.passRetained(sound).toOpaque(),
                init: { _, clientInfo, storage in storage.pointee = clientInfo },
                finalize: { tap in Unmanaged<VideoSound>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
                prepare: { tap, _, format in Unmanaged<VideoSound>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().prepare(format.pointee) },
                unprepare: nil,
                process: { tap, frames, _, buffers, framesOut, flagsOut in
                    guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else { return }
                    Unmanaged<VideoSound>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().process(buffers, frames: Int(framesOut.pointee))
                })
            var tap: MTAudioProcessingTap?
            guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr, let tap else {
                Unmanaged.passUnretained(sound).release()
                sound.useDirect()
                return
            }
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.audioTapProcessor = tap
            let mix = AVMutableAudioMix()
            mix.inputParameters = [parameters]
            item.audioMix = mix
            sound.ready?()
        }
        return sound
    }

    /// Called once the tap is installed, so the player can stop holding its sound back.
    var ready: (() -> Void)?
    /// Called when the engine cannot take the sound and the player must play it itself.
    var fallBack: (() -> Void)?

    var playsThroughEngine: Bool { lock.withLockUnchecked { route != .direct } }

    /// The video's own volume times the Video sound level. The main level applies in the engine's mix.
    func setGain(_ value: Float) { lock.withLockUnchecked { gain = value } }

    private func useDirect() {
        lock.withLockUnchecked { route = .direct }
        DispatchQueue.main.async { [self] in fallBack?() }
    }

    /// Called on the player's audio thread with the sound's format.
    private func prepare(_ format: AudioStreamBasicDescription) {
        guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32,
              format.mChannelsPerFrame > 0, format.mSampleRate > 0 else {
            useDirect()
            return
        }
        let channels = Int(format.mChannelsPerFrame)
        let ring = AudioRing(channels: channels, sampleRate: format.mSampleRate)
        lock.withLockUnchecked {
            self.ring = ring
            interleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        }
        let rate = format.mSampleRate
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated { connect(ring: ring, rate: rate, channels: channels) }
        }
    }

    @MainActor private func connect(ring: AudioRing, rate: Double, channels: Int) {
        guard !lock.withLockUnchecked({ closed }) else { return }
        do { try ScreensAudio.shared.start() } catch { useDirect(); return }
        let reader = AudioRing.Reader()
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(min(channels, 2)))!
        // Changes of level glide, so clearing a video or dragging its volume never clicks.
        let step = Float(1 / (0.08 * rate))
        let level = OSAllocatedUnfairLock(initialState: lock.withLockUnchecked { gain })
        let node = AVAudioSourceNode(format: format) { [weak self] _, _, frames, data -> OSStatus in
            let targets = UnsafeMutableAudioBufferListPointer(data).compactMap { $0.mData?.assumingMemoryBound(to: Float.self) }
            ring.read(reader, into: targets, frames: Int(frames), cushion: 1024, delay: 0)
            let gain = self?.lock.withLockUnchecked { self?.gain ?? 0 } ?? 0
            level.withLock { level in
                let from = level
                for target in targets {
                    level = from
                    for frame in 0..<Int(frames) {
                        if level != gain { level += max(-step, min(step, gain - level)) }
                        target[frame] *= level
                    }
                }
            }
            return noErr
        }
        let engine = ScreensAudio.shared.engine
        engine.attach(node)
        engine.connect(node, to: ScreensAudio.shared.ownMix, format: format)
        lock.withLockUnchecked {
            self.node = node
            route = .engine
        }
    }

    /// Called on the player's audio thread for each slice of sound: keep it for the engine and silence the player.
    private func process(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        let (ring, interleaved, route) = lock.withLockUnchecked { (self.ring, self.interleaved, self.route) }
        guard route != .direct, let ring else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        if interleaved, let data = buffers.first?.mData {
            ring.write(interleaved: data.assumingMemoryBound(to: Float.self), channels: ring.channels, frames: frames)
        } else {
            ring.write(buffers.compactMap { $0.mData.map { UnsafePointer($0.assumingMemoryBound(to: Float.self)) } }, frames: frames)
        }
        for buffer in buffers { buffer.mData?.initializeMemory(as: UInt8.self, repeating: 0, count: Int(buffer.mDataByteSize)) }
    }

    /// The video stopped: its node leaves the engine.
    @MainActor func close() {
        let node = lock.withLockUnchecked { () -> AVAudioSourceNode? in
            closed = true
            return self.node
        }
        if let node, node.engine != nil { ScreensAudio.shared.engine.detach(node) }
    }
}
