import AVFoundation
import Foundation
#if os(macOS)
import CoreAudio
#endif

/// The computer's sound devices: where Screens can send sound, and where the guide track and vocal come in.
enum AudioDevices {
    struct Device: Identifiable, Equatable {
        let id: String
        let name: String
        let inputChannels: Int
        let outputChannels: Int
        var record: JSONRecord { ["uid": id, "name": name, "input_channels": inputChannels, "output_channels": outputChannels] }
    }

    static func all() -> [Device] {
        #if os(macOS)
        var size: UInt32 = 0
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard let uid = string(id, kAudioDevicePropertyDeviceUID), let name = string(id, kAudioObjectPropertyName) else { return nil }
            return Device(id: uid, name: name, inputChannels: channels(id, kAudioDevicePropertyScopeInput), outputChannels: channels(id, kAudioDevicePropertyScopeOutput))
        }
        #else
        // iPadOS has one sound route at a time: the inputs it offers (the built-in microphone, an interface or mixer on
        // USB-C, a headset), and the output sound plays through now.
        let session = AVAudioSession.sharedInstance()
        let inputs = (session.availableInputs ?? []).map { port in
            Device(id: port.uid, name: port.portName, inputChannels: max(port.channels?.count ?? 0, 1), outputChannels: 0)
        }
        let outputs = session.currentRoute.outputs.map { port in
            Device(id: port.uid, name: port.portName, inputChannels: 0, outputChannels: max(port.channels?.count ?? 0, 2))
        }
        return outputs + inputs.filter { input in !outputs.contains { $0.id == input.id } }
        #endif
    }

    static func name(for uid: String) -> String? { all().first { $0.id == uid }?.name }

    #if os(macOS)
    /// The unique ID of the Mac's default sound output.
    static func defaultOutputUID() -> String {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return "" }
        return string(device, kAudioDevicePropertyDeviceUID) ?? ""
    }

    /// The input the Mac listens to unless an app chooses another.
    static func defaultInputUID() -> String {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return "" }
        return string(device, kAudioDevicePropertyDeviceUID) ?? ""
    }
    #else
    /// Where sound plays now on iPad.
    static func defaultOutputUID() -> String { AVAudioSession.sharedInstance().currentRoute.outputs.first?.uid ?? "" }
    static func defaultInputUID() -> String { AVAudioSession.sharedInstance().currentRoute.inputs.first?.uid ?? AVAudioSession.sharedInstance().availableInputs?.first?.uid ?? "" }

    /// Whether an input is the device's own microphone.
    static func isBuiltIn(_ uid: String) -> Bool {
        AVAudioSession.sharedInstance().availableInputs?.first { $0.uid == uid }?.portType == .builtInMic
    }
    #endif

    #if os(macOS)
    /// Whether a device is the Mac's own microphone, speakers or headphone jack.
    static func isBuiltIn(_ uid: String) -> Bool {
        guard let id = deviceID(for: uid) else { return false }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &transport) == noErr && transport == kAudioDeviceTransportTypeBuiltIn
    }

    static func deviceID(for uid: String) -> AudioDeviceID? {
        var size: UInt32 = 0
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return nil }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return nil }
        return ids.first { string($0, kAudioDevicePropertyDeviceUID) == uid }
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func channels(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let list = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { list.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, list) == noErr else { return 0 }
        let buffers = UnsafeMutableAudioBufferListPointer(list.assumingMemoryBound(to: AudioBufferList.self))
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
    #endif

    @MainActor static func register(in store: StudioStore) {
        AudioDeviceNames.resolve = { name(for: $0) }
        AudioDeviceNames.inputChannels = { uid in all().first { $0.id == uid }?.inputChannels ?? 2 }
        AudioDeviceNames.outputChannels = { uid in
            #if os(macOS)
            let device = uid.isEmpty ? defaultOutputUID() : uid
            return all().first { $0.id == device }?.outputChannels ?? 2
            #else
            let device = uid.isEmpty ? defaultOutputUID() : uid
            return all().first { $0.id == device }?.outputChannels ?? 2
            #endif
        }
        store.registerNativeTool(name: "list_audio_devices", description: "List this Mac's sound devices with their input and output channels, for choosing the main output and Listen devices in Settings › Audio, the sound of video inputs and audio inputs in Settings › Inputs, and the guide track and vocal inputs.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                                    CommandField("outputs", "array", "Devices Screens can play through.", items: ["type": "object"]),
                                    CommandField("inputs", "array", "Devices sound can come in on: inputs, the guide track or the vocal.", items: ["type": "object"])
                                 ]), readOnly: true) { _ in
            let devices = all()
            return ["outputs": devices.filter { $0.outputChannels > 0 }.map(\.record), "inputs": devices.filter { $0.inputChannels > 0 }.map(\.record)]
        }
    }
}
