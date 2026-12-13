import SwiftUI

/// Settings › Audio: where everything Screens plays comes out. The main output (device, level, delay and which
/// device channel plays which Screens channel), Screens' own channels with mute, solo and a test tone for checking the
/// room, the music, video and clip levels, Listen for headphones at the desk, and sound for SDI and NDI outputs.
/// Every control runs set_audio_routing, set_audio_output_routing, set_audio_channel_monitor, set_audio_test_tone,
/// set_audio_page or open_settings.
struct AudioSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var engine = ScreensAudio.shared
    @ObservedObject private var choices = ScreenChoices.shared
    @State private var devices: [AudioDevices.Device] = []
    @State private var defaultOutputUID = ""

    private var routing: AudioRouting { store.showSetup.audio }
    private var outputs: [AudioDevices.Device] { devices.filter { $0.outputChannels > 0 } }
    private func set(_ fields: JSONRecord) { run("set_audio_routing", fields) }

    /// The main device's output channels, from the device list so the grid is right before anything has played.
    private var deviceChannels: Int {
        let uid = routing.outputDeviceUID.isEmpty ? defaultOutputUID : routing.outputDeviceUID
        if let device = devices.first(where: { $0.id == uid }) { return max(1, device.outputChannels) }
        return max(2, routing.outputMap?.count ?? 2)
    }

    var body: some View {
        Form {
            mainSection
            channelsSection
            levelsSection
            listenSection
            broadcastSection
        }
        .formStyle(.grouped)
        .labeledContentStyle(SettingsRowStyle())
        .onAppear(perform: loadDevices)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                loadDevices()
            }
        }
        // Checking switches are for this page only, so the room never stays muted or toned after it closes.
        .onDisappear {
            if engine.testToneChannel > 0 { run("set_audio_test_tone", ["channel": 0]) }
            for channel in engine.muted.union(engine.soloed) { run("set_audio_channel_monitor", ["channel": channel, "mute": false, "solo": false]) }
        }
    }

    private func loadDevices() {
        let next = AudioDevices.all()
        if next != devices { devices = next }
        defaultOutputUID = AudioDevices.defaultOutputUID()
    }

    // MARK: Main output

    private var mainSection: some View {
        Section {
            Picker(selection: Binding(get: { routing.outputDeviceUID }, set: { set(["output_device_uid": $0]) })) {
                Text("Mac's default output" + (defaultName.map { " (\($0))" } ?? "")).tag("")
                ForEach(outputs) { Text($0.name + "  ·  " + channelText($0.outputChannels)).tag($0.id) }
                if !routing.outputDeviceUID.isEmpty && !outputs.contains(where: { $0.id == routing.outputDeviceUID }) {
                    Text(routing.outputDeviceName + " (not connected)").tag(routing.outputDeviceUID)
                }
            } label: {
                Text("Device")
                Text(engineText)
            }
            LabeledContent {
                CommitSlider(value: routing.masterLevel, range: 0...1, width: 170, lowSymbol: "speaker.fill", highSymbol: "speaker.wave.3.fill",
                             meter: { ScreensAudio.shared.mixMeter }, format: SoundText.level) { set(["master_level": $0]) }
            } label: {
                Text("Level")
                Text("Everything Screens plays, together.")
            }
            LabeledContent {
                CommitSlider(value: routing.outputDelayMS, range: AudioRouting.delayRange, step: 5, width: 150, format: SoundText.milliseconds) { set(["output_delay_ms": $0]) }
            } label: {
                Text("Delay")
                Text("Hold the sound back to line it up with a projector or screen that runs late.")
            }
            DisclosureGroup(isExpanded: Binding(get: { choices.audioPage.mainRoutingOpen }, set: { run("set_audio_page", ["main_routing_open": $0]) })) {
                AudioRoutingGrid(routes: routing.outputRoutes(deviceChannels: deviceChannels), outputName: { "Output \($0)" },
                                 screensChannels: routing.channelCount) { device, screens in
                    run("set_audio_output_routing", ["target": "main", "device_channel": device, "screens_channel": screens])
                }
                routingButtons(target: "main", automatic: routing.outputMap == nil)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Routing")
                    Text(routeSummary(routing.outputRoutes(deviceChannels: deviceChannels), automatic: routing.outputMap == nil, name: "output"))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Main output")
        } footer: {
            Text("The sound system in the room. Choose a USB interface or Dante Virtual Soundcard to send Screens' channels to separate mixer channels.")
        }
    }

    private var defaultName: String? { devices.first { $0.id == defaultOutputUID }?.name }

    private var engineText: String {
        if let issue = engine.issue { return issue }
        guard engine.running else { return "Ready. Sound starts with the first thing that plays." }
        return "Playing on \(engine.deviceName), \(channelText(engine.deviceChannels))."
    }

    private func channelText(_ count: Int) -> String { count == 1 ? "1 channel" : "\(count) channels" }

    private func routingButtons(target: String, automatic: Bool) -> some View {
        HStack {
            Spacer()
            Button("Automatic") { run("set_audio_output_routing", ["target": target, "preset": "auto"]) }.disabled(automatic)
            Button("Clear") { run("set_audio_output_routing", ["target": target, "preset": "clear"]) }
        }
        .padding(.top, 4)
    }

    /// A line under Routing: Automatic, or which outputs play which Screens channels.
    private func routeSummary(_ routes: [Int], automatic: Bool, name: String) -> String {
        let used = routes.enumerated().filter { $0.element > 0 }
        if used.isEmpty { return "Nothing plays. Choose Automatic or pick channels." }
        let pairs = used.prefix(4).map { "\(ScreensChannelName.short($0.element, of: routing.channelCount)) to \(name) \($0.offset + 1)" }
        let more = used.count > 4 ? ", and \(used.count - 4) more" : ""
        return (automatic ? "Automatic: " : "") + pairs.joined(separator: ", ") + more
    }

    // MARK: Screens channels

    private var channelsSection: some View {
        Section {
            Picker(selection: Binding(get: { routing.channelCount }, set: { set(["channel_count": $0]) })) {
                ForEach(AudioRouting.channelChoices, id: \.self) { count in
                    Text(count == 2 ? "2 (stereo)" : "\(count)").tag(count)
                }
            } label: {
                Text("Channels")
                Text("Music, video sound and clips play on the first two. More channels let inputs keep separate mixer channels.")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 8)], alignment: .leading, spacing: 10) {
                ForEach(1...routing.channelCount, id: \.self) { channel in
                    ScreensChannelStrip(number: channel, count: routing.channelCount,
                                        muted: engine.muted.contains(channel), soloed: engine.soloed.contains(channel),
                                        tone: engine.testToneChannel == channel, run: run)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("Screens channels")
        } footer: {
            Text("M mutes a channel and S plays only soloed channels at the main output, to find which speaker is which. T plays a steady test tone. They switch off when you leave this page.")
        }
    }

    // MARK: Levels

    private var levelsSection: some View {
        Section {
            levelRow("Music", "music_level", routing.musicLevel, "Songs and playlists from the Controls drawer.")
            levelRow("Video sound", "video_level", routing.videoLevel, "Sound from videos on any display.")
            levelRow("Clips", "clip_level", routing.clipLevel, "Sounds played on the Audio layer.")
            Toggle(isOn: Binding(get: { routing.duckMusicForVideo }, set: { set(["duck_music_for_video": $0]) })) {
                Text("Lower the music while a video speaks")
                Text("Music comes back up when the video ends.")
            }
            LabeledContent {
                Button("Open Inputs Settings") { run("open_settings", ["page": SettingsPage.inputs.rawValue]) }
            } label: {
                Text("Cameras and mixers")
                Text("Each input has its own level and channels in Settings › Inputs.")
            }
        } header: {
            Text("Levels")
        }
    }

    private func levelRow(_ title: String, _ key: String, _ value: Double, _ detail: String) -> some View {
        LabeledContent {
            CommitSlider(value: value, range: 0...1, width: 170, format: SoundText.level) { set([key: $0]) }
        } label: {
            Text(title)
            Text(detail)
        }
    }

    // MARK: Listen

    private var listenSection: some View {
        Section {
            Picker(selection: Binding(get: { routing.listenDeviceUID }, set: { set(["listen_device_uid": $0]) })) {
                Text("Off").tag("")
                ForEach(outputs) { Text($0.name).tag($0.id) }
                if !routing.listenDeviceUID.isEmpty && !outputs.contains(where: { $0.id == routing.listenDeviceUID }) {
                    Text(routing.listenDeviceName + " (not connected)").tag(routing.listenDeviceUID)
                }
            } label: {
                Text("Headphones")
                Text("Hear what the room hears on another device, such as headphones at the desk.")
            }
            if !routing.listenDeviceUID.isEmpty {
                LabeledContent {
                    CommitSlider(value: routing.listenLevel, range: 0...1, width: 170, format: SoundText.level) { set(["listen_level": $0]) }
                } label: {
                    Text("Level")
                    Text("Only the headphones. The room stays as it is.")
                }
            }
        } header: {
            Text("Listen")
        }
    }

    // MARK: SDI and NDI

    private var broadcastSection: some View {
        Section {
            Toggle(isOn: Binding(get: { routing.broadcastAudio }, set: { set(["broadcast_audio": $0]) })) {
                Text("Send sound with the picture")
                Text("NDI outputs and Blackmagic SDI outputs carry the same sound as streams: Screens' own and every input that is on.")
            }
            if routing.broadcastAudio {
                LabeledContent {
                    CommitSlider(value: routing.broadcastLevel, range: 0...1, width: 170, format: SoundText.level) { set(["broadcast_level": $0]) }
                } label: {
                    Text("Level")
                    Text("For the stream or recording, apart from the room.")
                }
                LabeledContent {
                    CommitSlider(value: routing.broadcastDelayMS, range: AudioRouting.delayRange, step: 5, width: 170, format: SoundText.milliseconds) { set(["broadcast_delay_ms": $0]) }
                } label: {
                    Text("Delay")
                    Text("Hold the sound back to line it up with the picture downstream.")
                }
                DisclosureGroup(isExpanded: Binding(get: { choices.audioPage.broadcastRoutingOpen }, set: { run("set_audio_page", ["broadcast_routing_open": $0]) })) {
                    AudioRoutingGrid(routes: routing.broadcastRoutes, outputName: { "Channel \($0)" }, screensChannels: routing.channelCount) { device, screens in
                        run("set_audio_output_routing", ["target": "broadcast", "device_channel": device, "screens_channel": screens])
                    }
                    routingButtons(target: "broadcast", automatic: routing.broadcastMap == nil)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Routing")
                        Text(routeSummary(routing.broadcastRoutes, automatic: routing.broadcastMap == nil, name: "channel"))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("SDI and NDI")
        }
    }
}

/// A grid with a row for each output channel and a column for each Screens channel. Each output plays one Screens
/// channel: clicking a dot chooses it, and clicking the chosen dot silences that output.
private struct AudioRoutingGrid: View {
    let routes: [Int]
    let outputName: (Int) -> String
    let screensChannels: Int
    let choose: (Int, Int) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .center, horizontalSpacing: 4, verticalSpacing: 4) {
                GridRow {
                    Text("Plays").font(.caption).foregroundStyle(.secondary).gridColumnAlignment(.leading)
                    ForEach(1...max(1, screensChannels), id: \.self) { channel in
                        Text(ScreensChannelName.short(channel, of: screensChannels))
                            .font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
                            .frame(minWidth: 30)
                    }
                }
                ForEach(Array(routes.enumerated()), id: \.offset) { index, route in
                    GridRow {
                        Text(outputName(index + 1)).font(.callout.monospacedDigit()).frame(minWidth: 84, alignment: .leading)
                        ForEach(1...max(1, screensChannels), id: \.self) { channel in
                            Button { choose(index + 1, route == channel ? 0 : channel) } label: {
                                Circle()
                                    .fill(route == channel ? Color.accentColor : Color.primary.opacity(0.07))
                                    .overlay { Circle().strokeBorder(Color.primary.opacity(route == channel ? 0 : 0.18), lineWidth: 1) }
                                    .frame(width: 15, height: 15)
                                    .frame(minWidth: 30, minHeight: 22)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("\(outputName(index + 1)) plays \(ScreensChannelName.long(channel, of: screensChannels))")
                            .accessibilityLabel("\(outputName(index + 1)) plays \(ScreensChannelName.long(channel, of: screensChannels))")
                            .accessibilityAddTraits(route == channel ? .isSelected : [])
                        }
                    }
                }
            }
            .padding(.vertical, 6)
        }
    }
}

/// One Screens channel for checking the room: its meter, name, and the mute, solo and test tone switches.
private struct ScreensChannelStrip: View {
    let number: Int
    let count: Int
    let muted: Bool
    let soloed: Bool
    let tone: Bool
    let run: (String, JSONRecord) -> Void

    var body: some View {
        VStack(spacing: 6) {
            SoundMeter(read: { [number, muted] in muted ? .silent : ScreensAudio.shared.meter(number) }, vertical: true, thickness: 7).frame(height: 56)
            Text(ScreensChannelName.short(number, of: count)).font(.callout.weight(.medium).monospacedDigit())
            HStack(spacing: 3) {
                switchButton("M", help: "Mute", on: muted, tint: .orange) { run("set_audio_channel_monitor", ["channel": number, "mute": !muted]) }
                switchButton("S", help: "Solo", on: soloed, tint: .yellow) { run("set_audio_channel_monitor", ["channel": number, "solo": !soloed]) }
                switchButton("T", help: "Test tone", on: tone, tint: .accentColor) { run("set_audio_test_tone", ["channel": tone ? 0 : number]) }
            }
        }
        .frame(minWidth: 76)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ScreensChannelName.long(number, of: count))
    }

    private func switchButton(_ title: String, help: String, on: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.bold))
                .frame(width: 20, height: 18)
                .foregroundStyle(on ? (tint == .accentColor ? Color.white : Color.black) : Color.secondary)
                .background(on ? tint : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help + " " + ScreensChannelName.long(number, of: count))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
