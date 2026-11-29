import AVFoundation
import AudioToolbox

/// Pull the selected output's clip at the video clock. This avoids capturing sounds from
/// the operator's desktop or from a different logical display.
@MainActor
final class ProgramAudioCapture {
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
    private let origin = CMClockGetTime(CMClockGetHostTimeClock())
    private var submitted: Int64 = 0
    private var reader: ExtAudioFileRef?
    private var clipID: String?
    private var sourceRate: Double = 48000
    private var readHead: Double = 0
    deinit { if let reader { ExtAudioFileDispose(reader) } }

    func next(outputID: String, now: CMTime) -> CMSampleBuffer? {
        next(playing: OutputAudio.shared.playback(outputID), now: now)
    }
    func next(playing: (clip: OutputAudio.Clip, seconds: Double, volume: Float)?, now: CMTime) -> CMSampleBuffer? {
        let end = CMTimeConvertScale(CMTimeSubtract(now, origin), timescale: 48000, method: .roundTowardZero).value
        guard end > submitted else { return nil }
        // An operating-system suspension may skip minutes of audio. Resume on the current clock.
        let count = UInt32(min(12000, end - submitted))
        submitted = end - Int64(count)
        let timestamp = CMTimeAdd(origin, CMTime(value: submitted, timescale: 48000))
        submitted = end
        guard let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count), let samples = pcm.floatChannelData?[0] else {
            return nil
        }
        pcm.frameLength = count
        samples.initialize(repeating: 0, count: Int(count))
        if let playing {
            let start = max(0, playing.seconds - Double(count) / 48000)
            if clipID != playing.clip.id {
                close()
                clipID = playing.clip.id
                if ExtAudioFileOpenURL(playing.clip.url as CFURL, &reader) == noErr, let reader {
                    var source = AudioStreamBasicDescription()
                    var length = UInt32(MemoryLayout.size(ofValue: source))
                    if ExtAudioFileGetProperty(reader, kExtAudioFileProperty_FileDataFormat, &length, &source) == noErr {
                        sourceRate = source.mSampleRate
                    }
                    var client = format.streamDescription.pointee
                    if ExtAudioFileSetProperty(
                        reader, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout.size(ofValue: client)), &client)
                        != noErr
                    {
                        close()
                    }
                    readHead = -1
                }
            }
            if let reader {
                if abs(readHead - start) > 0.12 {
                    ExtAudioFileSeek(reader, Int64(start * sourceRate))
                    readHead = start
                }
                var frames = count
                if ExtAudioFileRead(reader, &frames, pcm.mutableAudioBufferList) == noErr {
                    readHead += Double(frames) / 48000
                    for i in 0..<Int(frames) { samples[i] *= playing.volume }
                }
            }
        } else if clipID != nil {
            close()
        }
        pcm.frameLength = count
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 48000), presentationTimeStamp: timestamp, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard
            CMSampleBufferCreate(
                allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                formatDescription: format.formatDescription, sampleCount: Int(count), sampleTimingEntryCount: 1,
                sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample) == noErr,
            let sample,
            CMSampleBufferSetDataBufferFromAudioBufferList(
                sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
                flags: 0, bufferList: pcm.audioBufferList) == noErr,
            CMSampleBufferSetDataReady(sample) == noErr
        else { return nil }
        return sample
    }
    private func close() {
        if let reader { ExtAudioFileDispose(reader) }
        reader = nil
        clipID = nil
    }
}
