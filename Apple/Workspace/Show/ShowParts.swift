import SwiftUI

/// A labeled row on a settings card: the setting's name and help on the left, its control on the right.
struct SettingRow<Control: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder let control: () -> Control

    var body: some View {
        Group {
            if PhoneLayout.isPhone {
                PhoneRowLayout { name; HStack { control().settingSwitch() } }
            } else {
                HStack(alignment: .center, spacing: 12) {
                    name
                    Spacer(minLength: 8)
                    control().settingSwitch().controlSize(.small)
                }
            }
        }
        .padding(.vertical, 3)
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Desk.font(size: PhoneLayout.isPhone ? 15 : 12.5, weight: .medium))
            if let detail {
                Text(detail).font(Desk.font(size: PhoneLayout.isPhone ? 13 : 11)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension View {
    /// A setting's switch. On iPhone and iPad it names its own color, because Settings gives its buttons white words
    /// and a switch that is on would take that white and hide its knob.
    @ViewBuilder func settingSwitch() -> some View {
#if os(macOS)
        toggleStyle(.switch)
#else
        toggleStyle(SwitchToggleStyle(tint: Desk.accent))
#endif
    }

    /// The width of a choice in a setting. Under its name on an iPhone, it starts where the name does.
    func choiceWidth(_ width: CGFloat) -> some View {
        frame(width: width, alignment: PhoneLayout.isPhone ? .leading : .center)
    }
}

/// A text field that saves when the operator presses Return or leaves it, so each keystroke is not an undo step.
struct CommitField: View {
    let prompt: String
    let value: String
    var width: CGFloat? = nil
    var monospaced = false
    let commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(prompt, text: $text)
            .textFieldStyle(.plain).font(Desk.font(size: 12, design: monospaced ? .monospaced : nil))
            .deskField().frame(width: width)
            .focused($focused)
            .onAppear { text = value }
            .onChange(of: value) { _, new in if !focused { text = new } }
            .onSubmit { if text != value { commit(text) } }
            .onChange(of: focused) { _, now in if !now, text != value { commit(text) } }
    }
}

/// A number field with the same save-on-Return behavior.
struct NumberField: View {
    let value: Double
    var width: CGFloat = 64
    var whole = true
    let commit: (Double) -> Void

    var body: some View {
        CommitField(prompt: "0", value: whole ? String(Int(value)) : value.formatted(.number.precision(.fractionLength(0...2))), width: width) { text in
            if let number = Double(text.replacingOccurrences(of: ",", with: "")) { commit(number) }
        }
    }
}

/// A row of color swatches for buttons and messages.
struct SwatchPicker: View {
    let selected: String
    var colors = ["#0A84FF", "#30D158", "#FF9F0A", "#FF453A", "#BF5AF2", "#64D2FF", "#FFD60A", "#8E8E93"]
    let choose: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(colors, id: \.self) { color in
                Button { choose(color) } label: {
                    Circle().fill(Color(slideHex: color)).frame(width: 18, height: 18)
                        .overlay { Circle().strokeBorder(.white, lineWidth: selected.uppercased() == color ? 2 : 0) }
                }
                .buttonStyle(.plain).deskIcon("Color " + color)
            }
        }
    }
}

/// The steps of a macro, slide action, timer cue or mapping, read like a run sheet, with a composer for new steps.
/// `list` names the list for the composer commands: macro:ID, slide:ID, timer_cue:TIMER/CUE or mapping:ID.
struct StepListEditor: View {
    @ObservedObject var store: StudioStore
    let list: String
    let steps: [ShowAction]
    let save: ([ShowAction]) -> Void
    @ObservedObject private var choices = ScreenChoices.shared
    private var composing: Bool { choices.composer?.list == list }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if steps.isEmpty {
                Text("No steps yet. Add the first one.").font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary)
            }
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                HStack(spacing: 8) {
                    Text("\(index + 1)").font(Desk.font(size: 10.5, weight: .bold)).monospacedDigit().foregroundStyle(Desk.quiet).frame(width: 16)
                    Image(systemName: ActionCatalog.symbol(step)).font(Desk.font(size: 11)).foregroundStyle(Desk.accent).frame(width: 18)
                    Text(ActionCatalog.sentence(step, store: store)).font(Desk.font(size: 12)).lineLimit(2)
                    Spacer(minLength: 4)
                    Button { move(index, by: -1) } label: { Image(systemName: "chevron.up") }.buttonStyle(DeskIconButton(size: 22)).disabled(index == 0).deskIcon("Move step up")
                    Button { move(index, by: 1) } label: { Image(systemName: "chevron.down") }.buttonStyle(DeskIconButton(size: 22)).disabled(index == steps.count - 1).deskIcon("Move step down")
                    Button { var next = steps; next.remove(at: index); save(next) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(DeskIconButton(size: 22, tint: Desk.live)).deskIcon("Remove step")
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(.white.opacity(0.05), in: Desk.rounded(8))
            }
            if composing, let draft = choices.composer {
                StepComposer(store: store, draft: draft)
            } else {
                Button { perform("open_step_composer", ["list": list]) } label: { Label("Add step", systemImage: "plus") }.buttonStyle(DeskControl())
            }
        }
    }

    private func move(_ index: Int, by offset: Int) {
        var next = steps
        next.swapAt(index, index + offset)
        save(next)
    }

    private func perform(_ name: String, _ args: JSONRecord) {
        do { try store.perform(name, args) } catch { ScreenChoices.shared.report("steps", error.localizedDescription) }
    }
}

/// Builds one step: choose what it does, then fill in what it acts on with the right picker. The draft lives in
/// ScreenChoices, and every change goes through set_step_composer.
struct StepComposer: View {
    @ObservedObject var store: StudioStore
    let draft: ScreenChoices.StepDraft
    @ObservedObject private var choices = ScreenChoices.shared

    private var command: String { draft.command }
    private var values: [String: JSONValue] { draft.values }
    private var customJSON: String { draft.customText }
    private var entry: ActionCatalog.Entry? { ActionCatalog.byCommand[command] }

    private func set(_ args: JSONRecord) {
        do { try store.perform("set_step_composer", args) } catch { choices.report("steps", error.localizedDescription) }
    }
    private func setValue(_ key: String, _ value: JSONValue) { set(["values": [key: value.raw]]) }
    private func finish(_ add: Bool) {
        do { try store.perform("finish_step_composer", ["add": add]) } catch { choices.report("steps", error.localizedDescription) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Menu {
                ForEach(Array(Set(ActionCatalog.entries.map(\.category))).sorted(), id: \.self) { category in
                    Section(category) {
                        ForEach(ActionCatalog.entries.filter { $0.category == category }, id: \.command) { option in
                            Button { set(["command": option.command]) } label: { Label(option.title, systemImage: option.symbol) }
                                .labelStyle(.titleAndIcon)
                        }
                    }
                }
                Divider()
                Button("Any command…") { set(["command": ""]) }
            } label: {
                Label(entry?.title ?? (command.isEmpty ? "Any command" : command), systemImage: entry?.symbol ?? "terminal").font(Desk.font(size: 12, weight: .semibold))
            }
            .macMenuStyle().fixedSize()
            fields
            if !choices.notice("steps").isEmpty {
                Text(choices.notice("steps")).font(Desk.font(size: 11)).foregroundStyle(Desk.live)
            }
            HStack {
                Button("Cancel") { finish(false) }.buttonStyle(DeskControl())
                Button("Add") { finish(true) }.buttonStyle(DeskControl(primary: true))
            }
        }
        .padding(10).background(.white.opacity(0.06), in: Desk.rounded(10))
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { if case .string(let text)? = values[key] { text } else { "" } }, set: { setValue(key, .string($0)) })
    }
    private func number(_ key: String) -> Binding<Double> {
        Binding(get: { if case .number(let value)? = values[key] { value } else { 0 } }, set: { setValue(key, .number($0)) })
    }

    private func picker(_ key: String, _ title: String, _ options: [(id: String, name: String)]) -> some View {
        Picker(title, selection: binding(key)) {
            Text("Choose…").tag("")
            ForEach(options, id: \.id) { Text($0.name).tag($0.id) }
        }.font(Desk.font(size: 12)).frame(maxWidth: 320)
    }

    @ViewBuilder private var fields: some View {
        let setup = store.showSetup
        switch command {
        case "":
            CommitField(prompt: "command_name {\"input\": value}", value: customJSON, monospaced: true) { set(["custom_text": $0]) }
        case "step_service_playback":
            picker("action", "Move", [("next_slide", "Next slide"), ("previous_slide", "Previous slide"), ("next_item", "Next presentation"), ("restart_item", "Start of this presentation")])
        case "take_service_slide":
            picker("slide_id", "Slide", store.service.items.flatMap { item in item.slides.map { ($0.id, item.title + " · " + $0.label) } })
        case "go_to_section":
            CommitField(prompt: "Section, such as Chorus", value: binding("section").wrappedValue) { setValue("section", .string($0)) }
        case "clear_output", "clear_output_channel":
            picker("output_id", "Display", store.ownOutputs.map { ($0.id, $0.name) })
            if command == "clear_output_channel" { picker("channel", "Layer", LiveChannel.allCases.map { ($0.rawValue, $0.title) }) }
        case "clear_service_layers":
            Picker("Layer", selection: Binding(get: { if case .array(let list)? = values["channels"], list.count == 1, case .string(let one) = list[0] { one } else { "all" } },
                                                set: { setValue("channels", .array($0 == "all" ? LiveChannel.allCases.map { .string($0.rawValue) } : [.string($0)])) })) {
                Text("Every layer").tag("all")
                ForEach(LiveChannel.allCases) { Text($0.title).tag($0.rawValue) }
            }.frame(maxWidth: 320)
        case "apply_look_preset": picker("preset_id", "Look", store.lookPresets.map { ($0.id, $0.name) })
        case "set_output_stage_layout":
            picker("output_id", "Display", store.ownOutputs.map { ($0.id, $0.name) })
            picker("layout_id", "Stage layout", [("", "Audience picture")] + store.presentationThemes(in: ShowGalleries.stage.id).map { ($0.id, $0.name) })
        case "show_stage_message":
            CommitField(prompt: "Message for the stage", value: binding("text").wrappedValue) { setValue("text", .string($0)) }
        case "start_timer", "stop_timer", "reset_timer": picker("timer_id", "Timer", setup.timers.map { ($0.id, $0.name) })
        case "run_macro": picker("macro_id", "Macro", setup.macros.map { ($0.id, $0.name) })
        case "show_message": picker("message_id", "Message", setup.messages.map { ($0.id, $0.name) })
        case "show_overlay", "hide_overlay", "toggle_overlay": picker("overlay_id", "Overlay", setup.overlays.map { ($0.id, $0.name) })
        case "play_service_media": picker("media_id", "Media", store.service.media.map { ($0.id, $0.name) })
        case "play_music_playlist": picker("playlist_id", "Playlist", setup.musicPlaylists.map { ($0.id, $0.name) })
        case "play_timeline", "rewind_timeline":
            picker("item_id", "Presentation", store.service.items.map { ($0.id, $0.title) })
        case "set_timecode_settings":
            Toggle("Listen for timecode", isOn: Binding(get: { if case .bool(let on)? = values["enabled"] { on } else { true } }, set: { setValue("enabled", .bool($0)) }))
        case "set_show_mode":
            Toggle("Turn Show mode on", isOn: Binding(get: { if case .bool(let on)? = values["active"] { on } else { true } }, set: { setValue("active", .bool($0)) }))
        case "send_midi":
            HStack {
                Picker("", selection: binding("kind")) { ForEach(["note_on", "note_off", "control_change", "program_change"], id: \.self) { Text($0.replacingOccurrences(of: "_", with: " ")).tag($0) } }.frame(width: 150)
                Text("Ch"); NumberField(value: number("channel").wrappedValue, width: 40) { setValue("channel", .number(max(1, min(16, $0)))) }
                Text("No."); NumberField(value: number("number").wrappedValue, width: 46) { setValue("number", .number(max(0, min(127, $0)))) }
                Text("Val"); NumberField(value: number("value").wrappedValue, width: 46) { setValue("value", .number(max(0, min(127, $0)))) }
            }.font(Desk.font(size: 12))
        case "send_osc", "send_tcp", "send_udp", "send_rosstalk":
            HStack {
                CommitField(prompt: "Address", value: binding("host").wrappedValue, width: 150) { setValue("host", .string($0)) }
                NumberField(value: number("port").wrappedValue, width: 64) { setValue("port", .number($0)) }
            }
            if command == "send_osc" { CommitField(prompt: "/osc/address", value: binding("address").wrappedValue, monospaced: true) { setValue("address", .string($0)) } }
            else if command == "send_rosstalk" { CommitField(prompt: "GPI 1", value: binding("command").wrappedValue) { setValue("command", .string($0)) } }
            else { CommitField(prompt: "Text to send", value: binding("text").wrappedValue) { setValue("text", .string($0)) } }
        case "send_lightkey_cue":
            HStack {
                CommitField(prompt: "Page", value: binding("page").wrappedValue, width: 150) { setValue("page", .string($0)) }
                CommitField(prompt: "Cue", value: binding("cue").wrappedValue, width: 150) { setValue("cue", .string($0)) }
            }
        case "send_http":
            CommitField(prompt: "https://…", value: binding("url").wrappedValue) { setValue("url", .string($0)) }
        case ShowAction.wait:
            HStack { Text("Seconds"); NumberField(value: number("seconds").wrappedValue, whole: false) { setValue("seconds", .number(max(0, min(3600, $0)))) } }.font(Desk.font(size: 12))
        default:
            EmptyView()
        }
    }
}

/// Wraps a body in the standard page layout: heading with Done, then a centered scrolling column.
struct ShowPage<Content: View>: View {
    let title: String
    let symbol: String
    var detail: String? = nil
    let done: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            DeskHeading(title: title, symbol: symbol, detail: detail, done: done)
            DeskPageColumn(maxWidth: 820, spacing: 16, content: content)
        }
    }
}
