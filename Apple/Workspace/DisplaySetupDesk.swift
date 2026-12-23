import SwiftUI

/// Settings › Displays: each display with its name, where it goes, what it is for and its own settings.
struct DisplaySetupDesk: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var router = OutputRouter.shared
    let run: DeskRun
    let done: () -> Void
    @ObservedObject private var choices = ScreenChoices.shared
    @Environment(\.inSettingsWindow) private var inSettings
    @State private var reorder = DisplayReorder()

    var body: some View {
        ScrollViewReader { scroller in
            page.task(id: choices.displaysPage.renamingOutputID) {
                // Rename display… in the operator window can open a name that is further down the page.
                guard let id = choices.displaysPage.renamingOutputID else { return }
                try? await Task.sleep(for: .milliseconds(80))
                scroller.scrollTo(id)
            }
        }
    }

    private var identifyHelp: some View {
        Text("Not sure which screen is which? Identify shows each display's number and name on its screen.")
            .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var headerButtons: some View {
        Button("Identify Displays") { run("identify_displays", [:]) }
            .buttonStyle(DeskControl())
            .help("Show each display's number and name on its screen for a few seconds (Option-Command-I)")
            .accessibilityIdentifier("identify-displays")
        Button { run("new_display", [:]) } label: { Label("Add display", systemImage: "plus") }
            .buttonStyle(DeskControl())
            .accessibilityIdentifier("add-display")
    }

    private var page: some View {
        VStack(spacing: 0) {
            DeskHeading(title: "Displays", symbol: "display.2", detail: "Choose where each output appears", done: done) {
                Button { run("new_display", [:]) } label: { Label("Add display", systemImage: "plus") }
                    .buttonStyle(DeskControl(floating: true))
            }
            DeskPageColumn(maxWidth: 760, spacing: DisplayReorder.spacing) {
                if PhoneLayout.isPhone {
                    VStack(alignment: .leading, spacing: 10) {
                        identifyHelp
                        HStack(spacing: 10) { headerButtons }
                    }
                } else {
                    HStack(spacing: 10) {
                        identifyHelp
                        Spacer(minLength: 8)
                        headerButtons
                    }
                }
                let groups = MacDisplays.shared.groups(store.ownOutputs)
                ForEach(groups, id: \.computer) { group in
                    if groups.count > 1 { SectionCaption(label: group.name).frame(maxWidth: .infinity, alignment: .leading) }
                    ForEach(group.outputs) { output in
                        outputCard(output, number: MacDisplays.shared.number(of: output, in: store.ownOutputs), among: group.outputs)
                            .modifier(ReorderableDisplayCard(id: output.id, reorder: reorder))
                            .id(output.id)
                    }
                }
                CanvasesSection(store: store, run: run)
                #if os(macOS)
                DisplayScrollFinder(reorder: reorder).frame(width: 0, height: 0)
                #endif
            }
        }
    }

    /// Puts a display in the place of another one of the same Mac, which moves over to make room.
    private func move(_ output: StudioOutput, toPlaceOf other: StudioOutput?) {
        guard let other, other.id != output.id, let place = store.ownOutputs.firstIndex(where: { $0.id == other.id }) else { return }
        run("move_output", ["output_id": output.id, "to_index": place])
    }

    private func outputCard(_ output: StudioOutput, number: Int, among group: [StudioOutput]) -> some View {
        let route = router.routes[output.id]
        let destination = router.destinations.first { $0.contains(route: route) }
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 18) {
                preview(output).frame(width: 232)
                routing(output, number: number, destination: destination, among: group).frame(minWidth: 280)
            }
            VStack(alignment: .leading, spacing: 14) {
                preview(output).frame(maxWidth: 360)
                routing(output, number: number, destination: destination, among: group)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottomLeading) { EmptyView() }
        .safeAreaInset(edge: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                DisplayRoleRow(store: store, output: output, run: run)
                ScreenPicker(output: output, run: run)
                OutputExtras(store: store, output: output, run: run)
            }
        }
        .padding(.leading, group.count > 1 ? DisplayReorderHandle.width : 0)
        .deskCard(padding: 16)
        .overlay(alignment: .leading) {
            if group.count > 1 {
                DisplayReorderHandle(output: output, order: group.map(\.id), reorder: reorder) { place in
                    if group.indices.contains(place) { move(output, toPlaceOf: group[place]) }
                }
            }
        }
    }

    private func preview(_ output: StudioOutput) -> some View {
        Color.black.aspectRatio(16.0 / 9, contentMode: .fit)
            .overlay {
                OutputSurface(output: output)
                if !output.hasContent && output.channels?.clearingMedia == nil {
                    VStack(spacing: 6) {
                        Image(systemName: "display").font(Desk.font(size: 20, weight: .light))
                        Text("Output clear").font(Desk.font(size: 10.5, weight: .medium))
                    }.foregroundStyle(Desk.quiet.opacity(0.7))
                }
            }
            .deskPreviewFrame()
            .accessibilityLabel(output.hasContent ? output.contentSummary : "Output clear")
    }

    private func routing(_ output: StudioOutput, number: Int, destination: OutputDestination?, among group: [StudioOutput]) -> some View {
        let renaming = choices.displaysPage.renamingOutputID == output.id
        let place = group.firstIndex { $0.id == output.id } ?? 0
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    if renaming { DisplayNameField(output: output, run: run) } else {
                        Text(output.name).font(Desk.font(size: 17, weight: .semibold)).tracking(-0.2).lineLimit(2)
                            .frame(minHeight: 28)
                    }
                    HStack(spacing: 8) {
                        Text("Output " + String(number)).font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary)
                        DeskPill(text: destination == nil ? "Not connected" : "Connected",
                                 color: destination == nil ? Desk.quiet : Desk.next)
                    }
                }
                Spacer(minLength: 4)
                HStack(spacing: 2) {
                    if renaming {
                        Button { DisplayNameField.save(output, run: run) } label: { Image(systemName: "checkmark") }
                            .buttonStyle(DeskIconButton(active: true)).deskIcon("Save name")
                    } else {
                        Button { run("set_displays_page", ["renaming_output_id": output.id]) } label: { Image(systemName: "pencil") }
                            .buttonStyle(DeskIconButton()).deskIcon("Rename " + output.name)
                    }
                    Menu {
                        if let preview = router.destinations.first(where: { $0.id == "preview" }),
                           let fullScreenID = preview.fullScreenID {
                            let fullScreen = router.routes[output.id] == fullScreenID
                            Button(fullScreen ? "Open in preview window" : "Fill this screen") {
                                run("open_output", ["output_id": output.id, "destination_id": fullScreen ? preview.id : fullScreenID])
                            }
                        }
                        if group.count > 1 {
                            Divider()
                            Button("Move up") { move(output, toPlaceOf: place > 0 ? group[place - 1] : nil) }.disabled(place == 0)
                            Button("Move down") { move(output, toPlaceOf: place + 1 < group.count ? group[place + 1] : nil) }.disabled(place + 1 >= group.count)
                        }
                        Divider()
                        Button("Remove display", role: .destructive) {
                            run("request_operator_removal", ["kind": "display", "target_id": output.id, "place": inSettings ? "settings" : "workspace"])
                        }.disabled(store.ownOutputs.count <= 1)
                    } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.button).buttonStyle(DeskIconButton()).menuIndicator(.hidden).fixedSize()
                    .deskIcon("Options for " + output.name)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                SectionCaption(label: "Send to")
                ForEach(router.destinations) { target in
                    destinationRow(target, output: output, active: destination?.id == target.id)
                }
            }
        }
    }

    private func destinationRow(_ destination: OutputDestination, output: StudioOutput, active: Bool) -> some View {
        let window = destination.id == "preview"
        let fillsDisplay = !window || (active && router.routes[output.id] != "preview")
        return Button {
            if active { run("close_output", ["output_id": output.id]) }
            else { run("open_output", ["output_id": output.id, "destination_id": destination.id]) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: window ? "macwindow" : "display")
                    .font(Desk.font(size: 13, weight: .medium))
                    .foregroundStyle(active ? Desk.next : Desk.secondary)
                    .frame(width: 30, height: 30)
                    .background((active ? Desk.next : .white).opacity(active ? 0.16 : 0.07), in: Desk.rounded(8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(destination.name).font(Desk.font(size: 12.5, weight: .medium)).lineLimit(1)
                    Text(fillsDisplay ? "Fills this display" : "A window on this screen")
                        .font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                    .font(Desk.font(size: 16, weight: .regular))
                    .foregroundStyle(active ? Desk.next : Desk.quiet.opacity(0.7))
                    .operatorFeedback(for: active)
            }
            .padding(.leading, 6).padding(.trailing, 10).padding(.vertical, 6)
            .overlay {
                Desk.rounded(11).strokeBorder(active ? Desk.next.opacity(0.5) : Desk.edge.opacity(0.6), lineWidth: 1)
                    .operatorFeedback(for: active).allowsHitTesting(false)
            }
        }
        .buttonStyle(DeskRowButton(radius: 11))
        .accessibilityLabel(destination.name)
        .accessibilityValue(active ? "Connected" : "")
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(active ? "Disconnect this output" : "Send this output to " + destination.name)
    }
}

/// A display's name while it is typed in its row. Return, the checkmark or leaving the field saves it, and Escape keeps
/// the old name. An empty name changes nothing.
private struct DisplayNameField: View {
    let output: StudioOutput
    let run: DeskRun
    @ObservedObject private var choices = ScreenChoices.shared
    @FocusState private var focused: Bool
    /// The field has settled with the keyboard, so losing it means the operator moved on.
    @State private var settled = false

    var body: some View {
        TextField("Display name", text: Binding(get: { choices.displaysPage.name }, set: { name in
            if choices.displaysPage.renamingOutputID == output.id { run("set_displays_page", ["name": name]) }
        }))
        .textFieldStyle(.plain).font(Desk.font(size: 15, weight: .semibold)).deskField()
        .focused($focused)
        .onSubmit { Self.save(output, run: run) }
        #if os(macOS)
        .onExitCommand { run("set_displays_page", ["renaming_output_id": ""]) }
        #else
        .onKeyPress(.escape) { run("set_displays_page", ["renaming_output_id": ""]); return .handled }
        #endif
        .onChange(of: focused) { _, now in if !now, settled { Self.save(output, run: run) } }
        .onDisappear { Self.save(output, run: run) }
        .task {
            focused = true
            // Settings may still be opening, and a new window gives the keyboard to its first field.
            try? await Task.sleep(for: .milliseconds(250))
            focused = true
            settled = true
        }
        .accessibilityIdentifier("display-name-" + output.id)
    }

    static func save(_ output: StudioOutput, run: DeskRun) {
        let page = ScreenChoices.shared.displaysPage
        guard page.renamingOutputID == output.id else { return }
        let name = page.name.trimmingCharacters(in: .whitespacesAndNewlines)
        run("set_displays_page", ["renaming_output_id": ""])
        if !name.isEmpty, name != output.name { run("rename_output", ["output_id": output.id, "name": name]) }
    }
}
