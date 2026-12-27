import SwiftUI

/// The Controls drawer's Stage tab. On the left, the stage message: a private note to the band or speaker that only
/// stage screens show, with quick phrases, Show, Hide and Flash. On the right, each stage screen with its picture and
/// layout, and the way into the stage designer. Words typed here live in ScreenChoices, so a chatbot sees them too.
struct StageTab: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var workspace = ShowWorkspace.shared
    let run: DeskRun

    var body: some View {
        if case .stagePhrases? = workspace.editor, editable(store) {
            StagePhrasesEditor(store: store, run: run)
        } else {
            HStack(alignment: .top, spacing: 0) {
                StageMessagePanel(store: store, run: run).frame(minWidth: 260, idealWidth: 440, maxWidth: 520)
                DeskRule(vertical: true)
                StageScreensPanel(store: store, run: run)
            }
        }
    }
}

// MARK: Stage message

private struct StageMessagePanel: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var choices = ScreenChoices.shared
    let run: DeskRun

    private var text: String { choices.field("stage", "message_text") }
    private var flash: Bool { choices.field("stage", "flash") == "on" }
    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var stageScreens: [StudioOutput] { store.outputs.filter(\.isStageScreen) }
    private var showing: [StudioOutput] { stageScreens.filter { $0.channels?.stage != nil } }

    private func type(_ fields: [String: String]) { run("set_page_fields", ["page": "stage", "values": fields]) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header
            if let shown = showing.first { onStage(shown) }
            field
            phrases
            buttons
        }
        .padding(12)
        .disabled(stageScreens.isEmpty)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "person.wave.2").foregroundStyle(Desk.accent)
            Text("Stage message").font(Desk.font(size: 13, weight: .semibold))
            if !showing.isEmpty { DeskPill(text: "On stage", color: Desk.live) }
            Spacer()
            Text(stageScreens.isEmpty ? "No stage screens yet" : "Only stage screens see it")
                .font(Desk.font(size: 10.5)).foregroundStyle(Desk.quiet)
        }
    }

    /// What the stage sees right now, drawn as stage screens draw it, with how long it has been up.
    private func onStage(_ output: StudioOutput) -> some View {
        let message = output.channels?.stage ?? ""
        let names = showing.map(\.name).joined(separator: ", ")
        return TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let lit = LiveText.stageFlashLit(outputID: output.id, at: context.date)
            HStack(spacing: 10) {
                Text(message).font(Desk.font(size: 15, weight: .bold)).foregroundStyle(Color(red: 1, green: 0.84, blue: 0.04))
                    .lineLimit(2).opacity(lit ? 1 : 0.35)
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 2) {
                    if output.channels?.stageFlash == true {
                        Label("Flashing", systemImage: "light.max").font(Desk.font(size: 10, weight: .semibold)).foregroundStyle(Desk.secondary)
                    }
                    if let since = output.channels?.stageShownAt {
                        Text(TimerClock.text(context.date.timeIntervalSince(since), format: .automatic)).monospacedDigit()
                            .font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary)
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(.black, in: Desk.rounded(9))
            .overlay { Desk.rounded(9).strokeBorder(Desk.live.opacity(0.7), lineWidth: 1).allowsHitTesting(false) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("On " + names + ": " + message)
        .help("Showing on " + names)
    }

    private var field: some View {
        TextEditor(text: Binding(get: { text }, set: { type(["message_text": $0]) }))
            .font(Desk.font(size: 13)).scrollContentBackground(.hidden)
            .padding(6).frame(minHeight: 46, maxHeight: 66)
            .background(.white.opacity(0.06), in: Desk.rounded(9))
            .overlay { Desk.rounded(9).strokeBorder(Desk.edge.opacity(0.8), lineWidth: 1).allowsHitTesting(false) }
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Type a note for the band or speaker, such as \u{201C}Repeat the bridge\u{201D}").font(Desk.font(size: 13)).foregroundStyle(Desk.quiet)
                        .padding(.horizontal, 11).padding(.vertical, 12).allowsHitTesting(false)
                }
            }
            .accessibilityLabel("Stage message")
    }

    /// One click puts a phrase on the stage, for the notes a service needs again and again.
    private var phrases: some View {
        FlowRow(spacing: 5) {
            ForEach(store.showSetup.stage.phrases, id: \.self) { phrase in
                Button {
                    type(["message_text": phrase])
                    run("show_stage_message", ["text": phrase, "flash": flash])
                } label: {
                    Text(phrase).font(Desk.font(size: 11.5, weight: .medium)).lineLimit(1)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(.white.opacity(showing.contains { $0.channels?.stage == phrase } ? 0.16 : 0.07), in: Capsule())
                        .overlay { Capsule().strokeBorder(Desk.edge, lineWidth: 1).allowsHitTesting(false) }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Show \u{201C}\(phrase)\u{201D} on the stage now")
            }
            if editable(store) {
                Button { run("open_show_editor", ["kind": "stage_phrases"]) } label: { Image(systemName: "pencil") }
                    .buttonStyle(DeskIconButton(size: 24)).deskIcon("Edit the quick phrases")
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 6) {
            Button("Show") { run("show_stage_message", ["text": words, "flash": flash]) }
                .buttonStyle(DeskControl(primary: true)).disabled(words.isEmpty).keyboardShortcut(.return, modifiers: [.command])
                .help("Show these words on every stage screen")
            if stageScreens.count > 1 {
                Menu("Show on…") {
                    ForEach(stageScreens) { output in
                        Button(output.name) { run("show_stage_message", ["text": words, "flash": flash, "output_id": output.id]) }
                    }
                }.macMenuStyle().fixedSize().disabled(words.isEmpty)
            }
            Button("Hide") { run("hide_stage_message", [:]) }.buttonStyle(DeskControl()).disabled(showing.isEmpty)
                .help("Take the stage message down from every stage screen")
            Spacer()
            Toggle("Flash", isOn: Binding(get: { flash }, set: { type(["flash": $0 ? "on" : "off"]) }))
                .toggleStyle(.switch).controlSize(.mini).font(Desk.font(size: 11.5))
                .help("Make the message flash when it goes up, to catch the eye")
        }
    }
}

// MARK: Stage screens

private struct StageScreensPanel: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun

    private var stageScreens: [StudioOutput] { store.outputs.filter(\.isStageScreen) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "display").foregroundStyle(Desk.accent)
                Text("Stage screens").font(Desk.font(size: 13, weight: .semibold))
                Spacer()
                if editable(store) {
                    Button { run("open_stage_designer", [:]) } label: { Label("Design layouts", systemImage: "paintbrush.pointed") }
                        .buttonStyle(DeskControl()).help("Open the stage designer to make and change stage layouts")
                }
            }
            if stageScreens.isEmpty {
                empty
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(stageScreens) { output in screen(output) }
                    }
                }
                audience
            }
        }
        .padding(12)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("A stage screen shows the band or speaker their own layout, such as the next slide, the song section and a clock, and is the only place the stage message appears.")
                .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Set up…") { run("open_workspace_view", ["view": "displays"]) }
                .buttonStyle(DeskControl(primary: true)).help("Make a display a stage screen in Settings › Displays")
        }
        .padding(.top, 2)
    }

    private func screen(_ output: StudioOutput) -> some View {
        let layouts = store.session.stageLayouts
        let current = layouts.first { $0.id == output.look?.stageLayoutID }
        return HStack(alignment: .center, spacing: 12) {
            Color.black.aspectRatio(16.0 / 9, contentMode: .fit)
                .overlay { OutputSurface(output: output) }
                .clipped()
                .deskPreviewFrame(radius: min(Desk.slideRadius, 6))
                .frame(minWidth: 90, idealWidth: 148, maxWidth: 148)
                .accessibilityLabel(output.name + " shows " + (current?.name ?? "a stage layout"))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(output.name).font(Desk.font(size: 12.5, weight: .semibold)).lineLimit(1)
                    if output.channels?.stage != nil { DeskPill(text: "Message", color: Desk.live) }
                }
                StageLayoutPicker(store: store, output: output, run: run)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(.white.opacity(0.04), in: Desk.controlShape)
        .overlay { Desk.controlShape.strokeBorder(Desk.edge.opacity(0.7), lineWidth: 1).allowsHitTesting(false) }
    }

    /// The displays the audience sees, so the operator knows which are which, with the way to change them.
    @ViewBuilder private var audience: some View {
        let names = store.outputs.filter { !$0.isStageScreen }.map(\.name)
        HStack(spacing: 6) {
            Text(names.isEmpty ? "Every display is a stage screen." : "Audience: " + names.joined(separator: ", "))
                .font(Desk.font(size: 10.5)).foregroundStyle(Desk.quiet).lineLimit(1)
            Spacer(minLength: 4)
            Button("Set up…") { run("open_workspace_view", ["view": "displays"]) }
                .buttonStyle(.plain).font(Desk.font(size: 10.5, weight: .medium)).foregroundStyle(Desk.accent)
                .help("Choose which displays are stage screens in Settings › Displays")
        }
    }
}

/// The stage layout a stage screen shows, with a pencil to edit it in the stage designer. The Stage tab, the Looks
/// page and Settings › Displays all use it, so the choice looks and works the same wherever the operator makes it.
struct StageLayoutPicker: View {
    @ObservedObject var store: StudioStore
    let output: StudioOutput
    let run: DeskRun

    var body: some View {
        let current = store.session.stageLayouts.first { $0.id == output.look?.stageLayoutID }
        HStack(spacing: 4) {
            Menu {
                ForEach(store.session.stageLayouts) { layout in
                    MenuCheckChoice(title: layout.name, checked: layout.id == current?.id) {
                        run("set_output_stage_layout", ["output_id": output.id, "layout_id": layout.id])
                    }
                }
            } label: {
                Text(current?.name ?? "Choose a layout").font(Desk.font(size: 12)).lineLimit(1)
            }
            .macMenuStyle().fixedSize()
            .help("The stage layout " + output.name + " shows")
            .accessibilityIdentifier("stage-layout-" + output.id)
            if editable(store), let current {
                Button { run("open_stage_designer", ["layout_id": current.id]) } label: { Image(systemName: "pencil") }
                    .buttonStyle(DeskIconButton(size: 24)).deskIcon("Edit " + current.name + " in the stage designer")
            }
        }
    }
}

// MARK: Quick phrases

/// The quick phrases offered for the stage message, edited in the drawer. Each change is one undo step.
private struct StagePhrasesEditor: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun

    private var phrases: [String] { store.showSetup.stage.phrases }

    private func save(_ list: [String]) { run("set_stage_message_phrases", ["phrases": list]) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Quick phrases").font(Desk.font(size: 13, weight: .semibold))
                    Text("Each phrase is a button in the Stage tab. One click puts it on every stage screen.")
                        .font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
                }
                VStack(spacing: 4) {
                    ForEach(Array(phrases.enumerated()), id: \.offset) { index, phrase in
                        HStack(spacing: 4) {
                            CommitField(prompt: "Phrase", value: phrase) { words in
                                var list = phrases; list[index] = words
                                save(list)
                            }
                            Button { move(index, by: -1) } label: { Image(systemName: "chevron.up") }
                                .buttonStyle(DeskIconButton(size: 24)).deskIcon("Move up").disabled(index == 0)
                            Button { move(index, by: 1) } label: { Image(systemName: "chevron.down") }
                                .buttonStyle(DeskIconButton(size: 24)).deskIcon("Move down").disabled(index + 1 == phrases.count)
                            Button { var list = phrases; list.remove(at: index); save(list) } label: { Image(systemName: "trash") }
                                .buttonStyle(DeskIconButton(size: 24, tint: Desk.live)).deskIcon("Remove \u{201C}\(phrase)\u{201D}")
                        }
                    }
                }
                .frame(maxWidth: 460)
                HStack(spacing: 6) {
                    Button { save(phrases + [unusedPhrase()]) } label: { Label("Add phrase", systemImage: "plus") }
                        .buttonStyle(DeskControl()).disabled(phrases.count >= 16)
                    Button("Use standard phrases") { save([]) }.buttonStyle(DeskControl())
                        .disabled(phrases == StageSetup.defaultPhrases)
                }
            }
            .padding(12)
        }
    }

    private func move(_ index: Int, by step: Int) {
        var list = phrases
        list.swapAt(index, index + step)
        save(list)
    }

    private func unusedPhrase() -> String {
        var name = "New phrase", number = 2
        while phrases.contains(name) { name = "New phrase \(number)"; number += 1 }
        return name
    }
}
