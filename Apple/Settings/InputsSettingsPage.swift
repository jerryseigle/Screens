import SwiftUI

/// Settings › Inputs, laid out as ProPresenter's: Video Inputs and Audio Inputs tabs, a list of inputs with Add and
/// Remove under it, then the chosen input's picture and settings in plain rows, the input audio fade, and a row that
/// opens NDI Input Discovery. Every control runs a command from InputSetup, InputAudio, VideoInputs, LiveSources or
/// ScreenChoices.
struct InputsSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var choices = ScreenChoices.shared
    @ObservedObject private var cameras = VideoInputs.shared
    @ObservedObject private var sources = LiveSources.shared
    @ObservedObject private var audio = InputAudio.shared
    @State private var soundDevices: [AudioDevices.Device] = []

    private var setup: InputSetup { store.showSetup.inputs }
    private var page: ScreenChoices.InputsPage { choices.inputsPage }
    private var screensChannels: Int { store.showSetup.audio.channelCount }
    private var video: VideoInput? { setup.videoInputs.first { $0.id == page.videoInputID } ?? setup.videoInputs.first }
    private var audioInput: AudioInput? { setup.audioInputs.first { $0.id == page.audioInputID } ?? setup.audioInputs.first }

    /// The input whose Routing sheet is open, with its name and sound.
    private var routing: (id: String, name: String, sound: InputSound)? {
        guard let id = page.routingInputID else { return nil }
        if let input = setup.videoInputs.first(where: { $0.id == id }) { return (id, input.name, input.sound) }
        if let input = setup.audioInputs.first(where: { $0.id == id }) { return (id, input.name, input.sound) }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                DeskTab(title: "Video Inputs", active: page.tab == "video") { run("set_inputs_page", ["tab": "video"]) }
                DeskTab(title: "Audio Inputs", active: page.tab == "audio") { run("set_inputs_page", ["tab": "audio"]) }
            }
            .deskTabTrack()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Input tabs")
            .padding(.top, 12)
            Form {
                if page.tab == "audio" { audioTab } else { videoTab }
                Section {
                    LabeledContent("Input audio fade") {
                        CommitSlider(value: setup.fadeSeconds, range: 0...10, step: 0.1, width: 190,
                                     format: { $0 <= 0 ? "None" : String(format: "%.1f s", $0) }) { run("set_input_settings", ["fade_seconds": $0]) }
                    }
                }
                Section {
                    SettingsLinkRow(page: .ndiDiscovery, run: run)
                }
            }
            .formStyle(.grouped)
        }
        .labeledContentStyle(SettingsRowStyle())
        .sheet(isPresented: Binding(get: { routing != nil }, set: { if !$0 { run("set_inputs_page", ["routing_input_id": ""]) } })) {
            if let routing {
                InputRoutingSheet(inputID: routing.id, inputName: routing.name, sound: routing.sound, screensChannels: screensChannels, run: run)
            }
        }
        .onAppear {
            InputAudio.shared.watchMeters(true)
            cameras.refresh()
            soundDevices = AudioDevices.all()
        }
        .onDisappear { InputAudio.shared.watchMeters(false) }
        // NDI sources, windows and sound devices come and go, so the lists stay current while the page is open.
        .task {
            while !Task.isCancelled {
                await sources.refresh()
                let devices = AudioDevices.all()
                if devices != soundDevices { soundDevices = devices }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    // MARK: Video inputs

    @ViewBuilder private var videoTab: some View {
        Section {
            InputListBox(empty: "Add a camera, capture card, NDI source or window.", removeTitle: "Remove", canRemove: video != nil,
                         remove: { if let video { run("delete_video_input", ["video_input_id": video.id]) } }) {
                ForEach(setup.videoInputs) { input in
                    InputListRow(symbol: symbol(input.source.kind), name: input.name, selected: input.id == video?.id,
                                 status: videoStatus(input), statusIsLive: !(audio.showing[input.id] ?? []).isEmpty) {
                        run("set_inputs_page", ["video_input_id": input.id])
                    }
                }
            } add: {
                addVideoMenu
            }
        }
        if let video {
            Section {
                InputPreview(input: video, live: audio.showing[video.id] ?? [], preview: page.preview, run: run)
            }
            Section {
                FormTextField(title: "Name", prompt: "Input name", value: video.name) { updateVideo(video, ["name": $0]) }
                Picker("Device", selection: Binding(get: { video.sourceID }, set: { updateVideo(video, ["source_id": $0]) })) {
                    ForEach(cameras.devices) { Label($0.name, systemImage: $0.symbol).tag($0.id) }
                    ForEach(sources.ndiSources, id: \.self) { Label($0, systemImage: "antenna.radiowaves.left.and.right").tag("ndi:" + $0) }
                    ForEach(sources.windows) { Label($0.app + " – " + $0.title, systemImage: "macwindow").tag("window:" + $0.id) }
                    if !knownSource(video.sourceID) {
                        Label("Not connected – " + video.sourceName, systemImage: symbol(video.source.kind)).tag(video.sourceID)
                    }
                }
                Toggle("Flip horizontally", isOn: Binding(get: { video.mirrored }, set: { updateVideo(video, ["mirrored": $0]) }))
                Toggle("Fit inside the screen", isOn: Binding(get: { video.fit }, set: { updateVideo(video, ["fit": $0]) }))
            }
            .id(video.id)
            Section {
                InputSoundRows(inputID: video.id, sound: video.sound, devices: soundDevices, screensChannels: screensChannels, run: run) { updateVideo(video, $0) }
            }
            .id(video.id + "-sound")
        }
    }

    private func updateVideo(_ input: VideoInput, _ fields: JSONRecord) {
        run("update_video_input", fields.merging(["video_input_id": input.id]) { $1 })
    }

    private func videoStatus(_ input: VideoInput) -> String? {
        if let screens = audio.showing[input.id], !screens.isEmpty { return "Live on " + screens.joined(separator: ", ") }
        return sources.isConnected(input.source.fillID) ? nil : "Not connected"
    }

    private func knownSource(_ id: String) -> Bool {
        cameras.devices.contains { $0.id == id } || sources.ndiSources.contains { "ndi:" + $0 == id } || sources.windows.contains { "window:" + $0.id == id }
    }

    private func symbol(_ kind: LiveSourceRef.Kind) -> String {
        switch kind {
        case .camera: "video.fill"
        case .ndi: "antenna.radiowaves.left.and.right"
        case .window: "macwindow"
        }
    }

    private var addVideoMenu: some View {
        Menu {
            Section("Cameras and capture cards") {
                if cameras.devices.isEmpty { Text("None connected") }
                ForEach(cameras.devices) { device in
                    Button { addVideo(device.id, device.name) } label: { MenuPictureLabel(device.name, systemImage: device.symbol) }
                }
            }
            Section("NDI") {
                if !NDIRuntime.shared.available { Text("Install NDI Tools to use NDI sources") }
                else if sources.ndiSources.isEmpty { Text("None found") }
                ForEach(sources.ndiSources, id: \.self) { name in
                    Button { addVideo("ndi:" + name, name) } label: { MenuPictureLabel(name, systemImage: "antenna.radiowaves.left.and.right") }
                }
            }
            Section("Windows") {
                if sources.screenAccess != "granted" {
                    Button("Allow Screen Recording…") { run("request_screen_recording_access", [:]) }
                }
                ForEach(sources.windows) { window in
                    Button { addVideo("window:" + window.id, window.app) } label: { MenuPictureLabel(window.app + " – " + window.title, systemImage: "macwindow") }
                }
            }
        } label: {
            Label("Add", systemImage: "plus")
        }
    }

    private func addVideo(_ sourceID: String, _ name: String) {
        let taken = Set(setup.videoInputs.map(\.name))
        run("create_video_input", ["source_id": sourceID, "name": taken.contains(name) ? "" : name])
        if let added = store.showSetup.inputs.videoInputs.last { run("set_inputs_page", ["video_input_id": added.id]) }
    }

    // MARK: Audio inputs

    @ViewBuilder private var audioTab: some View {
        Section {
            InputListBox(empty: "Add a mixer, audio interface or other sound device.", removeTitle: "Remove", canRemove: audioInput != nil,
                         remove: { if let audioInput { run("delete_audio_input", ["audio_input_id": audioInput.id]) } }) {
                ForEach(setup.audioInputs) { input in
                    InputListRow(symbol: "waveform", name: input.name, selected: input.id == audioInput?.id,
                                 status: audio.states[input.id]?.on == true ? "On" : input.mode.title,
                                 statusIsLive: audio.states[input.id]?.on == true) {
                        run("set_inputs_page", ["audio_input_id": input.id])
                    }
                }
            } add: {
                addAudioMenu
            }
        }
        if let input = audioInput {
            Section {
                FormTextField(title: "Name", prompt: "Input name", value: input.name) { updateAudio(input, ["name": $0]) }
                LabeledContent {
                    Picker("Mode", selection: Binding(get: { input.mode.rawValue }, set: { updateAudio(input, ["mode": $0]) })) {
                        ForEach(AudioInput.Mode.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                } label: {
                    Text("Mode")
                    Text(input.mode.detail)
                }
                if input.mode == .autoOn { linkedCameras(input) }
            }
            .id(input.id)
            Section {
                InputSoundRows(inputID: input.id, sound: input.sound, devices: soundDevices, screensChannels: screensChannels, run: run) { updateAudio(input, $0) }
            }
            .id(input.id + "-sound")
        }
    }

    private func updateAudio(_ input: AudioInput, _ fields: JSONRecord) {
        run("update_audio_input", fields.merging(["audio_input_id": input.id]) { $1 })
    }

    @ViewBuilder private func linkedCameras(_ input: AudioInput) -> some View {
        LabeledContent {
            if setup.videoInputs.isEmpty {
                Button("Add a Video Input") { run("set_inputs_page", ["tab": "video"]) }
            } else {
                Menu(linkedTitle(input)) {
                    ForEach(setup.videoInputs) { camera in
                        Toggle(camera.name, isOn: Binding(get: { input.linkedVideoInputIDs.contains(camera.id) }, set: { on in
                            let next = on ? input.linkedVideoInputIDs + [camera.id] : input.linkedVideoInputIDs.filter { $0 != camera.id }
                            updateAudio(input, ["linked_video_input_ids": next])
                        }))
                    }
                }
                .fixedSize()
            }
        } label: {
            Text("Linked video inputs")
            Text("It plays while any of these is on an audience screen.")
        }
    }

    private func linkedTitle(_ input: AudioInput) -> String {
        let names = setup.videoInputs.filter { input.linkedVideoInputIDs.contains($0.id) }.map(\.name)
        return names.isEmpty ? "Choose…" : names.count <= 2 ? names.joined(separator: ", ") : "\(names.count) inputs"
    }

    private var addAudioMenu: some View {
        Menu {
            let devices = soundDevices.filter { $0.inputChannels > 0 }
            if devices.isEmpty { Text("No sound devices with inputs") }
            ForEach(devices) { device in
                Button { addAudio(device) } label: { MenuPictureLabel(device.name, systemImage: "waveform") }
            }
        } label: {
            Label("Add", systemImage: "plus")
        }
    }

    private func addAudio(_ device: AudioDevices.Device) {
        let taken = Set(setup.audioInputs.map(\.name))
        run("create_audio_input", ["name": taken.contains(device.name) ? "" : device.name, "audio_device_uid": device.id])
        if let added = store.showSetup.inputs.audioInputs.last { run("set_inputs_page", ["audio_input_id": added.id]) }
    }
}

/// The list of inputs at the top of each tab, in a well, with Add and Remove under it as in a System Settings list.
private struct InputListBox<Rows: View, Add: View>: View {
    let empty: String
    let removeTitle: String
    let canRemove: Bool
    let remove: () -> Void
    @ViewBuilder let rows: Rows
    @ViewBuilder let add: Add

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 2) {
                    rows
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 104, maxHeight: 168)
            .overlay {
                if !canRemove {
                    Text(empty).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                }
            }
            .background(Color.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            HStack(spacing: 14) {
                add
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.visible)
                    .fixedSize()
                Button(action: remove) { Label(removeTitle, systemImage: "minus") }
                    .buttonStyle(.borderless)
                    .disabled(!canRemove)
                Spacer()
            }
            .labelStyle(.titleAndIcon)
            .font(.callout)
            .padding(.top, 8)
        }
    }
}

/// One input in the list: its kind, its name and, on the right, whether it is live, on or not connected.
private struct InputListRow: View {
    let symbol: String
    let name: String
    let selected: Bool
    let status: String?
    let statusIsLive: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 20).foregroundStyle(selected ? .primary : .secondary)
                Text(name).lineLimit(1)
                Spacer(minLength: 8)
                if let status {
                    HStack(spacing: 5) {
                        if statusIsLive { Circle().fill(Color.red).frame(width: 7, height: 7) }
                        Text(status).lineLimit(1)
                    }
                    .font(.callout)
                    .foregroundStyle(statusIsLive ? Color.primary : Color.secondary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(selected ? Color.primary.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(status ?? "")
    }
}

/// The chosen video input's picture, large and centered as ProPresenter shows it, with Preview and its size under it.
/// It is ringed in red while the input is on an audience screen. A picture shows only once macOS allows it.
private struct InputPreview: View {
    let input: VideoInput
    let live: [String]
    let preview: Bool
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var cameras = VideoInputs.shared
    @ObservedObject private var sources = LiveSources.shared

    private var isLive: Bool { !live.isEmpty }

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Color.black
                picture
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .frame(maxWidth: 440)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isLive ? Color.red : Color.primary.opacity(0.1), lineWidth: isLive ? 2 : 1)
            }
            .overlay(alignment: .topLeading) {
                if isLive {
                    Text("LIVE · " + live.joined(separator: ", "))
                        .font(.caption2.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.red, in: Capsule())
                        .padding(8)
                }
            }
            HStack {
                Button { run("set_inputs_page", ["preview": !preview]) } label: {
                    Label("Preview", systemImage: preview ? "eye.fill" : "eye.slash")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(preview ? Color.accentColor : Color.secondary)
                .help(preview ? "Hide the picture" : "Show the picture")
                Spacer()
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(detail).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 440)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    @ViewBuilder private var picture: some View {
        switch blocked {
        case .none:
            if preview {
                LiveSourcePicture(source: input.source)
            } else {
                message("Preview is off", symbol: "eye.slash")
            }
        case .camera(let access):
            VStack(spacing: 10) {
                message("Screens needs camera access to show this input.", symbol: "video.slash")
                if access == "not_determined" {
                    Button("Allow Camera Access…") { run("request_video_input_access", [:]) }
                } else {
                    Button("Open Privacy Settings") { run("open_privacy_settings", ["kind": "camera"]) }
                }
            }
        case .screen:
            VStack(spacing: 10) {
                message("Screens needs screen recording access to show another app's window.", symbol: "macwindow")
                Button("Allow Screen Recording…") { run("request_screen_recording_access", [:]) }
            }
        case .ndi:
            message("Install the free NDI Tools from ndi.video to see NDI sources.", symbol: "antenna.radiowaves.left.and.right")
        }
    }

    private func message(_ text: String, symbol: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 24, weight: .light))
            Text(text).font(.callout).multilineTextAlignment(.center)
        }
        .foregroundStyle(.white.opacity(0.6))
        .padding(.horizontal, 24)
    }

    private enum Blocked { case none, camera(String), screen, ndi }

    /// What macOS still has to allow before the picture can show, so the page never sets off a prompt by itself.
    private var blocked: Blocked {
        switch input.source.kind {
        case .camera: cameras.access == "authorized" ? .none : .camera(cameras.access)
        case .window: sources.screenAccess == "granted" ? .none : .screen
        case .ndi: NDIRuntime.shared.available ? .none : .ndi
        }
    }

    /// The picture's size while it shows, otherwise whether the source is connected.
    private var detail: String {
        guard sources.isConnected(input.source.fillID) else { return "Not connected" }
        if preview, case .none = blocked,
           let frame = input.source.kind == .camera ? cameras.frame(for: input.source.id) : sources.frame(for: input.source.fillID) {
            return "\(frame.width) × \(frame.height)"
        }
        return "Connected"
    }
}

/// Settings › Inputs › NDI Input Discovery, opened from its row at the foot of Inputs: where Screens looks for NDI
/// sources. Every control runs set_input_settings.
struct NDIDiscoverySettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void

    private var ndi: NDIDiscovery { store.showSetup.inputs.ndi }

    var body: some View {
        Form {
            Section {
                Toggle("Show sources running on this Mac", isOn: Binding(get: { ndi.showLocalSources }, set: { run("set_input_settings", ["ndi_local_sources": $0]) }))
                FormTextField(title: "Receive groups", prompt: "Public", value: ndi.groups) { run("set_input_settings", ["ndi_groups": $0]) }
                FormTextField(title: "Additional search addresses", prompt: "0.0.0.0", value: ndi.extraIPs) { run("set_input_settings", ["ndi_extra_ips": $0]) }
            } footer: {
                Text(NDIRuntime.shared.available
                     ? "Screens finds NDI sources on your network by itself. Add groups or the addresses of computers on other networks, separated by commas."
                     : "Install the free NDI Tools from ndi.video to use NDI sources.")
            }
        }
        .formStyle(.grouped)
    }
}
