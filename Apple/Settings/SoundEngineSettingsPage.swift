import SwiftUI

/// Settings › Director › Sound Engine: who hears the words for Director. NVIDIA and Apple are free and run on this
/// computer, and turning Director on gets whatever the one chosen needs. ElevenLabs is the premium one, an add-on of
/// Screens Cloud with a free test (DirectorVoiceAddOn). Each control runs set_sound_engine, sign_in_to_cloud,
/// open_cloud_website, install_sound_engine, cancel_sound_engine_download or remove_sound_engine.
struct SoundEngineSettingsPage: View {
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var engines = SpeechEngines.shared
    @ObservedObject private var addOn = DirectorVoiceAddOn.shared
    @ObservedObject private var account = CloudAccount.shared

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
            if engines.choice == .elevenLabs {
                Section {
                    LabeledContent { premiumButton } label: {
                        Text("ElevenLabs")
                        Text(addOn.summary)
                    }
                } footer: { Text("Your microphones' sound is sent to ElevenLabs while Director listens. When the time runs out it stops, and \(NemotronFiles.fitsThisComputer ? "NVIDIA" : "Apple") goes on listening for free.") }
                    .task {
                        // Buying it happens in the browser, so the page keeps up by itself.
                        while !Task.isCancelled { await addOn.load(); try? await Task.sleep(for: .seconds(10)) }
                    }
            }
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

    @ViewBuilder private var premiumButton: some View {
        if !account.isSignedIn { Button("Sign In") { run("sign_in_to_cloud", [:]) } }
        else if let info = addOn.info, info.runsLow {
            if account.isOwner { Button("Add \(info.extraText)…") { run("open_cloud_website", ["page": "billing"]) } }
            else { Text("An owner can add hours").foregroundStyle(.secondary) }
        } else if let info = addOn.info, info.onSale, !info.active {
            if account.isOwner { Button(info.isLate ? "Update Card…" : "Add for \(info.priceText)…") { run("open_cloud_website", ["page": "billing"]) } }
            else { Text("An owner can add it").foregroundStyle(.secondary) }
        }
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
