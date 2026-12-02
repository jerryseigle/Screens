import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The controls drawer under the slides: macro buttons, timers, messages, overlays and music, each one click from
/// running during a service, with its editor a click away.
struct ControlsDrawer: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var workspace = ShowWorkspace.shared
    let run: DeskRun
    var compact = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    ForEach(ShowWorkspace.Tab.allCases) { tab in
                        DeskTab(title: tab.title, symbol: tab.symbol, active: workspace.tab == tab, identifier: "controls-tab-" + tab.rawValue) {
                            run("show_controls_drawer", ["visible": true, "tab": tab.rawValue])
                        }
                    }
                }.deskTabTrack()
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
                case .overlays: OverlaysTab(store: store, run: run)
                case .music: MusicTab(store: store, run: run)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

@MainActor private func editable(_ store: StudioStore) -> Bool { ShowWorkspace.shared.allows(.macros, in: store) && !ShowWorkspace.shared.showModeActive }

// MARK: Macros

struct MacrosTab: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var workspace = ShowWorkspace.shared
    @ObservedObject private var automation = ShowAutomation.shared
    let run: DeskRun
    var tileHeight: CGFloat = 64

    var body: some View {
        if case .macro(let id)? = workspace.editor, let macro = store.showSetup.macros.first(where: { $0.id == id }) {
            MacroEditor(store: store, macro: macro, run: run)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8)], spacing: 8) {
                    ForEach(store.showSetup.macros) { macro in tile(macro) }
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

    private func tile(_ macro: ShowMacro) -> some View {
        let lit = store.showLive.momentMacroID == macro.id
        let running = automation.running.contains { $0.macroID == macro.id }
        let color = Color(slideHex: macro.color)
        return Button { run("run_macro", ["macro_id": macro.id]) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: macro.symbol ?? "bolt.fill").font(Desk.font(size: 14, weight: .semibold))
                    Spacer()
                    if let key = macro.key { Text("\(key)").font(Desk.font(size: 10, weight: .bold)).padding(.horizontal, 5).padding(.vertical, 1).background(.black.opacity(0.25), in: Capsule()) }
                }
                Text(macro.name).font(Desk.font(size: 12.5, weight: .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(10).frame(maxWidth: .infinity, minHeight: tileHeight, alignment: .topLeading)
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
    private var showingServiceTimes: Bool { choices.serviceTimesOpen }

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
                            } label: { Label("New timer", systemImage: "plus") }.menuStyle(.borderlessButton).fixedSize()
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
                } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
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
    let run: DeskRun
    @ObservedObject private var choices = ScreenChoices.shared
    private var selected: String? { choices.selectedMessageID }

    var body: some View {
        if case .message(let id)? = workspace.editor, let message = store.showSetup.messages.first(where: { $0.id == id }), editable(store) {
            MessageEditor(store: store, message: message, run: run)
        } else {
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(store.showSetup.messages) { message in
                            let showing = store.outputs.contains { $0.channels?.messageID == message.id }
                            Button { run("select_message", ["message_id": message.id]) } label: {
                                HStack {
                                    Circle().fill(showing ? Desk.live : .clear).frame(width: 7, height: 7)
                                    Text(message.name).font(Desk.font(size: 12.5, weight: .medium)).lineLimit(1)
                                    Spacer()
                                }.padding(.horizontal, 8).padding(.vertical, 6)
                            }.buttonStyle(DeskRowButton(selected: selected == message.id))
                        }
                        if editable(store) {
                            Button { run("create_message", ["name": "Parent page", "template": "{Name}, please come to the kids check-in"]) } label: { Label("New message", systemImage: "plus") }
                                .buttonStyle(DeskControl()).padding(.top, 4)
                        }
                    }.padding(.horizontal, 10)
                }.frame(width: 220)
                DeskRule(vertical: true)
                if let message = store.showSetup.messages.first(where: { $0.id == (selected ?? store.showSetup.messages.first?.id) }) {
                    fill(message)
                } else {
                    Text("Messages show words over the slides, such as a parent page with the child's name filled in at the time.").font(Desk.font(size: 12)).foregroundStyle(Desk.secondary).padding(14)
                }
            }
        }
    }

    private func fill(_ message: MessageTemplate) -> some View {
        let values = workspace.messageValues[message.id] ?? [:]
        return ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(message.name).font(Desk.font(size: 14, weight: .semibold))
                    Spacer()
                    if editable(store) { Button("Edit…") { run("open_show_editor", ["kind": "message", "id": message.id]) }.buttonStyle(DeskControl()) }
                }
                ForEach(message.fields, id: \.name) { field in
                    SettingRow(title: field.name) {
                        CommitField(prompt: field.start.isEmpty ? field.name : field.start, value: values[field.name] ?? "", width: 240) { text in
                            var next = values; next[field.name] = text
                            run("set_message_blanks", ["message_id": message.id, "values": next])
                        }
                    }
                }
                Text(message.filled(values)).font(Desk.font(size: 12)).foregroundStyle(Desk.secondary).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.05), in: Desk.rounded(8))
                HStack {
                    Button("Show") { run("show_message", ["message_id": message.id, "values": values]) }.buttonStyle(DeskControl(primary: true))
                    Menu("Show on…") {
                        ForEach(store.outputs) { output in Button(output.name) { run("show_message", ["message_id": message.id, "values": values, "output_id": output.id]) } }
                    }.menuStyle(.borderlessButton).fixedSize()
                    Button("Hide") { run("hide_message", [:]) }.buttonStyle(DeskControl())
                }
            }.padding(14)
        }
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
                    ForEach(store.showSetup.overlays) { overlay in tile(overlay) }
                    if editable(store) {
                        Menu {
                            Button("Banner") { run("create_overlay", ["name": "Banner", "style": "banner", "text": "Welcome"]) }
                            Button("Corner card") { run("create_overlay", ["name": "Corner", "style": "corner", "text": "Live"]) }
                            Button("Title card") { run("create_overlay", ["name": "Title card", "style": "fullscreen", "text": "Welcome home"]) }
                        } label: {
                            Label("New overlay", systemImage: "plus").font(Desk.font(size: 12, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 96)
                        }.menuStyle(.borderlessButton)
                            .overlay { Desk.rounded(12).strokeBorder(Desk.edge, style: StrokeStyle(lineWidth: 1, dash: [4, 3])).allowsHitTesting(false) }
                    }
                }.padding(.horizontal, 12).padding(.bottom, 12)
            }
        }
    }

    private func tile(_ overlay: OverlayDesign) -> some View {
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
                    if up { DeskPill(text: "On", color: Desk.live) }
                    if let seconds = overlay.autoClearSeconds { Text("\(Int(seconds))s").font(Desk.font(size: 10)).foregroundStyle(Desk.secondary) }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel((up ? "Hide " : "Show ") + overlay.name)
        .contextMenu {
            if editable(store) {
                Button("Edit design…") {
                    run("select_presentation_theme", ["theme_id": overlay.layoutID])
                    run("open_workspace_view", ["view": "themes"])
                }
                Button("Settings…") { run("open_show_editor", ["kind": "overlay", "id": overlay.id]) }
                Divider()
                Button("Delete", role: .destructive) { run("delete_overlay", ["overlay_id": overlay.id]) }
            }
        }
    }
}

struct OverlaySettings: View {
    @ObservedObject var store: StudioStore
    let overlay: OverlayDesign
    let run: DeskRun

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                CommitField(prompt: "Name", value: overlay.name, width: 240) { run("update_overlay", ["overlay_id": overlay.id, "name": $0]) }
                SettingRow(title: "Take itself down after", detail: "0 keeps it up until it is cleared.") {
                    HStack { NumberField(value: overlay.autoClearSeconds ?? 0, whole: false) { run("update_overlay", ["overlay_id": overlay.id, "auto_clear_seconds": $0]) }; Text("sec") }
                }
                SettingRow(title: "Only one in its group at a time", detail: "Showing it takes down the other overlays in its groups.") {
                    Toggle("", isOn: Binding(get: { overlay.exclusive }, set: { run("update_overlay", ["overlay_id": overlay.id, "exclusive": $0]) })).labelsHidden()
                }
                SettingRow(title: "Groups") {
                    Menu(store.showSetup.overlayGroups.filter { $0.itemIDs.contains(overlay.id) }.map(\.name).joined(separator: ", ").ifEmpty("None")) {
                        ForEach(store.showSetup.overlayGroups) { group in
                            MenuCheckChoice(title: group.name, checked: group.itemIDs.contains(overlay.id)) { toggle(group) }
                        }
                        Button("New group…") {
                            run("set_overlay_groups", ["groups": store.showSetup.overlayGroups.map(\.record) + [["name": "Group \(store.showSetup.overlayGroups.count + 1)", "item_ids": [overlay.id]]]])
                        }
                    }.menuStyle(.borderlessButton).fixedSize()
                }
                HStack {
                    Button("Edit design…") { run("select_presentation_theme", ["theme_id": overlay.layoutID]); run("open_workspace_view", ["view": "themes"]) }.buttonStyle(DeskControl(primary: true))
                    Spacer()
                    Button("Delete overlay", role: .destructive) { run("delete_overlay", ["overlay_id": overlay.id]); run("close_show_editor", [:]) }.buttonStyle(DeskControl())
                }
            }.padding(.horizontal, 14).padding(.bottom, 14)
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

// MARK: Music

struct MusicTab: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var workspace = ShowWorkspace.shared
    let run: DeskRun

    var body: some View {
        if case .musicPlaylist(let id)? = workspace.editor, let playlist = store.showSetup.musicPlaylists.first(where: { $0.id == id }) {
            PlaylistEditor(store: store, playlist: playlist, run: run)
        } else {
            VStack(spacing: 8) {
                nowPlaying
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(store.showSetup.musicPlaylists) { playlist in
                            HStack {
                                Button { run("play_music_playlist", ["playlist_id": playlist.id]) } label: { Image(systemName: player.playlistID == playlist.id && player.playing ? "speaker.wave.2.fill" : "play.fill") }
                                    .buttonStyle(DeskIconButton(size: 28, tint: Desk.next)).deskIcon("Play " + playlist.name)
                                Text(playlist.name).font(Desk.font(size: 12.5, weight: .semibold))
                                Text("\(playlist.trackIDs.count) tracks" + (playlist.shuffle ? " · shuffle" : "")).font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary)
                                Spacer()
                                if editable(store) {
                                    Button("Edit…") { run("open_show_editor", ["kind": "music_playlist", "id": playlist.id]) }.buttonStyle(DeskControl())
                                }
                            }.padding(.horizontal, 10).padding(.vertical, 5).background(.white.opacity(0.045), in: Desk.rounded(9))
                        }
                        if editable(store) {
                            HStack {
                                Button { run("create_music_playlist", ["name": "Walk-in"]) } label: { Label("New playlist", systemImage: "plus") }.buttonStyle(DeskControl())
                                Spacer()
                            }
                        }
                    }.padding(.horizontal, 12).padding(.bottom, 12)
                }
            }
        }
    }

    private var nowPlaying: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(player.trackName ?? "No music playing").font(Desk.font(size: 12.5, weight: .semibold)).lineLimit(1)
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    ProgressView(value: player.duration > 0 ? min(1, player.elapsed / player.duration) : 0).tint(Desk.accent).frame(width: 200)
                }
            }
            LevelMeter(left: player.levels.left, right: player.levels.right)
            Spacer()
            Button { run(player.playing ? "pause_music" : "resume_music", [:]) } label: { Image(systemName: player.playing ? "pause.fill" : "play.fill") }.buttonStyle(DeskIconButton(size: 30)).deskIcon(player.playing ? "Pause music" : "Resume music")
            Button { run("next_music_track", [:]) } label: { Image(systemName: "forward.fill") }.buttonStyle(DeskIconButton(size: 30)).deskIcon("Next track")
            Button("Fade out") { run("fade_out_music", ["seconds": 4]) }.buttonStyle(DeskControl())
            Button { run("stop_music", [:]) } label: { Image(systemName: "stop.fill") }.buttonStyle(DeskIconButton(size: 30, tint: Desk.live)).deskIcon("Stop music")
        }
        .padding(.horizontal, 12).padding(.vertical, 8).background(.white.opacity(0.06), in: Desk.rounded(10)).padding(.horizontal, 12)
    }
}

/// A stereo peak meter.
struct LevelMeter: View {
    let left: Float
    let right: Float
    var body: some View {
        VStack(spacing: 2) {
            bar(left)
            bar(right)
        }.frame(width: 90).accessibilityLabel("Music level")
    }
    private func bar(_ value: Float) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.08))
                Capsule().fill(LinearGradient(colors: [.green, .yellow, .red], startPoint: .leading, endPoint: .trailing))
                    .frame(width: geometry.size.width * CGFloat(min(1, max(0, value))))
            }
        }.frame(height: 4)
    }
}

struct PlaylistEditor: View {
    @ObservedObject var store: StudioStore
    let playlist: MusicPlaylist
    let run: DeskRun

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                CommitField(prompt: "Name", value: playlist.name, width: 240) { update(["name": $0]) }
                HStack(spacing: 16) {
                    Toggle("Shuffle", isOn: Binding(get: { playlist.shuffle }, set: { update(["shuffle": $0]) }))
                    Toggle("Loop", isOn: Binding(get: { playlist.loop }, set: { update(["loop": $0]) }))
                    HStack { Text("Crossfade"); NumberField(value: playlist.crossfade, width: 44, whole: false) { update(["crossfade": max(0, min(20, $0))]) }; Text("sec") }
                    HStack { Text("Volume"); Slider(value: Binding(get: { playlist.volume }, set: { update(["volume": $0]) }), in: 0...1).frame(width: 120) }
                }.font(Desk.font(size: 12))
                SectionCaption(label: "Tracks")
                ForEach(Array(playlist.trackIDs.enumerated()), id: \.offset) { index, id in
                    let track = store.showSetup.audio.tracks.first { $0.id == id }
                    HStack {
                        Text("\(index + 1)").font(Desk.font(size: 10.5)).foregroundStyle(Desk.quiet).frame(width: 18)
                        Text(track?.name ?? "Missing track").font(Desk.font(size: 12))
                        if let artist = track?.artist { Text(artist).font(Desk.font(size: 11)).foregroundStyle(Desk.secondary) }
                        Spacer()
                        Text(TimerClock.text(track?.duration ?? 0, format: .automatic)).font(Desk.font(size: 11)).monospacedDigit().foregroundStyle(Desk.secondary)
                        Button { run("play_music_playlist", ["playlist_id": playlist.id, "track_id": id]) } label: { Image(systemName: "play.fill") }.buttonStyle(DeskIconButton(size: 22))
                        Button { update(["track_ids": playlist.trackIDs.enumerated().filter { $0.offset != index }.map(\.element)]) } label: { Image(systemName: "minus.circle") }.buttonStyle(DeskIconButton(size: 22, tint: Desk.live))
                    }
                }
                HStack {
                    Button { addFiles() } label: { Label("Add songs…", systemImage: "plus") }.buttonStyle(DeskControl(primary: true))
                    Menu("Add from library") {
                        ForEach(store.showSetup.audio.tracks.filter { !playlist.trackIDs.contains($0.id) }) { track in
                            Button(track.name) { update(["track_ids": playlist.trackIDs + [track.id]]) }
                        }
                    }.menuStyle(.borderlessButton).fixedSize()
                    Spacer()
                    Button("Delete playlist", role: .destructive) { run("delete_music_playlist", ["playlist_id": playlist.id]); run("close_show_editor", [:]) }.buttonStyle(DeskControl())
                }
            }.padding(.horizontal, 14).padding(.bottom, 14)
        }
    }

    private func update(_ fields: JSONRecord) {
        var args = fields
        args["playlist_id"] = playlist.id
        run("update_music_playlist", args)
    }

    private func addFiles() {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.audio]
        guard panel.runModal() == .OK else { return }
        let paths = panel.urls.map(\.path)
        Task { _ = try? await ScreensSession.store.performAsync("add_music_files", ["paths": paths, "playlist_id": playlist.id]) }
        #endif
    }
}
