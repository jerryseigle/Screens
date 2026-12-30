import SwiftUI

/// Settings › Director › Sound Engine: who hears the words for Director. NVIDIA and Apple are free and run on this
/// computer, and turning Director on gets whatever the one chosen needs. Premium has one of its own, so this page is hidden
/// while its switch is on. Each control runs set_sound_engine, install_sound_engine, cancel_sound_engine_download or
/// remove_sound_engine.
struct SoundEngineSettingsPage: View {
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var engines = SpeechEngines.shared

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
            } footer: { Text("The sound engine turns voices into words, so Director can follow them.") }
            if engines.isGettingReady || engines.problem != nil {
                Section {
                    LabeledContent { SpeechEngineProgress(run: run) } label: {
                        Text(engines.isGettingReady ? "Getting ready" : "Needs attention")
                        Text(engines.gettingReady)
                    }
                }
            }
            if engines.choice == .apple, engines.readiness[.nemotron] == .ready {
                Section {
                    LabeledContent { Button("Remove") { run("remove_sound_engine", [:]) } } label: {
                        Text("NVIDIA's files")
                        Text("They use \(NemotronFiles.size) on this \(SystemWords.device), and aren't used while Apple is chosen.")
                    }
                }
            }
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
