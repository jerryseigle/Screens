import SwiftUI

/// The sound group a video input and an audio input share in Settings › Inputs: Audio source, Plays in, Audio delay, Volume and
/// Channels, with a row for each of the device's channels and a Routing… sheet. Every control runs update_video_input,
/// update_audio_input, set_input_channel, set_input_channels, set_inputs_page or request_audio_input_access.
struct InputSoundRows: View {
    let inputID: String
    let sound: InputSound
    let devices: [AudioDevices.Device]
    let screensChannels: Int
    let run: (String, JSONRecord) -> Void
    /// Runs the input's own update command with these fields.
    let update: (JSONRecord) -> Void
    @ObservedObject private var audio = InputAudio.shared

    private var inputDevices: [AudioDevices.Device] { devices.filter { $0.inputChannels > 0 } }
    private var connected: Bool { inputDevices.contains { $0.id == sound.deviceUID } }
    private var playing: Bool { audio.states[inputID]?.on == true }
    private var inRoom: Bool { audio.states[inputID]?.inRoom ?? sound.inRoom ?? true }

    var body: some View {
        if audio.access != "authorized" && !sound.deviceUID.isEmpty {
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
        Picker("Audio source", selection: Binding(get: { sound.deviceUID }, set: { update(["audio_device_uid": $0]) })) {
            Text("None").tag("")
            ForEach(inputDevices) { device in
                Label(device.name, systemImage: "waveform").tag(device.id)
            }
            if !sound.deviceUID.isEmpty && !connected {
                Label("Not connected – " + sound.deviceName, systemImage: "waveform.slash").tag(sound.deviceUID)
            }
        }
        if !sound.deviceUID.isEmpty {
            LabeledContent {
                Picker("Plays in", selection: Binding(get: { inRoom ? "room_and_stream" : "stream" }, set: { update(["plays_in": $0]) })) {
                    Text("Stream only").tag("stream")
                    Text("Room and stream").tag("room_and_stream")
                }
                .labelsHidden()
                .fixedSize()
            } label: {
                Text("Plays in")
                if audio.states[inputID]?.canLoop == true {
                    Label("This input and the room's sound use the same device. If its feed includes Screens' sound, it will loop.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } else {
                    Text(inRoom ? "Comes out of the main output, and goes to streams and recordings."
                         : "Goes to streams, recordings, NDI and SDI. It stays out of the speakers, so it can't loop.")
                }
            }
            LabeledContent("Audio delay") {
                StepperField(value: sound.delayMS, range: InputSound.delayRange, step: 5, unit: "ms") { update(["delay_ms": $0]) }
            }
            LabeledContent("Volume") {
                CommitSlider(value: sound.levelDB, range: InputSound.levelRange, step: 0.5, width: 170, lowSymbol: "speaker.fill", highSymbol: "speaker.wave.3.fill",
                             meter: { [inputID] in InputAudio.shared.meter(inputID) }, format: { SoundText.decibels($0) }) { update(["level_db": $0]) }
            }
            LabeledContent {
                Button("Routing…") { run("set_inputs_page", ["routing_input_id": inputID]) }
                    .disabled(sound.channels.isEmpty)
            } label: {
                HStack(spacing: 6) {
                    Text("Channels")
                    Image(systemName: playing ? "speaker.wave.2.fill" : "speaker.fill")
                        .font(.caption).foregroundStyle(playing ? Color.red : Color.secondary)
                        .help(playing ? "Heard now" : "Silent")
                }
                Text(audio.states[inputID]?.reason ?? (connected ? "Off" : "Connect the device, or choose another."))
            }
            if !sound.channels.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    VStack(spacing: 0) {
                        ForEach(Array(sound.channels.enumerated()), id: \.element.number) { index, channel in
                            if index > 0 { Divider() }
                            InputChannelRow(inputID: inputID, channel: channel, run: run)
                        }
                    }
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.08)) }
                    HStack(spacing: 4) {
                        Text("Select").foregroundStyle(.secondary)
                        Button("All") { run("set_input_channels", ["input_id": inputID, "on": true]) }.buttonStyle(.link)
                        Text("/").foregroundStyle(.tertiary)
                        Button("None") { run("set_input_channels", ["input_id": inputID, "on": false]) }.buttonStyle(.link)
                    }
                    .font(.caption)
                }
            }
        }
    }
}

/// One of an input device's channels: whether it plays, its meter and loudest recent peak as it comes in, and its trim.
private struct InputChannelRow: View {
    let inputID: String
    let channel: InputChannel
    let run: (String, JSONRecord) -> Void

    private func set(_ fields: JSONRecord) {
        run("set_input_channel", fields.merging(["input_id": inputID, "channel": channel.number]) { $1 })
    }

    var body: some View {
        HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { channel.on }, set: { set(["on": $0]) })) {
                Text("Channel \(channel.number)").monospacedDigit()
            }
            .toggleStyle(.checkbox)
            .frame(width: 96, alignment: .leading)
            SoundMeter(read: reading, thickness: 5)
            PeakReadout(read: reading)
                .font(.caption.monospacedDigit())
                .frame(width: 30, alignment: .trailing)
            StepperField(value: channel.gainDB, range: InputSound.gainRange, step: 1, unit: "dB", width: 40) { set(["gain_db": $0]) }
                .help("Trim for channel \(channel.number)")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .opacity(channel.on ? 1 : 0.55)
    }

    private var reading: () -> MeterReading {
        { [inputID, number = channel.number] in InputAudio.shared.channelMeter(inputID, channel: number) }
    }
}

/// The Routing sheet: the device's channels down the side and Screens' channels across the top. A blue square sends
/// that device channel to that Screens channel; a mono microphone usually plays both Left and Right.
struct InputRoutingSheet: View {
    let inputID: String
    let inputName: String
    let sound: InputSound
    let screensChannels: Int
    let run: (String, JSONRecord) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Routing").font(.headline)
                Text("Choose the Screens channels each of \(sound.deviceName.isEmpty ? inputName : sound.deviceName)'s channels plays on.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ScrollView([.horizontal, .vertical]) {
                Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                    GridRow {
                        Color.clear.frame(width: 1, height: 1)
                        ForEach(1...max(1, screensChannels), id: \.self) { number in
                            Text(ScreensChannelName.short(number, of: screensChannels))
                                .font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
                                .frame(width: 44)
                        }
                    }
                    ForEach(sound.channels, id: \.number) { channel in
                        GridRow {
                            Text("Channel \(channel.number)").font(.callout.monospacedDigit())
                                .frame(minWidth: 84, alignment: .leading)
                            ForEach(1...max(1, screensChannels), id: \.self) { number in
                                cell(channel, number)
                            }
                        }
                    }
                }
                .padding(2)
            }
            .frame(maxHeight: 360)
            HStack {
                Button("Auto") { run("set_input_channels", ["input_id": inputID, "preset": "auto"]) }
                Spacer()
                Button("Done") { run("set_inputs_page", ["routing_input_id": ""]) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 380)
    }

    private func cell(_ channel: InputChannel, _ number: Int) -> some View {
        let on = channel.to.contains(number)
        return Button {
            let next = on ? channel.to.filter { $0 != number } : (channel.to + [number]).sorted()
            run("set_input_channel", ["input_id": inputID, "channel": channel.number, "screens_channels": next])
        } label: {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(on ? Color.accentColor : Color.primary.opacity(0.1))
                .frame(width: 44, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Channel \(channel.number) plays on \(ScreensChannelName.long(number, of: screensChannels))")
        .accessibilityLabel("Channel \(channel.number) to \(ScreensChannelName.long(number, of: screensChannels))")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// How Screens' channels are named on screen: Left and Right when Screens mixes in stereo, numbers otherwise.
enum ScreensChannelName {
    static func short(_ number: Int, of count: Int) -> String {
        count == 2 ? (number == 1 ? "Left" : "Right") : "\(number)"
    }

    static func long(_ number: Int, of count: Int) -> String {
        count == 2 ? (number == 1 ? "Left" : "Right") : "Screens channel \(number)"
    }
}
