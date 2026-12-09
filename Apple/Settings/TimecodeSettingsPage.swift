import SwiftUI

/// Settings › Inputs › Timecode, as ProPresenter's Timecode window: whether Screens listens, LTC from a sound input's
/// channel or MIDI Time Code from a MIDI source, the frame rate and an offset, then what is arriving and which timeline
/// it plays. Every control runs set_timecode_settings; the readout is get_timecode.
struct TimecodeSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var input = TimecodeInput.shared
    @ObservedObject private var audio = InputAudio.shared
    @ObservedObject private var midi = MIDIControl.shared
    @State private var devices: [AudioDevices.Device] = []
    @State private var offsetProblem: String?

    private var setup: TimecodeSetup { store.showSetup.inputs.timecode }
    private var inputDevices: [AudioDevices.Device] { devices.filter { $0.inputChannels > 0 } }
    private var channelCount: Int {
        let device = setup.audioDeviceUID.isEmpty ? inputDevices.first : inputDevices.first { $0.id == setup.audioDeviceUID }
        return max(setup.audioChannel, device?.inputChannels ?? 2)
    }
    private var following: ServiceItem? { input.followingItemID.flatMap { id in store.service.items.first { $0.id == id } } }
    private var timelines: [ServiceItem] { store.service.items.filter { $0.timing?.timecode == true } }

    private func change(_ fields: JSONRecord) { run("set_timecode_settings", fields) }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { setup.enabled }, set: { change(["enabled": $0]) })) {
                    Text("Listen for timecode")
                    Text("Timelines set to follow timecode play in step with it.")
                }
                Picker("Source", selection: Binding(get: { setup.source.rawValue }, set: { change(["source": $0]) })) {
                    ForEach(TimecodeSetup.Source.allCases, id: \.self) { source in
                        Label(source.title, systemImage: source == .audio ? "waveform" : "pianokeys").tag(source.rawValue)
                    }
                }
                if setup.source == .audio {
                    if setup.enabled && audio.access != "authorized" {
                        LabeledContent {
                            if audio.access == "not_determined" {
                                Button("Allow Microphone Access…") { run("request_audio_input_access", [:]) }
                            } else {
                                Button("Open Privacy Settings") { run("open_privacy_settings", ["kind": "microphone"]) }
                            }
                        } label: {
                            Text("Microphone access")
                            Text("macOS calls every sound input a microphone. You decide whether Screens can hear it.")
                        }
                    }
                    Picker("Audio input", selection: Binding(get: { setup.audioDeviceUID }, set: { change(["audio_device_uid": $0]) })) {
                        Text("Default input").tag("")
                        ForEach(inputDevices) { device in
                            Label(device.name, systemImage: "waveform").tag(device.id)
                        }
                        if !setup.audioDeviceUID.isEmpty && !inputDevices.contains(where: { $0.id == setup.audioDeviceUID }) {
                            Label("Not connected", systemImage: "waveform.slash").tag(setup.audioDeviceUID)
                        }
                    }
                    Picker("Channel", selection: Binding(get: { setup.audioChannel }, set: { change(["audio_channel": $0]) })) {
                        ForEach(1...channelCount, id: \.self) { Text("Channel \($0)").tag($0) }
                    }
                } else {
                    Picker("MIDI source", selection: Binding(get: { setup.midiSource }, set: { change(["midi_source": $0]) })) {
                        Text("Any source").tag("")
                        ForEach(midi.sources) { source in
                            Label(source.name, systemImage: "pianokeys").tag(source.name)
                        }
                        if !setup.midiSource.isEmpty && !midi.sources.contains(where: { $0.name == setup.midiSource }) {
                            Text("Not connected – " + setup.midiSource).tag(setup.midiSource)
                        }
                    }
                }
                Picker("Format", selection: Binding(get: { setup.format.rawValue }, set: { change(["format": $0]) })) {
                    ForEach(TimecodeFormat.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                }
                FormTextField(title: "Offset", prompt: "00:00:00:00", value: setup.record["offset_text"] as? String ?? "") { text in
                    guard let seconds = Timecode.seconds(from: text.isEmpty ? "0" : text, frames: input.frameCount) else {
                        offsetProblem = "Type the offset as hours, minutes, seconds and frames, such as -00:00:01:15."
                        return
                    }
                    offsetProblem = nil
                    change(["offset": seconds])
                }
                if let offsetProblem {
                    Text(offsetProblem).font(.caption).foregroundStyle(.secondary)
                }
            } footer: {
                Text("Added to the incoming time before it is matched to timelines. Use a minus sign to move it earlier.")
            }
            Section {
                LabeledContent {
                    Text(input.current?.text ?? "--:--:--:--")
                        .font(.system(size: 20, weight: .medium, design: .rounded))
                        .monospacedDigit()
                } label: {
                    Text(input.state.title)
                    Text(input.issue ?? stateDetail)
                }
                LabeledContent("Playing") {
                    Text(following?.title ?? "No timeline").foregroundStyle(following == nil ? .secondary : .primary)
                }
                LabeledContent("Timelines that follow timecode") {
                    Text(timelines.isEmpty ? "None" : timelines.map { item in
                        item.title + " at " + Timecode.text(seconds: item.timing?.timecodeStart ?? 0, frames: input.frameCount)
                    }.joined(separator: ", "))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                }
            } header: {
                Text("Incoming")
            } footer: {
                Text("Turn on Timecode under a presentation's Timeline and set when it starts.")
            }
        }
        .formStyle(.grouped)
        .labeledContentStyle(SettingsRowStyle())
        .onAppear {
            devices = AudioDevices.all()
            midi.refresh()
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                let next = AudioDevices.all()
                if next != devices { devices = next }
            }
        }
    }

    private var stateDetail: String {
        switch input.state {
        case .notEngaged: "Turn on Listen for timecode to hear it."
        case .stopped: "Waiting for timecode."
        case .playing: input.heardFrames.map { "\($0) frames a second" + (input.current?.dropFrame == true ? ", drop frame" : "") } ?? "Timecode is arriving."
        case .error: "Timecode cannot be heard."
        }
    }
}
