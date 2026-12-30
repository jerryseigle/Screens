import SwiftUI

/// Settings › Director: turning it on, Premium, how far it goes, the microphones it hears and hand signs. The engines behind it
/// and what playback apps send have pages of their own.
struct DirectorDesk: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var director = Director.shared
    @ObservedObject private var mind = DirectorMind.shared
    @ObservedObject private var ai = AskAI.shared
    @ObservedObject private var signIn = ChatGPTSignIn.shared
    @ObservedObject private var log = DirectorLog.shared
    @ObservedObject private var engines = SpeechEngines.shared
    @ObservedObject private var premium = DirectorPremium.shared
    @ObservedObject private var account = CloudAccount.shared
    @ObservedObject private var meters = DirectorInput.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var choices = ScreenChoices.shared
    let run: DeskRun
    let done: () -> Void

    private var band: BandSyncSetup { store.showSetup.band }
    private var direct: DirectorSetup { store.showSetup.director }
    private var inputs: [AudioDevices.Device] { AudioDevices.all().filter { $0.inputChannels > 0 } }
    private var videoInputs: [VideoInput] { store.showSetup.inputs.videoInputs }
    private func change(_ fields: JSONRecord) { run("set_director", fields) }

    var body: some View {
        ShowPage(title: "Director", symbol: "waveform.and.mic", detail: "Listens to the service and runs the slides", done: done) {
            DirectorComputerPicker(run: run)
            if let other = DirectorComputerPicker.chosen {
                OtherComputerDirector(store: store, computer: other, run: run)
            } else {
                directing
                voiceFollow
                handSigns
                SettingsLinkRow(page: .playbackTiming, run: run).deskCard()
            }
        }
    }

    // MARK: Directing

    private var directing: some View {
        DeskSection(title: "Director") {
            VStack(alignment: .leading, spacing: 4) {
                SettingRow(title: "Director", detail: "While it is on, it listens and changes the slides. A click or key of yours always wins.") {
                    Toggle("", isOn: Binding(get: { direct.enabled }, set: { change(["enabled": $0]) })).labelsHidden()
                }
                if engines.isGettingReady || engines.problem != nil {
                    SettingRow(title: engines.isGettingReady ? "Getting ready" : "Needs attention", detail: engines.gettingReady) { SpeechEngineProgress(run: run) }
                }
                SettingRow(title: "Premium", detail: premium.summary) {
                    HStack(spacing: 10) {
                        premiumButton
                        Toggle("", isOn: Binding(get: { direct.premium }, set: { run("set_director_premium", ["on": $0]) })).labelsHidden().accessibilityLabel("Premium")
                    }
                }
                // Premium is both engines, so there is nothing to choose while it is on.
                if direct.premium {
                    SettingRow(title: "What is sent", detail: "While Director listens, the sound of your microphones and the words of the service go over the internet. Images and videos never do.") { EmptyView() }
                } else {
                    SettingsLinkRow(page: .aiEngine, value: mind.summary, run: run).padding(.vertical, 4)
                    SettingsLinkRow(page: .soundEngine, value: engines.choice.title, run: run).padding(.vertical, 4)
                }
                SettingRow(title: "Follow", detail: direct.scope.detail) {
                    Picker("", selection: Binding(get: { direct.scope }, set: { change(["follows": $0.rawValue]) })) {
                        ForEach(DirectorScope.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.choiceWidth(180)
                }
                SettingRow(title: "When it isn't sure", detail: "It suggests a slide and waits this many seconds for you. Then it shows the slide if it probably fits, or drops it.") {
                    NumberField(value: direct.waitSeconds, width: 44) { change(["wait_seconds": max(2, min(30, $0))]) }
                }
                if AboutScreens.isForTesting {
                    SettingRow(title: "Keep a log", detail: "Writes down the words it hears and what it does, on this \(SystemWords.device) only, to find out why it got something wrong.") {
                        HStack {
                            if log.hasFiles { Button("Show in \(FilesApp.name)") { run("show_director_logs", [:]) }.buttonStyle(DeskControl()) }
                            Toggle("", isOn: Binding(get: { direct.keepsLog }, set: { change(["keep_log": $0]) })).labelsHidden()
                        }
                    }
                }
                if let problem = director.problem { SettingRow(title: "Needs attention", detail: problem) { EmptyView() } }
            }.deskCard()
        }
        .task {
            // Buying it happens in the browser, so the page keeps up by itself.
            while !Task.isCancelled { await premium.load(); try? await Task.sleep(for: .seconds(10)) }
        }
    }

    /// What there is to do about its plan: signing in, buying it, adding hours or a new card.
    @ViewBuilder private var premiumButton: some View {
        if !account.isSignedIn { Button("Sign In…") { run("sign_in_to_cloud", [:]) }.buttonStyle(DeskControl()) }
        else if account.isOwner, let info = premium.info, let title = info.runsLow ? "Add \(info.extraText)…" : info.active || !info.onSale ? nil : info.isLate ? "Update Card…" : "Add for \(info.priceText)…" {
            Button(title) { run("open_cloud_website", ["page": "billing"]) }.buttonStyle(DeskControl())
        }
    }

    // MARK: Voice Follow

    private var voiceFollow: some View {
        DeskSection(title: "Voice Follow", detail: "Check the microphones Director should hear, and choose what each one is for.") {
            VStack(alignment: .leading, spacing: 4) {
                SettingRow(title: "Input") {
                    Picker("", selection: Binding(get: { band.vocalDeviceUID }, set: { run("set_band_sync", ["vocal_device_uid": $0]) })) {
                        Text("\(SystemWords.device)'s default input").tag("")
                        ForEach(inputs) { Text($0.name).tag($0.id) }
                    }.choiceWidth(240)
                }
                VStack(spacing: 0) {
                    ForEach(1...max(1, meters.channels, band.followedChannels.max() ?? 1), id: \.self) { number in
                        if number > 1 { Divider() }
                        channel(number)
                    }
                }
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.08)) }
                if band.heardChannels.isEmpty { SettingRow(title: band.followedChannels.isEmpty ? "No channel is checked" : "Only control room channels are checked", detail: "Director can't hear anyone until you check a singer's or a speaker's.") { EmptyView() } }
                Text("The background singers come first whenever they sing, and then the leading microphones. A control room microphone does nothing yet.")
                    .font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
                DirectorPermissionRows(run: run)
            }.deskCard()
        }
        .onAppear { meters.show(band.vocalDeviceUID) }
        .onDisappear { meters.show(nil) }
        .onChange(of: band.vocalDeviceUID) { _, uid in meters.show(uid) }
        .onChange(of: permissions.status(.microphone)) { meters.show(band.vocalDeviceUID) }
    }

    private func channel(_ number: Int) -> some View {
        let on = band.followedChannels.contains(number)
        let reading: () -> MeterReading = { DirectorInput.shared.reading(number) }
        return HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { on }, set: { run("set_band_sync", ["vocal_channels": $0 ? band.followedChannels + [number] : band.followedChannels.filter { $0 != number }]) })) {
                Text("Channel \(number)").monospacedDigit()
            }
            .checkboxToggle().frame(width: 96, alignment: .leading)
            SoundMeter(read: reading, thickness: 5)
            PeakReadout(read: reading).font(.caption.monospacedDigit()).frame(width: 30, alignment: .trailing)
            if on {
                MicrophoneRolePicker(role: band.role(of: number)) { run("set_band_sync", MicrophoneRolePicker.fields(number, $0, background: band.channels(for: .background), control: band.channels(for: .control))) }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7).opacity(on ? 1 : 0.55)
    }

    // MARK: Hand signs

    private var handSigns: some View {
        DeskSection(title: "Hand signs", detail: "While a song is up, circling a hand repeats the section, and tapping the top of the head goes back to the section's first slide.") {
            VStack(alignment: .leading, spacing: 4) {
                SettingRow(title: "Hand signs", detail: "Finds the person by itself. Pictures are read on this \(SystemWords.device) and never saved or sent.") {
                    Toggle("", isOn: Binding(get: { direct.handSigns }, set: { change(["hand_signs": $0]) })).labelsHidden()
                }
                if direct.handSigns {
                    SettingRow(title: "Camera", detail: videoInputs.isEmpty ? "Add a camera in Settings \u{203A} Inputs first." : nil) {
                        Picker("", selection: Binding(get: { direct.handSignsInput }, set: { change(["hand_signs_input": $0]) })) {
                            Text("Choose…").tag("")
                            ForEach(videoInputs) { Text($0.name).tag($0.id) }
                        }.choiceWidth(200)
                    }
                    if let input = videoInputs.first(where: { $0.id == direct.handSignsInput }) { HandSignsPicture(input: input, setup: direct, change: change) }
                }
            }.deskCard()
        }
    }

    /// Runs a job on a recording and says on the page how it went, for the file chooser.
    static func work(_ name: String, _ args: JSONRecord, in store: StudioStore) async throws {
        let choices = ScreenChoices.shared
        choices.report("band", "Listening to the recording…")
        do {
            let result = try await store.performAsync(name, args)
            choices.report("band", name == "time_song_from_audio" ? "Timed \(result["timed"] ?? 0) slides." : "Made \(result["slides"] ?? 0) slides. Read the words through.")
        } catch {
            choices.report("band", error.localizedDescription)
            throw error
        }
    }
}

/// What a microphone is for, beside its channel.
struct MicrophoneRolePicker: View {
    let role: MicrophoneRole
    let set: (MicrophoneRole) -> Void

    var body: some View {
        Picker("What this microphone is for", selection: Binding(get: { role }, set: set)) {
            ForEach(MicrophoneRole.allCases) { Text($0.title).tag($0) }
        }.labelsHidden().choiceWidth(190)
    }

    /// The two lists set_band_sync takes, with one channel's changed.
    static func fields(_ channel: Int, _ role: MicrophoneRole, background: [Int], control: [Int]) -> JSONRecord {
        ["background_channels": background.filter { $0 != channel } + (role == .background ? [channel] : []), "control_channels": control.filter { $0 != channel } + (role == .control ? [channel] : [])]
    }
}

/// What Director needs macOS to allow before it can hear, shown only while something is missing.
struct DirectorPermissionRows: View {
    let run: DeskRun
    @ObservedObject private var permissions = Permissions.shared

    var body: some View {
        ForEach([SystemPermission.microphone, .speechRecognition].filter { permissions.status($0) != .authorized }) { permission in
            SettingRow(title: permission.title, detail: permission == .microphone ? "\(SystemWords.system) calls every sound input a microphone." : "Runs on this \(SystemWords.device).") {
                Button(permissions.status(permission) == .notDetermined ? "Allow…" : "Open Privacy Settings") { run("request_permission", ["kind": permission.rawValue]) }
                    .buttonStyle(DeskControl()).disabled(permissions.asking != nil)
            }
        }
    }
}

/// The camera's picture on the Director page. A ring marks the person being watched, and a click chooses someone else.
private struct HandSignsPicture: View {
    let input: VideoInput
    let setup: DirectorSetup
    let change: (JSONRecord) -> Void
    @ObservedObject private var signs = HandSigns.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { area in
                LiveSourcePicture(source: input.source, scaling: .stretch)
                    .overlay {
                        if let at = signs.seen ?? setup.personX.flatMap({ x in setup.personY.map { CGPoint(x: x, y: $0) } }) {
                            Circle().strokeBorder(signs.seen == nil ? Desk.secondary : Desk.next, lineWidth: 2).frame(width: 44, height: 44)
                                .position(x: at.x * area.size.width, y: at.y * area.size.height)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { place in change(["person_x": min(1, max(0, place.x / area.size.width)), "person_y": min(1, max(0, place.y / area.size.height))]) }
            }
            .aspectRatio(16 / 9, contentMode: .fit).frame(maxWidth: 420).clipShape(Desk.slideShape)
            .accessibilityLabel("Camera picture").accessibilityHint("Click the person to watch")
            HStack {
                Text((signs.seen == nil ? "Looking for someone." : "Watching this person. Click someone else to change.") + (signs.lastSign.map { " Last sign: " + ($0.sign == .circle ? "circling hand." : "tapping the head.") } ?? ""))
                if setup.personX != nil { Button("Find by itself") { change(["find_person": true]) }.linkButton() }
            }
                .font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary)
        }
        .padding(.vertical, 6)
        .onAppear { signs.isShown = true }
        .onDisappear { signs.isShown = false }
    }
}
