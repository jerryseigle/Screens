import SwiftUI

/// Whose Director the page sets up, shown once another computer is signed in to the organization.
struct DirectorComputerPicker: View {
    let run: DeskRun
    @ObservedObject private var screens = KnownScreens.shared
    @ObservedObject private var choices = ScreenChoices.shared
    @ObservedObject private var workspaces = Workspaces.shared

    private static var others: [ComputerSetups.Computer] {
        Workspaces.shared.open.isCloud ? ComputerSetups.known.filter { $0.id != ComputerSetups.thisComputer } : []
    }
    /// The other computer chosen, or nil for this one.
    static var chosen: ComputerSetups.Computer? { others.first { $0.id == ScreenChoices.shared.field("director", "computer") } }

    var body: some View {
        if !Self.others.isEmpty {
            SettingRow(title: "Computer", detail: "Set up Director here, or on another computer in this workspace, even while it is off.") {
                Picker("", selection: Binding(get: { Self.chosen?.id ?? "" }, set: { run("set_page_fields", ["page": "director", "values": ["computer": $0]]) })) {
                    Text("This \(SystemWords.device)").tag("")
                    ForEach(Self.others, id: \.id) { Text($0.name).tag($0.id) }
                }.labelsHidden().choiceWidth(220)
            }.deskCard()
        }
    }
}

/// Director's settings on another computer. Every control runs set_up_computer, as a chatbot does.
struct OtherComputerDirector: View {
    @ObservedObject var store: StudioStore
    let computer: ComputerSetups.Computer
    let run: DeskRun

    /// Its settings as get_computer_setups gives them, with what is waiting for it counted in.
    private var setup: JSONRecord { (try? ComputerSetups.record(computer.id, in: store.showSetup, whole: true)) ?? [:] }
    private func change(_ command: String, _ fields: JSONRecord) {
        run("set_up_computer", ["computer_id": computer.id, "command": command, "arguments": fields])
    }

    var body: some View {
        let setup = setup, director = setup["director"] as? JSONRecord ?? [:]
        let vocal = (setup["band"] as? JSONRecord)?["vocal"] as? JSONRecord ?? [:]
        let inputs = (setup["audio_devices"] as? [JSONRecord] ?? []).filter { ($0["input_channels"] as? NSNumber)?.intValue ?? 0 > 0 }
        let cameras = setup["video_inputs"] as? [JSONRecord] ?? []
        let reported = setup["reported"] as? Bool == true
        DeskSection(title: "Director on \(computer.name)", detail: reported ? "Changes reach it by themselves when it is on with this workspace open."
                    : "It hasn't opened this workspace in this version of Screens yet. What you choose here is waiting for it.") {
            VStack(alignment: .leading, spacing: 4) {
                SettingRow(title: "Director", detail: "While it is on, it listens there and changes the slides.") {
                    Toggle("", isOn: Binding(get: { director["enabled"] as? Bool ?? false }, set: { change("set_director", ["enabled": $0]) })).labelsHidden()
                }
                let premium = director["premium"] as? Bool ?? false
                SettingRow(title: "Premium", detail: "The most accurate sound and the best AI, with nothing to set up there. It uses your organization's hours, and sends the sound and the words over the internet.") {
                    Toggle("", isOn: Binding(get: { premium }, set: { run("set_director_premium", ["on": $0, "computer_id": computer.id]) })).labelsHidden().accessibilityLabel("Premium")
                }
                if !premium {
                    choice("AI", director["ai"] as? String ?? "automatic", DirectorSetup.ais.map { ($0, AskAIService(rawValue: $0)?.title ?? "Automatic") },
                           detail: "Any but Automatic, Apple Intelligence and a model on the network needs its sign-in or key on that computer.") { change("set_director", ["ai": $0]) }
                    choice("Sound Engine", Self.engine(director["sound_engine"] as? String), SpeechEngineChoice.allCases.map { ($0.rawValue, $0.title) }, detail: "A Mac without an M processor uses Apple in place of NVIDIA.") { change("set_director", ["sound_engine": $0]) }
                }
                choice("Follow", director["follows"] as? String ?? "item", DirectorScope.allCases.map { ($0.rawValue, $0.title) }) { change("set_director", ["follows": $0]) }
                SettingRow(title: "When it isn't sure", detail: "Seconds a suggested slide waits for someone there.") {
                    NumberField(value: (director["wait_seconds"] as? NSNumber)?.doubleValue ?? 6, width: 44) { change("set_director", ["wait_seconds": max(2, min(30, $0))]) }
                }
                if AboutScreens.isForTesting {
                    SettingRow(title: "Keep a log", detail: "Writes down the words it hears and what it does, in a file on that computer only.") {
                        Toggle("", isOn: Binding(get: { director["keep_log"] as? Bool ?? false }, set: { change("set_director", ["keep_log": $0]) })).labelsHidden()
                    }
                }
            }.deskCard()
        }
        DeskSection(title: "Voice Follow", detail: "The microphones Director hears there.") {
            VStack(alignment: .leading, spacing: 4) {
                let uid = vocal["device_uid"] as? String ?? ""
                choice("Input", uid, [("", "Its default input")] + inputs.map { ($0["uid"] as? String ?? "", $0["name"] as? String ?? "") }
                       + (uid.isEmpty || inputs.contains { $0["uid"] as? String == uid } ? [] : [(uid, "Not connected")]),
                       detail: reported ? nil : "Its microphones are listed once it has opened this workspace.") { change("set_band_sync", ["vocal_device_uid": $0]) }
                let followed = (vocal["channels"] as? [NSNumber] ?? []).map(\.intValue)
                let count = (inputs.first { $0["uid"] as? String == uid }?["input_channels"] as? NSNumber)?.intValue ?? 8
                let background = (vocal["background_channels"] as? [NSNumber] ?? []).map(\.intValue), control = (vocal["control_channels"] as? [NSNumber] ?? []).map(\.intValue)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(1...max(1, count, followed.max() ?? 1), id: \.self) { number in
                        HStack(spacing: 8) {
                            Toggle("Channel \(number)", isOn: Binding(get: { followed.contains(number) }, set: { on in
                                change("set_band_sync", ["vocal_channels": on ? followed + [number] : followed.filter { $0 != number }])
                            })).checkboxToggle().frame(width: 96, alignment: .leading)
                            if followed.contains(number) {
                                MicrophoneRolePicker(role: control.contains(number) ? .control : background.contains(number) ? .background : .lead) {
                                    change("set_band_sync", MicrophoneRolePicker.fields(number, $0, background: background, control: control))
                                }
                            }
                        }
                    }
                }.padding(.vertical, 4)
            }.deskCard()
        }
        DeskSection(title: "Hand signs", detail: "Circling a hand repeats the section, and tapping the top of the head goes back to its first slide.") {
            VStack(alignment: .leading, spacing: 4) {
                SettingRow(title: "Hand signs") {
                    Toggle("", isOn: Binding(get: { director["hand_signs"] as? Bool ?? false }, set: { change("set_director", ["hand_signs": $0]) })).labelsHidden()
                }
                if director["hand_signs"] as? Bool == true {
                    choice("Camera", director["hand_signs_input"] as? String ?? "", [("", "Choose…")] + cameras.map { ($0["id"] as? String ?? "", $0["name"] as? String ?? "") }) {
                        change("set_director", ["hand_signs_input": $0])
                    }
                }
            }.deskCard()
        }
    }

    /// One that was never chosen there is NVIDIA, which is what a computer starts with.
    private static func engine(_ saved: String?) -> String { DirectorSetup.soundEngine(saved) == "apple" ? "apple" : "nemotron" }

    private func choice(_ title: String, _ value: String, _ options: [(String, String)], detail: String? = nil, _ set: @escaping (String) -> Void) -> some View {
        SettingRow(title: title, detail: detail) {
            Picker("", selection: Binding(get: { value }, set: set)) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            }.labelsHidden().choiceWidth(220)
        }
    }
}
