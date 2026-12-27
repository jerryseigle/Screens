import SwiftUI

/// Settings › Director › AI Engine: whether Director decides by built-in rules or by AI alone, and which AI. Each
/// control runs set_director_ai, and the AI's sign-in or key is the same one Ask AI uses.
struct AIEngineSettingsPage: View {
    let run: DeskRun
    @ObservedObject private var mind = DirectorMind.shared
    @ObservedObject private var ai = AskAI.shared
    @ObservedObject private var signIn = ChatGPTSignIn.shared

    var body: some View {
        ShowPage(title: "AI Engine", symbol: "sparkles", detail: "How Director works out what people mean", done: {}) {
            DeskSection(title: "How it thinks") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(DirectorThinking.allCases, id: \.self) { choice in
                        Button { run("set_director_ai", ["thinking": choice.rawValue]) } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: mind.thinking == choice ? "largecircle.fill.circle" : "circle").foregroundStyle(mind.thinking == choice ? Desk.accent : Desk.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(choice.title).font(Desk.font(size: 12.5, weight: .semibold)).foregroundStyle(Desk.primary)
                                    Text(choice.detail).font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 4).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(mind.thinking == choice ? .isSelected : [])
                    }
                }.deskCard()
            }
            if mind.thinking == .autonomous {
                DeskSection(title: "AI", detail: "What you set up for Ask AI is used here too, so you never sign in or type a key twice.") {
                    VStack(alignment: .leading, spacing: 4) {
                        SettingRow(title: "Director uses", detail: mind.picked?.detail ?? "Choose an AI. Until then Autonomous can't do anything, and Super Fast still works.") {
                            Picker("", selection: Binding(get: { mind.chosen?.rawValue ?? "automatic" }, set: { run("set_director_ai", ["service": $0]) })) {
                                Text(mind.chosen == nil && mind.picked != nil ? "Automatic (\(mind.picked!.title))" : "Automatic").tag("automatic")
                                ForEach(AskAIService.allCases) { Text($0.title).tag($0.rawValue) }
                            }.labelsHidden().frame(maxWidth: 240)
                        }
                        if let service = mind.picked { AIServiceSetup(service: service, answersAskAI: false, run: run) }
                        if let service = mind.picked, service != .onDevice {
                            SettingRow(title: "What is sent", detail: service == .local ? "The words Director hears and what is on the screens go to that model. Never sound." : "The words Director hears and what is on the screens go to \(service.title). Never sound.") { EmptyView() }
                        }
                        if let problem = mind.problem { SettingRow(title: "Needs attention", detail: problem) { EmptyView() } }
                        else if let took = mind.took { SettingRow(title: "Last answer", detail: "Took \((Double(took) / 1000).formatted(.number.precision(.fractionLength(1)))) seconds.") { EmptyView() } }
                    }.deskCard()
                }
            }
        }
    }
}
