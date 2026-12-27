import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The controls drawer under the slides: macro buttons, timers, messages, the stage message, overlays, music and video inputs, each one
/// click from running during a service, with its editor a click away.
struct ControlsDrawer: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var workspace = ShowWorkspace.shared
    let run: DeskRun

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                // Where the names don't all fit, only the open tab keeps its name.
                ViewThatFits(in: .horizontal) {
                    tabs(named: true).fixedSize()
                    tabs(named: false)
                }
                Spacer(minLength: 4)
                if workspace.editor != nil {
                    Button("Done editing") { run("close_show_editor", [:]) }.buttonStyle(DeskControl())
                }
                Button { run("show_controls_drawer", ["visible": false]) } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(DeskIconButton()).deskIcon("Close the controls drawer")
            }
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
            Group {
                switch workspace.tab {
                case .macros: MacrosTab(store: store, run: run)
                case .timers: TimersTab(store: store, run: run)
                case .messages: MessagesTab(store: store, run: run)
                case .stage: StageTab(store: store, run: run)
                case .overlays: OverlaysTab(store: store, run: run)
                case .music: MusicTab(store: store, run: run)
                case .video: VideoTab(store: store, run: run)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

extension ControlsDrawer {
    private func tabs(named: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(ShowWorkspace.Tab.allCases) { tab in
                DeskTab(title: tab.title, symbol: tab.symbol, active: workspace.tab == tab, showsTitle: named || workspace.tab == tab, identifier: "controls-tab-" + tab.rawValue) {
                    run("show_controls_drawer", ["visible": true, "tab": tab.rawValue])
                }
            }
        }.deskTabTrack()
    }
}

@MainActor func editable(_ store: StudioStore) -> Bool { !PhoneLayout.isPhone && ShowWorkspace.shared.allows(.macros, in: store) && !ShowWorkspace.shared.showModeActive }

// MARK: Macros

struct MacrosTab: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var workspace = ShowWorkspace.shared
    let run: DeskRun
    var tileHeight: CGFloat = 64

    var body: some View {
        if case .macro(let id)? = workspace.editor, let macro = store.showSetup.macros.first(where: { $0.id == id }) {
            MacroEditor(store: store, macro: macro, run: run)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8)], spacing: 8) {
                    ForEach(store.showSetup.macros) { macro in MacroTile(store: store, macro: macro, run: run, height: tileHeight) }
                    if editable(store) {
                        Button {
                            run("create_macro", ["name": "New macro"])
                            if let id = store.showSetup.macros.last?.id { run("open_show_editor", ["kind": "macro", "id": id]) }
                        } label: {
                            Label("New macro", systemImage: "plus").font(Desk.font(size: 12, weight: .semibold))
                                .frame(maxWidth: .infinity, minHeight: tileHeight)
                                .overlay { Desk.rounded(12).strokeBorder(Desk.edge, style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
                        }.buttonStyle(.plain).foregroundStyle(Desk.secondary)
                    }
                }.padding(.horizontal, 12).padding(.bottom, 12)
                if store.showSetup.macros.isEmpty { Text("Macros run several steps with one button, such as changing the Look, starting the countdown and playing walk-in music together.").font(Desk.font(size: 12)).foregroundStyle(Desk.secondary).padding(.horizontal, 14) }
            }
        }
    }
}

/// One macro as a colored button that runs it, in the Controls drawer and on iPhone's Controls page.
struct MacroTile: View {
    @ObservedObject var store: StudioStore
    let macro: ShowMacro
    let run: DeskRun
    var height: CGFloat = 64
    @ObservedObject private var keys = KeyMappings.shared
    @ObservedObject private var automation = ShowAutomation.shared
    @ObservedObject private var other = OtherMac.shared

    var body: some View {
        let lit = store.showLive.momentMacroID == macro.id
        let running = other.isRunningMacro(macro.id)
        let color = Color(slideHex: macro.color)
        return Button { run("run_macro", ["macro_id": macro.id]) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: macro.symbol ?? "bolt.fill").font(Desk.font(size: 14, weight: .semibold))
                    Spacer()
                    if let mapped = keys.key(for: "macro.\(macro.id)") { MappedKeyLabel(key: mapped) }
                    if let key = macro.key { Text("\(key)").font(Desk.font(size: 10, weight: .bold)).padding(.horizontal, 5).padding(.vertical, 1).background(.black.opacity(0.25), in: Capsule()) }
                }
                Text(macro.name).font(Desk.font(size: 12.5, weight: .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(10).frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
            .background(color.opacity(lit ? 0.95 : 0.55).gradient, in: Desk.rounded(12))
            .overlay { Desk.rounded(12).strokeBorder(lit ? .white : running ? .white.opacity(0.6) : .clear, lineWidth: lit ? 2 : 1) }
            .shadow(color: lit ? color.opacity(0.6) : .clear, radius: 8)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Run macro " + macro.name)
        .accessibilityValue(lit ? "Current moment" : "")
        .contextMenu {
            if editable(store) {
                Button("Edit…") { run("open_show_editor", ["kind": "macro", "id": macro.id]) }
                Button("Duplicate") { run("duplicate_macro", ["macro_id": macro.id]) }
                Divider()
                Button("Delete", role: .destructive) { run("delete_macro", ["macro_id": macro.id]) }
            }
        }
    }
}

struct MacroEditor: View {
    @ObservedObject var store: StudioStore
    let macro: ShowMacro
    let run: DeskRun

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    CommitField(prompt: "Name", value: macro.name, width: 220) { run("update_macro", ["macro_id": macro.id, "name": $0]) }
                    SwatchPicker(selected: macro.color) { run("update_macro", ["macro_id": macro.id, "color": $0]) }
                    CommitField(prompt: "SF Symbol", value: macro.symbol ?? "", width: 120) { run("update_macro", ["macro_id": macro.id, "symbol": $0]) }
                }
                HStack(spacing: 16) {
                    Toggle("Moment of the service", isOn: Binding(get: { macro.isMoment }, set: { run("update_macro", ["macro_id": macro.id, "is_moment": $0]) }))
                        .help("Stays lit in Show mode until another moment runs, such as Worship or Sermon.")
                    Picker("Key", selection: Binding(get: { macro.key ?? 0 }, set: { run("update_macro", ["macro_id": macro.id, "key": $0]) })) {
                        Text("None").tag(0)
                        ForEach(1...9, id: \.self) { Text("\($0)").tag($0) }
                    }.frame(width: 120)
                    Spacer()
                    Button("Run now") { run("run_macro", ["macro_id": macro.id]) }.buttonStyle(DeskControl(primary: true))
                }.font(Desk.font(size: 12))
                SectionCaption(label: "Steps")
                StepListEditor(store: store, list: "macro:" + macro.id, steps: macro.actions) { steps in
                    run("update_macro", ["macro_id": macro.id, "actions": steps.map { step -> JSONRecord in
                        var record: JSONRecord = ["id": step.id, "command": step.command, "arguments": step.argumentRecord]
                        record["note"] = step.note
                        return record
                    }])
                }
            }.padding(.horizontal, 14).padding(.bottom, 14)
        }
    }
}

/// A step list as command arguments.
func stepRecords(_ steps: [ShowAction]) -> [JSONRecord] {
    steps.map { step in
        var record: JSONRecord = ["id": step.id, "command": step.command, "arguments": step.argumentRecord]
        record["note"] = step.note
        return record
    }
}

// MARK: Timers

struct TimersTab: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var workspace = ShowWorkspace.shared
    let run: DeskRun
    @ObservedObject private var choices = ScreenChoices.shared
    private var showingServiceTimes: Bool { choices.serviceTimesPlace == "timers" }

    var body: some View {
        if case .timer(let id)? = workspace.editor, let timer = store.showSetup.timers.first(where: { $0.id == id }) {
            TimerEditor(store: store, timer: timer, run: run)
        } else if showingServiceTimes {
            ServiceTimesEditor(store: store, run: run) { run("show_service_times", ["visible": false]) }
        } else {
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(store.showSetup.timers) { timer in row(timer) }
                    HStack {
                        if editable(store) {
                            Menu {
                                ForEach(ShowTimer.Kind.allCases, id: \.self) { kind in
                                    Button { run("create_timer", ["name": kind.title, "kind": kind.rawValue]) } label: { Label(kind.title, systemImage: kind.symbol) }.labelStyle(.titleAndIcon)
                                }
                            } label: { Label("New timer", systemImage: "plus") }.macMenuStyle().fixedSize()
                            Button("Service times…") { run("show_service_times", ["visible": true]) }.buttonStyle(DeskControl())
                        }
                        Spacer()
                    }.padding(.top, 4)
                }.padding(.horizontal, 12).padding(.bottom, 12)
            }
        }
    }

    private func row(_ timer: ShowTimer) -> some View {
        let run = store.showLive.timers[timer.id]
        let running = run?.running == true
        return HStack(spacing: 12) {
            Image(systemName: timer.kind.symbol).foregroundStyle(running ? Desk.next : Desk.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(timer.name).font(Desk.font(size: 12.5, weight: .semibold))
                Text(timer.kind.title + (timer.cues.isEmpty ? "" : " · \(timer.cues.count) cue" + (timer.cues.count == 1 ? "" : "s"))).font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary)
            }
            Spacer()
            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                let value = TimerClock.value(timer, run: run, setup: store.showSetup, at: context.date)
                Text(TimerClock.text(value, format: timer.format)).font(.system(size: 24, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(value < 0 ? Desk.live : running ? Desk.primary : Desk.secondary)
            }
            if !timer.kind.followsClock {
                Button { self.run("adjust_timer", ["timer_id": timer.id, "seconds": -60]) } label: { Text("−1m") }.buttonStyle(DeskControl())
                Button { self.run("adjust_timer", ["timer_id": timer.id, "seconds": 60]) } label: { Text("+1m") }.buttonStyle(DeskControl())
            }
            Button { self.run("toggle_timer", ["timer_id": timer.id]) } label: { Image(systemName: running ? "pause.fill" : "play.fill") }
                .buttonStyle(DeskIconButton(size: 30, tint: running ? Desk.primary : Desk.next)).deskIcon(running ? "Pause " + timer.name : "Start " + timer.name)
            Button { self.run("reset_timer", ["timer_id": timer.id]) } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(DeskIconButton(size: 30)).deskIcon("Reset " + timer.name)
            if editable(store) {
                Menu {
                    Button("Edit…") { self.run("open_show_editor", ["kind": "timer", "id": timer.id]) }
                    Button("Delete", role: .destructive) { self.run("delete_timer", ["timer_id": timer.id]) }
                } label: { Image(systemName: "ellipsis") }.macMenuStyle().menuIndicator(.hidden).fixedSize()
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.white.opacity(running ? 0.08 : 0.045), in: Desk.rounded(10))
    }
}

struct TimerEditor: View {
    @ObservedObject var store: StudioStore
    let timer: ShowTimer
    let run: DeskRun

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    CommitField(prompt: "Name", value: timer.name, width: 220) { update(["name": $0]) }
                    Picker("", selection: Binding(get: { timer.kind.rawValue }, set: { update(["kind": $0]) })) {
                        ForEach(ShowTimer.Kind.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                    }.frame(width: 220)
                }
                switch timer.kind {
                case .countdown, .elapsed:
                    SettingRow(title: timer.kind == .countdown ? "Length" : "Stops at", detail: timer.kind == .elapsed ? "0 counts up without stopping." : nil) {
                        HStack(spacing: 4) {
                            NumberField(value: (timer.duration / 60).rounded(.down), width: 50) { update(["duration_seconds": $0 * 60 + timer.duration.truncatingRemainder(dividingBy: 60)]) }
                            Text("min")
                            NumberField(value: timer.duration.truncatingRemainder(dividingBy: 60), width: 44) { update(["duration_seconds": (timer.duration / 60).rounded(.down) * 60 + min(59, $0)]) }
                            Text("sec")
                        }.font(Desk.font(size: 12))
                    }
                case .countdownToTime:
                    SettingRow(title: "Counts to", detail: "24-hour time, such as 10:30 or 18:00.") {
                        CommitField(prompt: "10:30", value: timer.targetTime ?? "", width: 80) { update(["target_time": $0]) }
                    }
                case .nextService:
                    SettingRow(title: "Counts to the next service time", detail: TimerClock.nextService(setup: store.showSetup, at: Date()).map { "Next: " + $0.time.name } ?? "Add service times first.") { EmptyView() }
                }
                SettingRow(title: "Keep counting past zero", detail: "Shows the time over with a minus sign.") {
                    Toggle("", isOn: Binding(get: { timer.overrun }, set: { update(["overrun": $0]) })).labelsHidden()
                }
                SettingRow(title: "Format") {
                    Picker("", selection: Binding(get: { timer.format.rawValue }, set: { update(["format": $0]) })) {
                        Text("Automatic").tag("automatic"); Text("h:mm:ss").tag("h_mm_ss"); Text("mm:ss").tag("mm_ss"); Text("Seconds").tag("seconds")
                    }.frame(width: 140)
                }
                SettingRow(title: "Show it in a text box", detail: "Set a text box's Linked text to Timer and choose this timer, or type {timer:\(timer.name)} in any text.") { EmptyView() }
                SectionCaption(label: "Cues")
                Text(timer.kind.countsDown ? "Steps that run when the timer passes a moment, such as putting up a slide with one minute left. 0 is the end." : "Steps that run when the timer has counted to a moment.")
                    .font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
                ForEach(timer.cues) { cue in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(timer.kind.countsDown ? "At" : "After")
                            NumberField(value: cue.at, width: 60) { replaceCue(cue, at: $0) }
                            Text("seconds" + (timer.kind.countsDown ? " left" : ""))
                            Spacer()
                            Button { saveCues(timer.cues.filter { $0.id != cue.id }) } label: { Image(systemName: "trash") }.buttonStyle(DeskIconButton(tint: Desk.live)).deskIcon("Remove cue")
                        }.font(Desk.font(size: 12))
                        StepListEditor(store: store, list: "timer_cue:" + timer.id + "/" + cue.id, steps: cue.actions) { steps in
                            var changed = cue; changed.actions = steps
                            saveCues(timer.cues.map { $0.id == cue.id ? changed : $0 })
                        }
                    }.padding(10).background(.white.opacity(0.04), in: Desk.rounded(10))
                }
                Button { saveCues(timer.cues + [TimerCue(at: timer.kind.countsDown ? 60 : 300, actions: [])]) } label: { Label("Add cue", systemImage: "plus") }.buttonStyle(DeskControl())
            }.padding(.horizontal, 14).padding(.bottom, 14)
        }
    }

    private func update(_ fields: JSONRecord) {
        var args = fields
        args["timer_id"] = timer.id
        run("update_timer", args)
    }

    private func replaceCue(_ cue: TimerCue, at seconds: Double) {
        var changed = cue; changed.at = seconds
        saveCues(timer.cues.map { $0.id == cue.id ? changed : $0 })
    }

    private func saveCues(_ cues: [TimerCue]) {
        update(["cues": cues.map { ["id": $0.id, "at": $0.at, "actions": stepRecords($0.actions)] }])
    }
}

struct ServiceTimesEditor: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    let close: () -> Void
    private let days = Calendar.current.weekdaySymbols

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text("Service times").font(Desk.font(size: 14, weight: .semibold)); Spacer(); Button("Done", action: close).buttonStyle(DeskControl()) }
                Text("A countdown to the next service always counts to the next of these.").font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
                ForEach(store.showSetup.serviceTimes) { time in
                    HStack {
                        CommitField(prompt: "Name", value: time.name, width: 180) { save(time.id) { $0.name = $1 }(time, $0) }
                        Picker("", selection: Binding(get: { time.weekday }, set: { value in save(time.id) { $0.weekday = Int($1) ?? 1 }(time, String(value)) })) {
                            ForEach(1...7, id: \.self) { Text(days[$0 - 1]).tag($0) }
                        }.frame(width: 130)
                        CommitField(prompt: "10:30", value: time.time, width: 70) { save(time.id) { $0.time = $1 }(time, $0) }
                        Button { send(store.showSetup.serviceTimes.filter { $0.id != time.id }) } label: { Image(systemName: "minus.circle") }.buttonStyle(DeskIconButton(tint: Desk.live)).deskIcon("Remove")
                    }
                }
                Button { send(store.showSetup.serviceTimes + [ServiceTime(name: "Sunday service", weekday: 1, time: "10:30")]) } label: { Label("Add service time", systemImage: "plus") }.buttonStyle(DeskControl())
                SettingRow(title: "Keep counting past the start for", detail: "A countdown started late still counts to its service.") {
                    HStack { NumberField(value: store.showSetup.serviceGraceMinutes, width: 50) { run("set_service_times", ["grace_minutes": $0]) }; Text("min") }
                }
            }.padding(.horizontal, 14).padding(.bottom, 14)
        }
    }

    private func save(_ id: String, _ change: @escaping (inout ServiceTime, String) -> Void) -> (ServiceTime, String) -> Void {
        { _, value in
            send(store.showSetup.serviceTimes.map { time in
                guard time.id == id else { return time }
                var copy = time; change(&copy, value); return copy
            })
        }
    }

    private func send(_ times: [ServiceTime]) { run("set_service_times", ["service_times": times.map(\.record)]) }
}

// MARK: Messages

struct MessagesTab: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var workspace = ShowWorkspace.shared
    @ObservedObject private var choices = ScreenChoices.shared
    let run: DeskRun

    var body: some View {
        if case .message(let id)? = workspace.editor, let message = store.showSetup.messages.first(where: { $0.id == id }), editable(store) {
            MessageEditor(store: store, message: message, run: run)
        } else {
            // Two ways to put words on the screen: a quick message with the standard look and nothing to set up,
            // and saved messages with blanks and a look of their own.
            HStack(alignment: .top, spacing: 0) {
                QuickMessagePanel(store: store, run: run).frame(minWidth: 260, idealWidth: 380, maxWidth: 440)
                DeskRule(vertical: true)
                SavedMessagesPanel(store: store, run: run)
            }
        }
    }
}

/// Type, choose where, press Show: the standard look, no template.
private struct QuickMessagePanel: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var choices = ScreenChoices.shared
    let run: DeskRun

    private var text: String { choices.field("messages", "quick_text") }
    private var position: MessageTemplate.Position { MessageTemplate.Position(rawValue: choices.field("messages", "quick_position")) ?? .bottom }
    private var showing: Bool { store.outputs.contains { $0.channels?.message != nil && $0.channels?.messageID == nil } }
    private var ready: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func type(_ fields: [String: String]) { run("set_page_fields", ["page": "messages", "values": fields]) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "bolt.fill").foregroundStyle(Desk.accent)
                Text("Quick message").font(Desk.font(size: 13, weight: .semibold))
                if showing { DeskPill(text: "Showing", color: Desk.live) }
                Spacer()
            }
            // Where there isn't room for both, the picture gives its place to the words.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 10) { words.frame(minWidth: 230, idealWidth: 230); preview }
                words
            }
            HStack(spacing: 6) {
                Button("Show") { run("show_quick_message", ["text": text, "position": position.rawValue]) }
                    .buttonStyle(DeskControl(primary: true)).disabled(!ready).keyboardShortcut(.return, modifiers: [.command])
                Menu("Show on…") {
                    ForEach(store.outputs) { output in
                        Button(output.name) { run("show_quick_message", ["text": text, "position": position.rawValue, "output_id": output.id]) }
                    }
                }.macMenuStyle().fixedSize().disabled(!ready)
                Button("Hide") { run("hide_message", [:]) }.buttonStyle(DeskControl()).disabled(!store.outputs.contains { $0.channels?.message != nil })
                Spacer()
                if editable(store) {
                    Button { save() } label: {
                        ViewThatFits(in: .horizontal) {
                            Label("Save as message", systemImage: "square.and.arrow.down").fixedSize()
                            Image(systemName: "square.and.arrow.down").accessibilityLabel("Save as message")
                        }
                    }
                        .buttonStyle(.plain).font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary).disabled(!ready)
                        .help("Keep these words as a saved message, to show again or give blanks")
                }
            }
        }
        .padding(12)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 7) {
            TextEditor(text: Binding(get: { text }, set: { type(["quick_text": $0]) }))
                .font(Desk.font(size: 13)).scrollContentBackground(.hidden)
                .padding(6).frame(minHeight: 54, maxHeight: 78)
                .background(.white.opacity(0.06), in: Desk.rounded(9))
                .overlay { Desk.rounded(9).strokeBorder(Desk.edge.opacity(0.8), lineWidth: 1).allowsHitTesting(false) }
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Type a message, such as \u{201C}The 9:00 parking lot is full\u{201D}").font(Desk.font(size: 13)).foregroundStyle(Desk.quiet)
                            .padding(.horizontal, 11).padding(.vertical, 12).allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("Quick message")
            Picker("Position", selection: Binding(get: { position.rawValue }, set: { type(["quick_position": $0]) })) {
                ForEach(MessageTemplate.Position.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0.rawValue) }
            }.pickerStyle(.segmented).labelsHidden()
        }
    }

    /// Where the message will sit on the screen, in the standard look.
    private var preview: some View {
        GeometryReader { geometry in
            ZStack {
                LinearGradient(colors: [Color(slideHex: "#2A3444"), Color(slideHex: "#111722")], startPoint: .top, endPoint: .bottom)
                // Larger words than on the display, so the preview can be read at this size.
                StyledMessage(text: ready ? text : "Your message", style: { var style = MessageStyle(); style.position = position; style.fontSize = 120; return style }(), width: geometry.size.width)
                    .opacity(ready ? 1 : 0.45)
            }
        }
        .aspectRatio(16.0 / 9, contentMode: .fit).frame(width: 136)
        .clipShape(Desk.rounded(7))
        .overlay { Desk.rounded(7).strokeBorder(Desk.edge, lineWidth: 1).allowsHitTesting(false) }
        .accessibilityLabel("Preview: the message at the \(position.rawValue)")
    }

    private func save() {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = words.split(separator: " ").prefix(4).joined(separator: " ")
        run("create_message", ["name": name.isEmpty ? "Message" : name, "template": words, "position": position.rawValue])
        if let id = store.showSetup.messages.last?.id { run("select_message", ["message_id": id]) }
    }
}

/// Saved messages: the list on the left, the chosen one on the right to fill in and show. New, Edit and Delete sit
/// at the top.
private struct SavedMessagesPanel: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var workspace = ShowWorkspace.shared
    @ObservedObject private var choices = ScreenChoices.shared
    let run: DeskRun

    private var selected: MessageTemplate? {
        store.showSetup.messages.first { $0.id == choices.selectedMessageID } ?? store.showSetup.messages.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if let message = selected {
                HStack(alignment: .top, spacing: 12) {
                    list.frame(minWidth: 110, idealWidth: 200, maxWidth: 200)
                    DeskRule(vertical: true)
                    detail(message)
                }
            } else {
                Text("Saved messages keep their wording and look, and can have blanks to fill in at show time, such as a parent page with the child's name. Press New to make one.")
                    .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "text.bubble").foregroundStyle(Desk.accent)
            Text("Saved messages").font(Desk.font(size: 13, weight: .semibold))
            Spacer()
            if editable(store) {
                Button { makeNew() } label: { Label("New", systemImage: "plus") }.buttonStyle(DeskControl())
                    .help("Make a saved message and open it to write its words and look")
                if let message = selected {
                    Button { run("open_show_editor", ["kind": "message", "id": message.id]) } label: { Label("Edit", systemImage: "pencil") }
                        .buttonStyle(DeskControl()).help("Change " + message.name + "'s words, blanks and look")
                    Button { run("delete_message", ["message_id": message.id]) } label: { Image(systemName: "trash") }
                        .buttonStyle(DeskIconButton(tint: Desk.live)).deskIcon("Delete " + message.name)
                }
            }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 3) {
                ForEach(store.showSetup.messages) { message in row(message) }
            }
        }
    }

    private func row(_ message: MessageTemplate) -> some View {
        let showing = store.outputs.contains { $0.channels?.messageID == message.id }
        return Button { run("select_message", ["message_id": message.id]) } label: {
            HStack(spacing: 8) {
                Circle().fill(showing ? Desk.live : .clear).frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 1) {
                    Text(message.name).font(Desk.font(size: 12, weight: .semibold)).lineLimit(1)
                    Text(message.template).font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if showing { Text("ON").font(Desk.font(size: 9, weight: .bold)).foregroundStyle(Desk.live) }
            }
            .padding(.horizontal, 8).padding(.vertical, 5).contentShape(Rectangle())
        }
        .buttonStyle(DeskRowButton(selected: selected?.id == message.id))
        .accessibilityValue(showing ? "Showing" : "")
    }

    private func detail(_ message: MessageTemplate) -> some View {
        let values = workspace.messageValues[message.id] ?? [:]
        return VStack(alignment: .leading, spacing: 7) {
            Text(message.fields.isEmpty ? "Ready to show" : "Fill in the blanks, then press Show")
                .font(Desk.font(size: 11, weight: .semibold)).foregroundStyle(Desk.secondary)
            if !message.fields.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 8)], alignment: .leading, spacing: 6) {
                    ForEach(message.fields, id: \.name) { field in
                        HStack(spacing: 8) {
                            Text(field.name).font(Desk.font(size: 12, weight: .medium))
                            // Saved as each letter is typed, so the preview below fills in as you type.
                            TextField(field.start.isEmpty ? field.name : field.start, text: Binding(get: { values[field.name] ?? "" }, set: { text in
                                var next = workspace.messageValues[message.id] ?? [:]; next[field.name] = text
                                run("set_message_blanks", ["message_id": message.id, "values": next])
                            }))
                            .textFieldStyle(.plain).font(Desk.font(size: 12)).deskField()
                        }
                    }
                }
            }
            Text(message.filled(values))
                .font(Desk.font(size: 12.5, weight: message.style.bold ? .semibold : .regular))
                .foregroundStyle(Color(slideHex: message.style.textColor))
                .lineLimit(2).padding(.horizontal, 10).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(slideHex: message.style.backgroundColor).opacity(max(0.35, message.style.backgroundOpacity)), in: Desk.rounded(8))
            HStack(spacing: 6) {
                Button("Show") { run("show_message", ["message_id": message.id, "values": values]) }.buttonStyle(DeskControl(primary: true))
                Menu("Show on…") {
                    ForEach(store.outputs) { output in Button(output.name) { run("show_message", ["message_id": message.id, "values": values, "output_id": output.id]) } }
                }.macMenuStyle().fixedSize()
                Button("Hide") { run("hide_message", [:]) }.buttonStyle(DeskControl()).disabled(!store.outputs.contains { $0.channels?.message != nil })
                Spacer()
            }
        }
    }

    /// A new message gets its own name, so several new ones never share one.
    private func makeNew() {
        let names = Set(store.showSetup.messages.map(\.name))
        var name = "New message", number = 2
        while names.contains(name) { name = "New message \(number)"; number += 1 }
        run("create_message", ["name": name, "template": "{Name}, please come to the kids check-in"])
        if let id = store.showSetup.messages.last?.id {
            run("select_message", ["message_id": id])
            run("open_show_editor", ["kind": "message", "id": id])
        }
    }
}

/// The New overlay placeholder, the same size as an overlay's card. It offers the starting designs, each
/// pictured, then opens the new overlay straight in the theme editor.
private struct NewOverlayTile: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    @ObservedObject private var workspace = ShowWorkspace.shared

    private static let starts: [(style: String, name: String, title: String, detail: String, text: String)] = [
        ("blank", "Overlay", "Blank", "An empty canvas to design from scratch", ""),
        ("banner", "Banner", "Banner", "A bar across the bottom", "Welcome"),
        ("corner", "Corner", "Corner card", "A small card at the top right", "Live"),
        ("fullscreen", "Title card", "Title card", "A centered title", "Welcome home")
    ]

    var body: some View {
        Button { run("show_overlay_starts", ["visible": true]) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "plus").font(.system(size: 20, weight: .medium))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .aspectRatio(16.0 / 9, contentMode: .fit)
                    .background(.white.opacity(0.03), in: Desk.rounded(8))
                    .overlay { Desk.rounded(8).strokeBorder(Desk.edge, style: StrokeStyle(lineWidth: 1, dash: [5, 4])) }
                Text("New overlay").font(Desk.font(size: 12, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(Desk.secondary).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New overlay")
        .help("Make an overlay from a starting design")
        .popover(isPresented: Binding(get: { workspace.overlayStartsOpen }, set: { if !$0, workspace.overlayStartsOpen { run("show_overlay_starts", ["visible": false]) } }), arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Start from").font(Desk.font(size: 11, weight: .semibold)).foregroundStyle(Desk.secondary).padding(.horizontal, 6)
                ForEach(Self.starts, id: \.style) { start in
                    Button {
                        run("show_overlay_starts", ["visible": false])
                        var fields: JSONRecord = ["name": start.name, "style": start.style]
                        if !start.text.isEmpty { fields["text"] = start.text }
                        run("create_overlay", fields)
                        // A new overlay opens straight in the full editor; its quick settings stay one click away.
                        if let id = store.showSetup.overlays.last?.id { run("open_overlay_design", ["overlay_id": id]) }
                    } label: {
                        HStack(spacing: 10) {
                            picture(start.style)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(start.title).font(Desk.font(size: 12.5, weight: .semibold))
                                Text(start.detail).font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(6).contentShape(Rectangle())
                    }.buttonStyle(DeskRowButton(radius: 8))
                }
            }
            .padding(8).frame(width: 270)
        }
    }

    /// The starting design drawn small, as it will sit on the screen.
    private func picture(_ style: String) -> some View {
        ZStack {
            TransparencyPattern()
            GeometryReader { box in
                let w = box.size.width, h = box.size.height
                switch style {
                case "blank":
                    Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.7)).position(x: w / 2, y: h / 2)
                case "banner":
                    Rectangle().fill(.white.opacity(0.78)).frame(width: w, height: h * 0.22).position(x: w / 2, y: h * 0.84)
                    Rectangle().fill(Desk.accent).frame(width: w, height: 1.5).position(x: w / 2, y: h * 0.73)
                case "corner":
                    RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.78)).frame(width: w * 0.36, height: h * 0.22).position(x: w * 0.78, y: h * 0.2)
                default:
                    RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.78)).frame(width: w * 0.6, height: h * 0.3).position(x: w / 2, y: h / 2)
                }
            }
        }
        .frame(width: 64, height: 36).clipShape(Desk.rounded(5))
        .overlay { Desk.rounded(5).strokeBorder(Desk.edge, lineWidth: 1) }
    }
}

struct MessageEditor: View {
    @ObservedObject var store: StudioStore
    let message: MessageTemplate
    let run: DeskRun

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                CommitField(prompt: "Name", value: message.name, width: 240) { update(["name": $0]) }
                SettingRow(title: "Words", detail: "Blanks in braces: {Name}. Start one filled with {Room=Room 4}. {time}, {date} and {timer:Name} fill themselves.") { EmptyView() }
                CommitField(prompt: "{Name}, please come to the kids check-in", value: message.template) { update(["template": $0]) }
                SettingRow(title: "Position") {
                    Picker("", selection: Binding(get: { message.style.position.rawValue }, set: { update(["position": $0]) })) {
                        Text("Bottom").tag("bottom"); Text("Top").tag("top"); Text("Center").tag("center"); Text("Banner").tag("banner")
                    }.pickerStyle(.segmented).frame(width: 280)
                }
                SettingRow(title: "Text color") { SwatchPicker(selected: message.style.textColor, colors: ["#FFFFFF", "#FFD60A", "#000000", "#FF453A", "#64D2FF"]) { update(["text_color": $0]) } }
                SettingRow(title: "Background") { SwatchPicker(selected: message.style.backgroundColor, colors: ["#000000", "#0A84FF", "#FF453A", "#30D158", "#1C1C1E"]) { update(["background_color": $0]) } }
                SettingRow(title: "Background opacity") { Slider(value: Binding(get: { message.style.backgroundOpacity }, set: { update(["background_opacity": $0]) }), in: 0...1).frame(width: 180) }
                SettingRow(title: "Text size") { NumberField(value: message.style.fontSize) { update(["font_size": max(16, min(200, $0))]) } }
                SettingRow(title: "Bold") { Toggle("", isOn: Binding(get: { message.style.bold }, set: { update(["bold": $0]) })).labelsHidden() }
                SettingRow(title: "Scroll like a ticker", detail: "For the banner position.") { Toggle("", isOn: Binding(get: { message.style.scrolls }, set: { update(["scrolls": $0]) })).labelsHidden() }
                SettingRow(title: "Hide by itself after", detail: "0 keeps it up until hidden.") {
                    HStack { NumberField(value: message.autoHideSeconds ?? 0) { update(["auto_hide_seconds": $0]) }; Text("sec") }
                }
                HStack {
                    Spacer()
                    Button("Delete message", role: .destructive) { run("delete_message", ["message_id": message.id]); run("close_show_editor", [:]) }.buttonStyle(DeskControl())
                }
            }.padding(.horizontal, 14).padding(.bottom, 14)
        }
    }

    private func update(_ fields: JSONRecord) {
        var args = fields
        args["message_id"] = message.id
        run("update_message", args)
    }
}

// MARK: Overlays

struct OverlaysTab: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var workspace = ShowWorkspace.shared
    let run: DeskRun

    var body: some View {
        if case .overlay(let id)? = workspace.editor, let overlay = store.showSetup.overlays.first(where: { $0.id == id }) {
            OverlaySettings(store: store, overlay: overlay, run: run)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10)], spacing: 10) {
                    ForEach(store.showSetup.overlays) { overlay in OverlayTile(store: store, overlay: overlay, run: run) }
                    if editable(store) { NewOverlayTile(store: store, run: run) }
                }.padding(.horizontal, 12).padding(.bottom, 12)
            }
        }
    }
}

/// One overlay as a small picture that shows or hides it, in the Controls drawer and on iPhone's Controls page.
struct OverlayTile: View {
    @ObservedObject var store: StudioStore
    let overlay: OverlayDesign
    let run: DeskRun
    @ObservedObject private var keys = KeyMappings.shared

    var body: some View {
        let up = store.outputs.contains { $0.channels?.overlays?.contains { $0.overlayID == overlay.id } == true }
        let layout = store.presentationThemes.first { $0.id == overlay.layoutID }
        return Button { run("toggle_overlay", ["overlay_id": overlay.id]) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    TransparencyPattern()
                    if let layout { SlideCanvas(slide: layout.editorSlide, hideBackdrop: true).environment(\.slideObjectMedia, layout.media) }
                }
                .aspectRatio(16.0 / 9, contentMode: .fit).clipShape(Desk.rounded(8))
                .overlay { Desk.rounded(8).strokeBorder(up ? Desk.live : Desk.edge, lineWidth: up ? 2 : 1) }
                HStack {
                    Text(overlay.name).font(Desk.font(size: 12, weight: .semibold)).lineLimit(1)
                    Spacer()
                    if let mapped = keys.key(for: "overlay.\(overlay.id)") { MappedKeyLabel(key: mapped) }
                    if up { DeskPill(text: "On", color: Desk.live) }
                    if let seconds = overlay.autoClearSeconds { Text("\(Int(seconds))s").font(Desk.font(size: 10)).foregroundStyle(Desk.secondary) }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel((up ? "Hide " : "Show ") + overlay.name)
        .contextMenu { if editable(store) { options(overlay) } }
        .overlay(alignment: .topTrailing) {
            if editable(store) {
                Menu { options(overlay) } label: {
#if os(macOS)
                    Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold)).frame(width: 24, height: 20)
                        .background(.black.opacity(0.55), in: Capsule())
#else
                    MacMenuTitle(nil, systemImage: "ellipsis")
#endif
                }
                .macMenuStyle().menuIndicator(.hidden).fixedSize().padding(5)
                .deskIcon("Options for " + overlay.name)
            }
        }
    }

    @ViewBuilder private func options(_ overlay: OverlayDesign) -> some View {
        Button { run("open_overlay_design", ["overlay_id": overlay.id]) } label: { MenuPictureLabel("Edit design…", systemImage: "paintbrush") }
        Button { run("open_show_editor", ["kind": "overlay", "id": overlay.id]) } label: { MenuPictureLabel("Settings…", systemImage: "slider.horizontal.3") }
        Divider()
        Button(role: .destructive) { run("delete_overlay", ["overlay_id": overlay.id]) } label: { MenuPictureLabel("Delete", systemImage: "trash") }
    }
}

struct OverlaySettings: View {
    @ObservedObject var store: StudioStore
    let overlay: OverlayDesign
    let run: DeskRun

    private var up: Bool { store.outputs.contains { $0.channels?.overlays?.contains { $0.overlayID == overlay.id } == true } }
    private var groups: [ShowGroup] { store.showSetup.overlayGroups.filter { $0.itemIDs.contains(overlay.id) } }

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 14) {
                // The design as it sits on the screen, with the buttons that act on it.
                VStack(alignment: .leading, spacing: 8) {
                    ZStack {
                        TransparencyPattern()
                        if let layout = store.presentationThemes.first(where: { $0.id == overlay.layoutID }) {
                            SlideCanvas(slide: layout.editorSlide, hideBackdrop: true).environment(\.slideObjectMedia, layout.media)
                        }
                    }
                    .aspectRatio(16.0 / 9, contentMode: .fit)
                    .deskPreviewFrame(ring: up ? Desk.live : nil, emphasized: up)
                    HStack(spacing: 6) {
                        Button(up ? "Hide" : "Show") { run("toggle_overlay", ["overlay_id": overlay.id]) }
                            .buttonStyle(DeskControl(primary: !up))
                        Button { run("open_overlay_design", ["overlay_id": overlay.id]) } label: { Label("Edit design", systemImage: "paintbrush") }
                            .buttonStyle(DeskControl())
                        Spacer(minLength: 0)
                        if up { DeskPill(text: "On screen", color: Desk.live) }
                    }
                }
                .frame(width: 240)
                VStack(alignment: .leading, spacing: 10) {
                    CommitField(prompt: "Name", value: overlay.name) { run("update_overlay", ["overlay_id": overlay.id, "name": $0]) }
                    SettingRow(title: "Take itself down", detail: overlay.autoClearSeconds == nil ? "Stays up until it is cleared." : "After it has been up this long.") {
                        HStack(spacing: 6) {
                            if let seconds = overlay.autoClearSeconds {
                                NumberField(value: seconds, width: 48, whole: false) { run("update_overlay", ["overlay_id": overlay.id, "auto_clear_seconds": max(0.5, $0)]) }
                                Text("sec").font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary)
                            }
                            Toggle("Take itself down", isOn: Binding(get: { overlay.autoClearSeconds != nil },
                                                                    set: { run("update_overlay", ["overlay_id": overlay.id, "auto_clear_seconds": $0 ? 10 : 0]) })).labelsHidden()
                        }
                    }
                    DeskRule()
                    SettingRow(title: "One at a time in its groups", detail: "Showing it takes down the other overlays in its groups.") {
                        Toggle("One at a time in its groups", isOn: Binding(get: { overlay.exclusive }, set: { run("update_overlay", ["overlay_id": overlay.id, "exclusive": $0]) })).labelsHidden()
                    }
                    DeskRule()
                    SettingRow(title: "Groups", detail: groups.isEmpty ? "Not in a group." : nil) {
                        Menu {
                            ForEach(store.showSetup.overlayGroups) { group in
                                MenuCheckChoice(title: group.name, checked: group.itemIDs.contains(overlay.id)) { toggle(group) }
                            }
                            Divider()
                            Button("New group…") {
                                run("set_overlay_groups", ["groups": store.showSetup.overlayGroups.map(\.record) + [["name": "Group \(store.showSetup.overlayGroups.count + 1)", "item_ids": [overlay.id]]]])
                            }
                        } label: {
                            Text(groups.map(\.name).joined(separator: ", ").ifEmpty("Add to group")).font(Desk.font(size: 12))
                        }
                        .macMenuStyle().fixedSize()
                    }
                    HStack {
                        Spacer()
                        Button("Delete overlay", role: .destructive) { run("delete_overlay", ["overlay_id": overlay.id]); run("close_show_editor", [:]) }
                            .buttonStyle(DeskControl())
                    }
                }
                .deskCard(padding: 12)
            }
            .padding(.horizontal, 12).padding(.bottom, 12)
        }
    }

    private func toggle(_ group: ShowGroup) {
        run("set_overlay_groups", ["groups": store.showSetup.overlayGroups.map { entry -> JSONRecord in
            var record = entry.record
            if entry.id == group.id { record["item_ids"] = entry.itemIDs.contains(overlay.id) ? entry.itemIDs.filter { $0 != overlay.id } : entry.itemIDs + [overlay.id] }
            return record
        }])
    }
}

extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}

