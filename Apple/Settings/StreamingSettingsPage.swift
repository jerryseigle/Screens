import SwiftUI

/// Settings › Streaming: where streams go, the details they start with, then the display, picture and sound that streams and recordings use. It is
/// set once; the Live page starts and ends a stream. Every control runs set_broadcast_settings, a YouTube or
/// Twitch command or a stream destination command.
struct StreamingSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var broadcast = BroadcastCoordinator.shared
    @ObservedObject private var account = YouTubeAccount.shared
    @ObservedObject private var twitch = TwitchAccount.shared
    @ObservedObject private var destinations = StreamDestinations.shared
    @ObservedObject private var youTube = YouTubeLive.shared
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
            StreamDestinationsSection(store: store, run: run)
            if destinations.all.contains(where: \.signedIn) { usual }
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
        .alert("Couldn't sign in", isPresented: Binding(get: { twitch.problem != nil }, set: { _ in })) {
            Button("OK") { run("dismiss_twitch_problem", [:]) }
        } message: {
            Text(twitch.problem ?? "")
        }
    }

    // MARK: What viewers see

    /// The title and details every stream starts from, and whether Start stream shows them first.
    @ViewBuilder private var usual: some View {
        Section {
            Toggle(isOn: choice("ask_details", settings.asksForDetails)) {
                Text("Show the details before each stream")
                Text(settings.asksForDetails ? "Start stream opens a sheet with everything below filled in." : "Start stream goes live at once with everything below.")
            }
        } header: {
            Text("Usual details")
        } footer: {
            Text("Every stream starts with these. A title changed for one service goes back to this one afterward.").foregroundStyle(.secondary)
        }
        StreamDetailFields(details: youTube.usual, set: { run("set_usual_stream_details", $0) }, choosePicture: { run("open_file_chooser", ["purpose": "usual_stream_picture"]) },
                           youTube: destinations.signedIn(.youTube) != nil)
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
