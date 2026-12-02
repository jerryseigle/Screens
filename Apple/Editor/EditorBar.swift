import SwiftUI

/// Which part of an editor a view shows. In the operator window the bar takes the live strip's place and the
/// content fills the center; a slide editor opened as a form shows both together.
enum EditorPart {
    case whole, content, bar
}

/// While the operator edits slides or themes, this bar takes the live strip's place, as ProPresenter's editor
/// replaces its show controls: the presentation or layout being edited, the tools that add objects, a live pill
/// with Clear All so a volunteer can still clear the screen, and Undo, Redo, the panel button and Done.
struct EditorBar<Tools: View>: View {
    @ObservedObject var store: StudioStore
    let title: String
    let subtitle: String?
    let run: DeskRun
    /// The Done button's identifier, which UI tests use to leave each editor.
    var doneIdentifier = "finish-editor"
    let done: () -> Void
    @ViewBuilder let tools: () -> Tools

    var body: some View {
        DeskGlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                // The display and Clear All stay where the live strip keeps them.
                EditorLivePill(store: store, run: run)
                // Labeled tools when they fit, icons when the window is narrower, and scrolling icons last.
                // Each starts with what is being edited, so the tools read as acting on it.
                ViewThatFits(in: .horizontal) {
                    strip(iconsOnly: false).deskGlass(in: Capsule())
                    strip(iconsOnly: true).deskGlass(in: Capsule())
                    ScrollView(.horizontal) { strip(iconsOnly: true) }
                        .scrollIndicators(.hidden).clipShape(Capsule()).deskGlass(in: Capsule())
                }
                Spacer(minLength: 0)
                actions
            }
        }
    }

    private func strip(iconsOnly: Bool) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(title).font(Desk.font(size: 12.5, weight: .semibold))
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: iconsOnly ? 150 : 220, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.leading, 16).padding(.trailing, 10)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Editing " + title + (subtitle.map { ", " + $0 } ?? ""))
            DeskRule(vertical: true).frame(height: 16)
            Group {
                if iconsOnly { tools().labelStyle(.iconOnly) } else { tools().labelStyle(.titleAndIcon) }
            }
        }
        .frame(height: Desk.barHeight)
    }

    private var actions: some View {
        HStack(spacing: 4) {
            Button { run("undo", [:]) } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(DeskIconButton(size: 28)).deskIcon("Undo edit").disabled(!store.canUndo)
            Button { run("redo", [:]) } label: { Image(systemName: "arrow.uturn.forward") }
                .buttonStyle(DeskIconButton(size: 28)).deskIcon("Redo edit").disabled(!store.canRedo)
            EditorDisplaysToggle(run: run)
            Button(action: done) { Text("Done") }
                .buttonStyle(DeskControl(primary: true))
                .accessibilityIdentifier(doneIdentifier)
                .padding(.leading, 2)
        }
        .padding(.leading, 6).padding(.trailing, 4).frame(height: Desk.barHeight)
        .deskGlass(in: Capsule())
    }
}

/// The selected display and Clear All, kept in the editor bar so the screen can be cleared without leaving the editor.
/// The dot turns red while anything is showing on that display.
struct EditorLivePill: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun

    var body: some View {
        let output = store.selectedOutput
        let refresh = ([Date()] + (output?.mediaClearEnd.map { [$0] } ?? [])).sorted()
        TimelineView(.explicit(refresh)) { tick in
            let live = output?.canClearAll(at: tick.date) == true
            HStack(spacing: 6) {
                // Outside the menu, because a Mac menu button shows only its label's text.
                Circle().fill(live ? Desk.live : Desk.quiet.opacity(0.6)).frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Menu {
                    ForEach(store.outputs) { choice in
                        MenuCheckChoice(title: choice.name, checked: choice.id == output?.id) { run("select_output", ["output_id": choice.id]) }
                    }
                } label: {
                    Text(output?.name ?? "Display").lineLimit(1)
                        .font(Desk.font(size: 12, weight: .semibold))
                        .frame(maxWidth: 150, alignment: .leading)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .deskIcon("Display that Clear All acts on")
                .accessibilityValue((output?.name ?? "No display") + (live ? ", showing content" : ", clear"))
                ClearAllButton(active: live) { if let output { run("clear_output", ["output_id": output.id]) } }
                    .accessibilityIdentifier("clear-selected-output")
                    .accessibilityLabel("Clear all on " + (output?.name ?? "display"))
                    .help("Clear every layer on " + (output?.name ?? "the selected display"))
            }
            .padding(.leading, 12).padding(.trailing, 3).frame(height: Desk.barHeight)
            .deskGlass(in: Capsule())
        }
    }
}
