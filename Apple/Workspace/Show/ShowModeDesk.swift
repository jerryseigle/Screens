import SwiftUI

/// Show mode: the simple, locked view for a volunteer during a service. What is live and what comes next sit large,
/// the presentation's slides are one click away, every display shows down the side with a red edge while it is on
/// air, and the moments of the service and macros sit along the bottom. Number keys run macros.
struct ShowModeDesk: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var workspace = ShowWorkspace.shared
    let run: DeskRun
    let show: ShowDeskSheet
    /// The typed exit code stays on screen only: it is a secret, and set_show_mode takes it directly.
    @State private var code = ""
    @ObservedObject private var choices = ScreenChoices.shared
    private var asking: Bool { choices.exitPromptOpen }

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 10) {
                header
                SlideDesk(store: store, phoneLayout: false, showTransparency: .constant(false), run: run, show: show)
                    .deskPanel()
                macroStrip
            }
            if store.showSetup.showMode.multiview {
                multiview.frame(width: 300)
            }
        }
        .padding(.horizontal, Desk.panelInset).padding(.bottom, Desk.panelInset)
        .background { keys }
    }

    private var header: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("SHOW MODE").font(Desk.font(size: 10.5, weight: .bold)).tracking(1.2).foregroundStyle(Desk.live)
                if let moment = store.showSetup.macros.first(where: { $0.id == store.showLive.momentMacroID }) {
                    Text(moment.name).font(Desk.font(size: 20, weight: .bold))
                } else {
                    Text(store.service.title).font(Desk.font(size: 20, weight: .bold)).lineLimit(1)
                }
            }
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(OperatorClock.text(at: context.date)).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            if asking {
                HStack(spacing: 6) {
                    SecureField("Code", text: $code).textFieldStyle(.plain).deskField().frame(width: 90).onSubmit(leave)
                    Button("Leave", action: leave).buttonStyle(DeskControl(primary: true))
                    Button("Cancel") { run("show_exit_code_prompt", ["visible": false]); code = "" }.buttonStyle(DeskControl())
                }
            } else {
                Button { store.showSetup.showMode.exitCode.isEmpty ? leave() : run("show_exit_code_prompt", ["visible": true]) } label: { Label("Leave Show mode", systemImage: "lock.open") }
                    .buttonStyle(DeskControl(floating: true))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10).deskPanel()
    }

    private func leave() {
        do { try store.perform("set_show_mode", ["active": false, "code": code]); run("show_exit_code_prompt", ["visible": false]); code = "" }
        catch { ServiceFiles.shared.issue = error.localizedDescription }
    }

    private var macroStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            if store.showSetup.showMode.state(.macros) != .hidden, !store.showSetup.macros.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(store.showSetup.macros) { macro in
                            let lit = store.showLive.momentMacroID == macro.id
                            Button { run("run_macro", ["macro_id": macro.id]) } label: {
                                HStack(spacing: 6) {
                                    if let key = macro.key { Text("\(key)").font(Desk.font(size: 10, weight: .bold)).padding(.horizontal, 5).background(.black.opacity(0.25), in: Capsule()) }
                                    Image(systemName: macro.symbol ?? "bolt.fill")
                                    Text(macro.name).lineLimit(1)
                                }
                                .font(Desk.font(size: 13, weight: .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 14).frame(height: 44)
                                .background(Color(slideHex: macro.color).opacity(lit ? 1 : 0.55).gradient, in: Desk.rounded(12))
                                .overlay { Desk.rounded(12).strokeBorder(lit ? .white : .clear, lineWidth: 2) }
                            }
                            .buttonStyle(.plain)
                            .disabled(store.showSetup.showMode.state(.macros) == .locked)
                        }
                    }
                }.scrollIndicators(.hidden)
            }
            if store.showSetup.showMode.state(.timers) != .hidden, store.showLive.timers.values.contains(where: \.running) {
                HStack(spacing: 14) {
                    ForEach(store.showSetup.timers.filter { store.showLive.timers[$0.id]?.running == true }) { timer in
                        TimelineView(.periodic(from: .now, by: 0.25)) { context in
                            HStack(spacing: 6) {
                                Image(systemName: timer.kind.symbol).foregroundStyle(Desk.next)
                                Text(timer.name).font(Desk.font(size: 12))
                                Text(TimerClock.display(timer, run: store.showLive.timers[timer.id], setup: store.showSetup, at: context.date))
                                    .font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading).deskPanel()
    }

    private var multiview: some View {
        ScrollView {
            VStack(spacing: 10) {
                ForEach(store.outputs) { output in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Circle().fill(output.hasContent ? Desk.live : Desk.quiet).frame(width: 7, height: 7)
                            Text(output.name).font(Desk.font(size: 11.5, weight: .semibold)).lineLimit(1)
                            Spacer()
                            Button { run("clear_output", ["output_id": output.id]) } label: { Text("Clear") }.buttonStyle(DeskControl()).disabled(!output.hasContent)
                        }
                        OutputSurface(output: output)
                            .clipShape(Desk.rounded(8))
                            .overlay { Desk.rounded(8).strokeBorder(output.hasContent ? Desk.live : Desk.edge, lineWidth: output.hasContent ? 2 : 1) }
                    }
                }
            }.padding(10)
        }
        .deskPanel()
    }

    /// Number keys run the macros given those keys.
    private var keys: some View {
        ZStack {
            ForEach(1...9, id: \.self) { number in
                Button("") { if let macro = store.showSetup.macros.first(where: { $0.key == number }) { run("run_macro", ["macro_id": macro.id]) } }
                    .keyboardShortcut(KeyEquivalent(Character(String(number))), modifiers: [])
                    .opacity(0).accessibilityHidden(true)
            }
        }
    }
}

/// What will happen with nobody pressing a button: the next one or two things with live countdowns, opening into
/// the full list with a way to cancel each.
struct ComingUpStrip: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var automation = ShowAutomation.shared
    @ObservedObject private var workspace = ShowWorkspace.shared
    let run: DeskRun

    var body: some View {
        if let first = automation.upcoming.first {
            Button { run("show_coming_up", ["visible": !workspace.comingUpOpen]) } label: {
                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                    HStack(spacing: 6) {
                        Image(systemName: first.symbol).foregroundStyle(Desk.next)
                        Text(first.title).lineLimit(1)
                        if let date = first.date { Text(countdown(date, now: context.date)).monospacedDigit().foregroundStyle(Desk.next) }
                        if automation.upcoming.count > 1 { Text("+\(automation.upcoming.count - 1)").foregroundStyle(Desk.secondary) }
                    }
                    .font(Desk.font(size: 11.5, weight: .semibold))
                }
                .padding(.horizontal, 12).frame(height: Desk.barHeight).deskGlass(in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Coming up: " + first.title)
            .popover(isPresented: Binding(get: { workspace.comingUpOpen }, set: { if !$0 { run("show_coming_up", ["visible": false]) } })) {
                list.frame(width: 380)
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Coming up").font(Desk.font(size: 14, weight: .semibold))
            Text("What will happen with nobody pressing a button.").font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(automation.upcoming) { event in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: event.symbol).foregroundStyle(Desk.accent).frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(event.title).font(Desk.font(size: 12, weight: .semibold))
                                Text(event.detail).font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).lineLimit(2)
                            }
                            Spacer()
                            if let date = event.date { Text(countdown(date, now: context.date)).font(Desk.font(size: 12, weight: .semibold)).monospacedDigit() }
                            if let cancel = event.cancel {
                                Button { run(cancel.name, cancel.args) } label: { Image(systemName: "xmark.circle") }.buttonStyle(DeskIconButton(size: 22)).deskIcon("Cancel")
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
    }

    private func countdown(_ date: Date, now: Date) -> String {
        let seconds = max(0, date.timeIntervalSince(now))
        return "in " + TimerClock.text(seconds, format: .automatic)
    }
}
