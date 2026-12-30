import SwiftUI

/// Settings › Director › AI Engine: which AI works with Director's built-in rules. Each
/// control runs set_director_ai, and the AI's sign-in or key is the same one Ask AI uses. Premium has an AI of its own, so
/// this page is hidden while its switch is on.
struct AIEngineSettingsPage: View {
    let run: DeskRun
    @ObservedObject private var mind = DirectorMind.shared
    @ObservedObject private var ai = AskAI.shared
    @ObservedObject private var signIn = ChatGPTSignIn.shared

    var body: some View {
        ShowPage(title: "AI Engine", symbol: "sparkles", detail: "How Director works out what people mean", done: {}) {
            DeskSection(title: "AI", detail: "Director acts at once on what is plain, and the AI works out the rest. What you set up for Ask AI is used here too, so you never sign in or type a key twice.") {
                VStack(alignment: .leading, spacing: 4) {
                    SettingRow(title: "Director uses", detail: mind.picked?.detail ?? "No AI is ready, so Director works with its built-in rules and may miss an unusual way of saying something.") {
                        Picker("", selection: Binding(get: { mind.chosen?.rawValue ?? "automatic" }, set: { run("set_director_ai", ["service": $0]) })) {
                            Text(mind.chosen == nil && mind.picked != nil ? "Automatic (\(mind.picked!.title))" : "Automatic").tag("automatic")
                            ForEach(AskAIService.allCases) { Text($0.title).tag($0.rawValue) }
                        }.labelsHidden().frame(maxWidth: 240)
                    }
                    if let service = mind.picked { AIServiceSetup(service: service, answersAskAI: false, run: run) }
                    if let service = mind.picked, service != .onDevice {
                        SettingRow(title: "What is sent", detail: service == .local ? "The words Director hears and what is on the screens go to that model. Never sound, images or videos." : "The words Director hears and the words of the service go to \(service.title). Never sound, images or videos.") { EmptyView() }
                    }
                    if let problem = mind.problem { SettingRow(title: "Needs attention", detail: problem) { EmptyView() } }
                    else if let took = mind.took { SettingRow(title: "Last answer", detail: "Took \((Double(took) / 1000).formatted(.number.precision(.fractionLength(1)))) seconds.") { EmptyView() } }
                }.deskCard()
            }
        }
    }
}
