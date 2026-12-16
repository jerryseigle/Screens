import AVFoundation

/// Captures the Mac's own microphone or default sound input, when the operator chose it for streams and recordings.
final class BroadcastMicrophone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.churchpolished.screens.broadcast.microphone")
    let sound = StreamSound()

    enum Access: String, CaseIterable {
        case authorized, denied, restricted
        case notDetermined = "not_determined"
        case unknown
    }

    static var access: Access {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .authorized
        case .denied: .denied
        case .restricted: .restricted
        case .notDetermined: .notDetermined
        @unknown default: .unknown
        }
    }

    static func requestAccess() async -> Access {
        if access == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
        return access
    }

    func start() async throws {
        guard await Self.requestAccess() == .authorized else {
            throw StudioError("Enable microphone access for Screens in system settings, or choose No audio.")
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
                    guard let device = AVCaptureDevice.default(for: .audio) else {
                        throw StudioError("Connect a microphone or mixer input.")
                    }
                    let input = try AVCaptureDeviceInput(device: device)
                    let output = AVCaptureAudioDataOutput()
                    guard session.canAddInput(input), session.canAddOutput(output) else {
                        throw StudioError("The microphone is in use or unavailable.")
                    }
                    session.addInput(input)
                    session.addOutput(output)
                    output.setSampleBufferDelegate(self, queue: queue)
                    session.startRunning()
                    guard session.isRunning else { throw StudioError("Audio capture could not start.") }
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
    func stop() { queue.async { [self] in if session.isRunning { session.stopRunning() } } }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection)
    {
        guard let (buffer, when) = Self.pcm(sampleBuffer), let float = Self.planar(buffer), let data = float.floatChannelData else { return }
        sound.push((0..<Int(float.format.channelCount)).map { UnsafePointer(data[$0]) }, frames: Int(float.frameLength),
                   rate: float.format.sampleRate, hostTime: when.hostTime)
    }

    /// Microphones deliver whole numbers or floats, side by side or apart. The stream takes separate floats.
    private static func planar(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format.commonFormat == .pcmFormatFloat32, !buffer.format.isInterleaved { return buffer }
        let source = buffer.format
        let format = source.channelLayout.map { AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: source.sampleRate, interleaved: false, channelLayout: $0) }
            ?? AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: source.sampleRate, channels: source.channelCount, interleaved: false)
        guard let format, let converter = AVAudioConverter(from: source, to: format),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength) else { return nil }
        guard (try? converter.convert(to: output, from: buffer)) != nil else { return nil }
        return output
    }

    static func pcm(_ sample: CMSampleBuffer) -> (AVAudioPCMBuffer, AVAudioTime)? {
        guard let description = sample.formatDescription else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sample.numSamples)) else {
            return nil
        }
        buffer.frameLength = buffer.frameCapacity
        guard
            CMSampleBufferCopyPCMDataIntoAudioBufferList(
                sample, at: 0, frameCount: Int32(sample.numSamples),
                into: buffer.mutableAudioBufferList) == noErr
        else { return nil }
        let hostTime = sample.presentationTimeStamp.seconds
        guard hostTime.isFinite, hostTime >= 0 else { return nil }
        let when = AVAudioTime(
            hostTime: AVAudioTime.hostTime(forSeconds: hostTime),
            sampleTime: AVAudioFramePosition((hostTime * format.sampleRate).rounded()), atRate: format.sampleRate)
        return (buffer, when)
    }
}
