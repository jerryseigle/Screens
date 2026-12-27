import AVFoundation
import Foundation

/// How loud every channel of Director's sound input is, for the channel list on its page, so the operator can see which
/// one a microphone is on. It opens the input only while the page shows, keeps no sound, and never asks for the
/// microphone.
@MainActor
final class DirectorInput: ObservableObject {
    static let shared = DirectorInput()
    @Published private(set) var channels = 0
    private var capture: AudioCapture?
    private var uid: String?

    func show(_ device: String?) {
        let wanted = device.map { $0.isEmpty ? AudioDevices.defaultInputUID() : $0 }.flatMap { $0.isEmpty ? nil : $0 }
        let next = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized ? wanted : nil
        if next != uid {
            capture?.stop()
            capture = next.flatMap { AudioCapture(uid: $0) }
            uid = next
        }
        // Known from the device list even before Screens may hear it.
        let count = capture?.channels ?? AudioDevices.all().first { $0.id == wanted }?.inputChannels ?? 0
        if count != channels { channels = count }
    }

    func reading(_ channel: Int) -> MeterReading {
        let readings = capture?.peaks.read() ?? []
        return readings.indices.contains(channel - 1) ? readings[channel - 1] : .silent
    }
}
