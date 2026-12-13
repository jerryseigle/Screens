import AVFoundation
import HaishinKit
import RTMPHaishinKit
import VideoToolbox

/// The Swift RTMP transport runs its encoder and socket on their own actors.
final class RTMPPublisher {
    private let connection = RTMPConnection()
    private let stream: RTMPStream
    init() { stream = RTMPStream(connection: connection) }

    func connect(server: String, key: String, size: FeedSize, fps: Int, rate: Int) async throws {
        let settings = VideoCodecSettings(
            videoSize: size.size, bitRate: rate,
            profileLevel: kVTProfileLevel_H264_High_AutoLevel as String, maxKeyFrameIntervalDuration: 2,
            allowFrameReordering: false, expectedFrameRate: Double(fps))
        try await stream.setVideoSettings(settings)
        // Stereo AAC. The sound arrives as two channels at 48 kHz, which the encoder follows.
        try await stream.setAudioSettings(AudioCodecSettings(bitRate: 160_000, sampleRate: StreamSound.rate))
        _ = try await connection.connect(server)
        try Task.checkCancellation()
        _ = try await stream.publish(key)
    }
    func video(_ buffer: CMSampleBuffer) async { await stream.append(buffer) }
    func audio(_ buffer: CMSampleBuffer) async {
        guard let (samples, time) = BroadcastMicrophone.pcm(buffer) else { return }
        await stream.append(samples, when: time)
    }
    func statistics() async -> (connected: Bool, bytesPerSecond: Int, fps: Int) {
        let connected = await connection.connected
        let publishing = await stream.readyState == .publishing
        return (connected && publishing, await stream.info.currentBytesPerSecond, Int(await stream.currentFPS))
    }
    func close() async {
        _ = try? await stream.close()
        try? await connection.close()
    }
}
