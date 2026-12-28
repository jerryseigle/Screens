import SwiftUI

/// Settings › Director › Sound Engine: which engine hears the words for Director, the guide track and Find Scripture.
/// Every one runs on this computer. Each control runs set_sound_engine, install_sound_engine,
/// cancel_sound_engine_download, remove_sound_engine, set_director or restart_engine_comparison.
struct SoundEngineSettingsPage: View {
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var engines = SpeechEngines.shared
    @ObservedObject private var director = Director.shared
    @ObservedObject private var comparison = EngineComparison.shared

    var body: some View {
        Form {
            Section {
                Picker("Sound engine", selection: Binding(get: { engines.choice }, set: { run("set_sound_engine", ["engine": $0.rawValue]) })) {
                    ForEach(SpeechEngineKind.allCases.filter(\.fitsThisComputer)) { kind in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(kind.title)
                                if kind == engines.pick?.kind, engines.choice == .automatic { Text("In use").font(.caption).foregroundStyle(.secondary) }
                                else if kind != .automatic, engines.readiness[kind] == .needsInstall { Text(kind == .nemotron ? "Not downloaded" : "Not installed").font(.caption).foregroundStyle(.secondary) }
                            }
                            Text(kind.detail).font(.callout).foregroundStyle(.secondary)
                        }.tag(kind)
                    }
                }
                .radioChoices().labelsHidden()
            } footer: {
                Text("The sound engine turns voices into words. The AI Engine works out what they mean. It runs on this \(SystemWords.device), and no sound is sent anywhere.")
            }
            if engines.choice != .classic, engines.choice != .nemotron, let state = engines.readiness[.live], state == .needsInstall || state == .installing {
                Section {
                    LabeledContent {
                        if state == .installing { ProgressView().controlSize(.small) }
                        else { Button("Install…") { run("install_sound_engine", ["engine": SpeechEngineKind.live.rawValue]) } }
                    } label: {
                        Text("Apple Fast isn't installed yet")
                        Text("\(SystemWords.system) downloads its language files from Apple and keeps them.")
                    }
                }
            }
            if let state = engines.readiness[.nemotron], state != .unavailable {
                Section {
                    LabeledContent {
                        switch state {
                        case .installing:
                            HStack {
                                ProgressView(value: engines.downloaded ?? 0).frame(width: 110)
                                Text(engines.downloaded ?? 0, format: .percent.precision(.fractionLength(0))).monospacedDigit().foregroundStyle(.secondary)
                                Button("Cancel") { run("cancel_sound_engine_download", [:]) }
                            }
                        case .ready: Button("Remove") { run("remove_sound_engine", [:]) }
                        default: Button("Download") { run("install_sound_engine", ["engine": SpeechEngineKind.nemotron.rawValue]) }
                        }
                    } label: {
                        Text("NVIDIA Nemotron")
                        Text(state == .ready ? "Downloaded. It uses \(NemotronFiles.size) on this \(SystemWords.device)." : "A free speech model. The download is \(NemotronFiles.size).")
                    }
                } footer: {
                    Text("Licensed by NVIDIA Corporation under the [NVIDIA Open Model License](https://www.nvidia.com/en-us/agreements/enterprise-software/nvidia-open-model-license/).")
                }
            }
            if NemotronFiles.fitsThisComputer, SpeechEngineKind.live.fitsThisComputer {
                Section {
                    Toggle(isOn: Binding(get: { engines.compares }, set: { run("set_director", $0 ? ["compare_engines": true, "keep_log": true] : ["compare_engines": false]) })) {
                        Text("Compare NVIDIA Nemotron and Apple Fast")
                        Text("Both listen at once. The engine chosen above runs the slides, and the other only listens. This also turns on Keep a log.")
                    }
                    if engines.compares {
                        if engines.pick?.other == nil { Text("Waiting for both engines to be ready.").foregroundStyle(.secondary) }
                        LabeledContent { Text(comparison.score.accuracy(\.atFirst)).multilineTextAlignment(.trailing) } label: {
                            Text("Right when first given")
                            Text("In songs and Scripture. These are the words Director acts on.")
                        }
                        LabeledContent("Right in the end") { Text(comparison.score.accuracy(\.atLast)).multilineTextAlignment(.trailing) }
                        LabeledContent("First with the right word") { Text(comparison.score.speed).multilineTextAlignment(.trailing) }
                        LabeledContent("Words changed afterward") { Text(comparison.score.changes).multilineTextAlignment(.trailing) }
                        Button("Start over") { run("restart_engine_comparison", [:]) }
                    }
                }
            }
            if let problem = engines.problem { Section { Text(problem).font(.callout).foregroundStyle(.secondary) } }
            if !director.heard.isEmpty { Section("Hearing now") { Text(director.heard) } }
        }
        .formStyle(.grouped)
        .task { await engines.refresh() }
    }
}

private extension View {
    /// Radio buttons on Mac, and a checked list on iPhone and iPad, which have no radio buttons.
    @ViewBuilder func radioChoices() -> some View {
        #if os(macOS)
        pickerStyle(.radioGroup)
        #else
        pickerStyle(.inline)
        #endif
    }
}
