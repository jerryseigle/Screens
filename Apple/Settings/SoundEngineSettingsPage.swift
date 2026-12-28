import SwiftUI

/// Settings › Director › Sound Engine: which engine hears the words for Director, the guide track and Find Scripture.
/// Every one runs on this computer. Each control runs set_sound_engine or install_sound_engine.
struct SoundEngineSettingsPage: View {
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var engines = SpeechEngines.shared
    @ObservedObject private var director = Director.shared

    var body: some View {
        Form {
            Section {
                Picker("Sound engine", selection: Binding(get: { engines.choice }, set: { run("set_sound_engine", ["engine": $0.rawValue]) })) {
                    ForEach(SpeechEngineKind.allCases.filter(\.isBuiltIn)) { kind in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(kind.title)
                                if kind == engines.pick?.kind, engines.choice == .automatic { Text("In use").font(.caption).foregroundStyle(.secondary) }
                                else if kind != .automatic, engines.readiness[kind] == .needsInstall { Text("Not installed").font(.caption).foregroundStyle(.secondary) }
                            }
                            Text(kind.detail).font(.callout).foregroundStyle(.secondary)
                        }.tag(kind)
                    }
                }
                .radioChoices().labelsHidden()
            } footer: {
                Text("The sound engine turns voices into words. The AI Engine works out what they mean. It runs on this \(SystemWords.device), and no sound is sent anywhere.")
            }
            if engines.choice != .classic, let state = engines.readiness[.live], state == .needsInstall || state == .installing {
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
