import SwiftUI

/// Settings › Streaming: where a stream goes, then the display, picture and sound that streams and recordings use. It is
/// set once; the Live page starts and ends a stream. Every control runs set_broadcast_settings, a YouTube command or a
/// stream destination command.
struct StreamingSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var broadcast = BroadcastCoordinator.shared
    @ObservedObject private var account = YouTubeAccount.shared
    /// Redraws the microphone row when the operator answers macOS.
    @ObservedObject private var permissions = Permissions.shared

    private var settings: BroadcastSettings { broadcast.current }
    private var screensChannels: Int { store.showSetup.audio.channelCount }

    private func set(_ fields: JSONRecord) { run("set_broadcast_settings", fields) }
    private func choice<Value>(_ name: String, _ value: Value) -> Binding<Value> { Binding(get: { value }, set: { set([name: $0]) }) }

    var body: some View {
        Form {
            if broadcast.busy {
                Section { Label("A stream or recording is running. Only its sound level and delay can change.", systemImage: "info.circle").foregroundStyle(.secondary) }
            }
            destination.disabled(broadcast.busy)
            ExtraDestinationsSection(store: store)
            picture.disabled(broadcast.busy)
            sound
            Section {
                Toggle(isOn: choice("reconnect", settings.reconnect)) {
                    Text("Reconnect automatically")
                    Text("Keep trying when the internet drops, until you end the stream.")
                }
            }.disabled(broadcast.busy)
        }
        .formStyle(.grouped)
        .alert("Couldn't sign in", isPresented: Binding(get: { account.problem != nil }, set: { _ in })) {
            Button("OK") { run("dismiss_youtube_problem", [:]) }
        } message: {
            Text(account.problem ?? "")
        }
    }

    // MARK: Where it goes

    private var destination: some View {
        Section("Stream to") {
            Picker("Destination", selection: choice("destination", settings.destination.rawValue)) {
                ForEach(StreamService.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
            }
            switch settings.destination {
            case .youTube: youTube
            case .custom:
                FormTextField(title: "Server", prompt: "rtmps://", value: settings.server) { set(["server": $0]) }
                StreamKeyRow(saved: !broadcast.key.isEmpty) { set(["stream_key": $0]) }
            }
        }
    }

    @ViewBuilder private var youTube: some View {
        if account.signedIn, let channel = account.channel {
            LabeledContent {
                Button("Sign Out") { perform("sign_out_youtube") }
            } label: {
                Text(channel.title)
                Text("Screens stays signed in to this channel on this Mac. Start stream on the Live page asks for the title and the other details.")
            }
        } else {
            LabeledContent {
                if account.signingIn {
                    HStack {
                        ProgressView().controlSize(.small)
                        Button("Cancel") { run("cancel_youtube_sign_in", [:]) }
                    }
                } else {
                    Button("Sign In…") { perform("sign_in_youtube") }.disabled(!account.available)
                }
            } label: {
                Text(account.expired ? "Sign in again" : "YouTube channel")
                Text(!account.available ? "YouTube sign-in isn't set up in this copy of Screens yet. Choose Server and stream key for now."
                     : account.expired ? "Google ended the sign-in. Nothing else changes."
                     : account.signingIn ? "Finish signing in with the page in your browser."
                     : "Sign in once in your browser. Screens then makes the stream, sends it and shows the chat.")
            }
        }
    }

    private func perform(_ name: String) {
        Task { @MainActor in
            do { _ = try await store.performAsync(name) } catch { account.report(error) }
        }
    }

    // MARK: Picture and sound

    private var picture: some View {
        Section("Picture") {
            Picker("Display", selection: choice("output_id", settings.outputID)) {
                ForEach(store.ownOutputs) { Text($0.name).tag($0.id) }
            }
            Picker("Resolution", selection: choice("resolution", settings.resolution.rawValue)) {
                ForEach(FeedSize.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
            }
            Picker("Frame rate", selection: choice("fps", settings.fps)) {
                ForEach(BroadcastSettings.frameRates, id: \.self) { Text("\($0) fps").tag($0) }
            }
            LabeledContent {
                StepperField(value: Double(settings.kbps), range: 500...60000, step: 500, unit: "kb/s", width: 64) { set(["bitrate_kbps": Int($0)]) }
            } label: {
                Text("Bitrate")
                Text("Higher looks better and needs a faster upload. 6000 suits 1080p.")
            }
        }
    }

    private var sound: some View {
        Section {
            Picker(selection: choice("audio_source", settings.source.rawValue)) {
                ForEach(BroadcastAudioSource.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
            } label: {
                Text("Sound")
                Text(settings.source == .program ? "Everything Screens plays and every input that is on, in stereo. Add your mixer in Inputs."
                     : settings.source == .microphone ? "Only the sound input chosen in macOS." : "The stream and recording are silent.")
            }
            .disabled(broadcast.busy)
            if settings.source == .microphone && BroadcastMicrophone.access != .authorized {
                LabeledContent("Microphone access") {
                    if BroadcastMicrophone.access == .notDetermined { Button("Allow Microphone Access…") { run("request_permission", ["kind": "microphone"]) } }
                    else { Button("Open Privacy Settings") { run("open_privacy_settings", ["kind": "microphone"]) } }
                }
            }
            if settings.source != .none {
                LabeledContent {
                    CommitSlider(value: settings.audioLevel ?? 1, range: 0...1, width: 170, lowSymbol: "speaker.fill", highSymbol: "speaker.wave.3.fill",
                                 meter: meter, format: SoundText.level) { set(["audio_level": $0]) }
                } label: {
                    Text("Level")
                    Text("How loud the stream is, apart from the room.")
                }
                LabeledContent {
                    CommitSlider(value: settings.audioDelayMS ?? 0, range: StreamSound.delayRange, step: 5, width: 170, format: SoundText.milliseconds) { set(["audio_delay_ms": $0]) }
                } label: {
                    Text("Delay")
                    Text("Hold the sound back if it arrives before the picture.")
                }
                if settings.source == .program && screensChannels > 2 {
                    LabeledContent {
                        HStack {
                            channelPicker("Left", "audio_left_channel", settings.audioLeft ?? 1)
                            channelPicker("Right", "audio_right_channel", settings.audioRight ?? 2)
                        }
                    } label: {
                        Text("Channels")
                        Text("The Screens channels on the stream's left and right.")
                    }
                    .disabled(broadcast.busy)
                }
            }
        } header: {
            Text("Sound")
        }
    }

    /// The stream's own meter while it runs, and the mix it would send before it starts.
    private var meter: () -> MeterReading {
        let (left, right) = (settings.audioLeft ?? 1, settings.audioRight ?? 2)
        return {
            let coordinator = BroadcastCoordinator.shared
            if coordinator.busy { return coordinator.soundMeter(1).louder(coordinator.soundMeter(2)) }
            return ScreensAudio.shared.streamMeter(left).louder(ScreensAudio.shared.streamMeter(right))
        }
    }

    private func channelPicker(_ title: String, _ name: String, _ value: Int) -> some View {
        Picker(title, selection: choice(name, value)) {
            ForEach(1...screensChannels, id: \.self) { Text("\(title) \($0)").tag($0) }
            Text("None").tag(0)
        }.labelsHidden().fixedSize()
    }
}

/// A saved stream key. It is never shown again, only replaced, and typing one saves it on Return or leaving the field.
private struct StreamKeyRow: View {
    let saved: Bool
    let commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        SecureField(text: $text, prompt: Text(saved ? "Saved" : "Paste the key")) {
            Text("Stream key")
            Text(saved ? "Kept in this Mac's Keychain. Paste another to replace it." : "From the service you stream to. You only enter it once.")
        }
        .focused($focused)
        .onSubmit(save)
        .onChange(of: focused) { _, isFocused in if !isFocused { save() } }
    }

    private func save() {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        commit(text)
        text = ""
    }
}

/// Extra places the stream also goes to, whatever the main destination is.
struct ExtraDestinationsSection: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var extra = ExtraDestinations.shared
    @ObservedObject private var choices = ScreenChoices.shared
    private var name: String { choices.field("broadcast", "destination_name") }
    private var server: String { choices.field("broadcast", "destination_server") }
    /// The stream key is a secret, so it stays on screen only; add_stream_destination takes it directly.
    @State private var key = ""
    private var issue: String { choices.notice("broadcast") }

    private func type(_ field: String) -> Binding<String> {
        Binding(get: { choices.field("broadcast", field) }, set: { value in _ = try? store.perform("set_page_fields", ["page": "broadcast", "values": [field: value]]) })
    }

    var body: some View {
        Section {
            ForEach(extra.destinations) { destination in
                LabeledContent {
                    HStack {
                        Text(extra.status[destination.id] ?? "Off").font(.callout).foregroundStyle(.secondary)
                        Toggle("", isOn: Binding(get: { destination.enabled }, set: { value in
                            _ = try? store.perform("update_stream_destination", ["destination_id": destination.id, "enabled": value])
                        })).labelsHidden().toggleStyle(.switch).controlSize(.small)
                        Button { _ = try? store.perform("remove_stream_destination", ["destination_id": destination.id]) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).help("Remove \(destination.name)").accessibilityLabel("Remove \(destination.name)")
                    }
                } label: {
                    Text(destination.name)
                    Text(destination.server)
                }
            }
            HStack {
                TextField("", text: type("destination_name"), prompt: Text("Name")).labelsHidden().frame(width: 100)
                TextField("", text: type("destination_server"), prompt: Text("rtmps://server")).labelsHidden()
                SecureField("", text: $key, prompt: Text("Stream key")).labelsHidden().frame(width: 130)
                Button("Add") {
                    do {
                        try store.perform("add_stream_destination", ["name": name.isEmpty ? "Destination" : name, "server": server, "key": key])
                        try store.perform("set_page_fields", ["page": "broadcast", "values": ["destination_name": "", "destination_server": ""]])
                        key = ""; choices.report("broadcast", "")
                    } catch { choices.report("broadcast", error.localizedDescription) }
                }.disabled(server.isEmpty || key.isEmpty)
            }
            .textFieldStyle(.roundedBorder)
            if !issue.isEmpty { Text(issue).font(.callout).foregroundStyle(.red) }
        } header: {
            Text("Also stream to")
        } footer: {
            Text("Each one gets the same picture and sound, and reconnects on its own. Facebook and other services work here with their server and stream key.")
        }
    }
}
