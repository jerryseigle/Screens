import SwiftUI

/// Settings › Director › Sound Engine: NVIDIA or Apple hears the words for Director, the guide track and Find Scripture.
/// Both run on this computer, and turning Director on gets whatever the one chosen needs. Each control runs
/// set_sound_engine, install_sound_engine, cancel_sound_engine_download or remove_sound_engine. A version for testing can
/// also compare the two (set_director, restart_engine_comparison).
struct SoundEngineSettingsPage: View {
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var engines = SpeechEngines.shared
    @ObservedObject private var director = Director.shared
    @ObservedObject private var comparison = EngineComparison.shared

    var body: some View {
        Form {
            Section {
                Picker("Sound engine", selection: Binding(get: { engines.choice }, set: { run("set_sound_engine", ["engine": $0.rawValue]) })) {
                    ForEach(SpeechEngineChoice.offered) { choice in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(choice.title + (choice == .recommended ? " (recommended)" : ""))
                            Text(choice.detail).font(.callout).foregroundStyle(.secondary)
                        }.tag(choice)
                    }
                }
                .radioChoices().labelsHidden()
            } footer: {
                Text("The sound engine turns voices into words, on this \(SystemWords.device). No sound is sent anywhere." + (NemotronFiles.fitsThisComputer ? "" : " NVIDIA is more accurate, but it needs a Mac with an M processor."))
            }
            if engines.isGettingReady || engines.problem != nil {
                Section {
                    LabeledContent { SpeechEngineProgress(run: run) } label: {
                        Text(engines.isGettingReady ? "Getting ready" : "Needs attention")
                        Text(engines.gettingReady)
                    }
                }
            }
            if let state = engines.readiness[.nemotron], state == .ready || state == .needsInstall, !engines.isGettingReady, engines.problem == nil {
                Section {
                    LabeledContent {
                        if state == .ready { Button("Remove") { run("remove_sound_engine", [:]) } }
                        else { Button("Download") { run("install_sound_engine", ["engine": SpeechEngineKind.nemotron.rawValue]) } }
                    } label: {
                        Text("NVIDIA's files")
                        Text(state == .ready ? "They use \(NemotronFiles.size) on this \(SystemWords.device). Remove takes them off and chooses Apple."
                             : engines.choice == .nemotron ? "Turning Director on downloads them by itself." : "Download them now to have them ready.")
                    }
                }
            }
            if AboutScreens.isForTesting, NemotronFiles.fitsThisComputer {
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
            if !director.heard.isEmpty { Section("Hearing now") { Text(director.heard) } }
            if NemotronFiles.fitsThisComputer {
                Section {} footer: {
                    Text("NVIDIA Nemotron is licensed by NVIDIA Corporation under the [NVIDIA Open Model License](https://www.nvidia.com/en-us/agreements/enterprise-software/nvidia-open-model-license/).")
                }
            }
        }
        .formStyle(.grouped)
        .task { await engines.refresh() }
    }
}

/// How far a sound engine's download is, with Cancel, or Try again after it stopped. On the Director page and its own.
struct SpeechEngineProgress: View {
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var engines = SpeechEngines.shared

    var body: some View {
        if let part = engines.downloaded {
            HStack {
                ProgressView(value: part).frame(width: 110)
                Text(part, format: .percent.precision(.fractionLength(0))).monospacedDigit().foregroundStyle(.secondary)
                Button("Cancel") { run("cancel_sound_engine_download", [:]) }
            }
        } else if engines.isGettingReady {
            ProgressView().controlSize(.small)
        } else if let kind = engines.stillNeeded {
            Button("Try again") { run("install_sound_engine", ["engine": kind.rawValue]) }
        }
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
