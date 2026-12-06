import AVFoundation

/// Captures only the system input explicitly enabled by the operator in Broadcast Studio.
final class BroadcastMicrophone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.churchsimply.screens.broadcast.microphone")
    private let deliver: @Sendable (CMSampleBuffer) -> Void

    init(deliver: @escaping @Sendable (CMSampleBuffer) -> Void) { self.deliver = deliver }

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
    { deliver(sampleBuffer) }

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
            sampleTime: AVAudioFramePosition(hostTime * format.sampleRate), atRate: format.sampleRate)
        return (buffer, when)
    }
}
