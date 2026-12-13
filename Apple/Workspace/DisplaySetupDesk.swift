import SwiftUI

struct DisplaySetupDesk: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var router = OutputRouter.shared
    let run: DeskRun
    let show: ShowDeskSheet
    let done: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DeskHeading(title: "Displays", symbol: "display.2", detail: "Choose where each output appears", done: done) {
                Button { show(.addOutput) } label: { Label("Add display", systemImage: "plus") }
                    .buttonStyle(DeskControl(floating: true))
            }
            DeskPageColumn(maxWidth: 760, spacing: 14) {
                #if os(macOS)
                HStack(spacing: 10) {
                    Text("Not sure which screen is which? Identify shows each display's number and name on its screen.")
                        .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Identify Displays") { run("identify_displays", [:]) }
                        .buttonStyle(DeskControl())
                        .help("Show each display's number and name on its screen for a few seconds (Option-Command-I)")
                        .accessibilityIdentifier("identify-displays")
                }
                #endif
                let groups = MacDisplays.shared.groups(store.ownOutputs)
                ForEach(groups, id: \.computer) { group in
                    if groups.count > 1 { SectionCaption(label: group.name).frame(maxWidth: .infinity, alignment: .leading) }
                    ForEach(group.outputs) { output in
                        outputCard(output, number: MacDisplays.shared.number(of: output, in: store.ownOutputs))
                    }
                }
                CanvasesSection(store: store, run: run)
            }
        }
    }

    private func outputCard(_ output: StudioOutput, number: Int) -> some View {
        let route = router.routes[output.id]
        let destination = router.destinations.first { $0.contains(route: route) }
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 18) {
                preview(output).frame(width: 232)
                routing(output, number: number, destination: destination).frame(minWidth: 280)
            }
            VStack(alignment: .leading, spacing: 14) {
                preview(output).frame(maxWidth: 360)
                routing(output, number: number, destination: destination)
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
        .deskCard(padding: 16)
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

    private func routing(_ output: StudioOutput, number: Int, destination: OutputDestination?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(output.name).font(Desk.font(size: 17, weight: .semibold)).tracking(-0.2).lineLimit(2)
                    HStack(spacing: 8) {
                        Text("Output " + String(number)).font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary)
                        DeskPill(text: destination == nil ? "Not connected" : "Connected",
                                 color: destination == nil ? Desk.quiet : Desk.next)
                    }
                }
                Spacer(minLength: 4)
                Button { show(.renameOutput(output)) } label: { Image(systemName: "pencil") }
                    .buttonStyle(DeskIconButton()).deskIcon("Rename " + output.name)
                Menu {
                    Button("Rename display") { show(.renameOutput(output)) }
                    if let preview = router.destinations.first(where: { $0.id == "preview" }),
                       let fullScreenID = preview.fullScreenID {
                        let fullScreen = router.routes[output.id] == fullScreenID
                        Button(fullScreen ? "Open in preview window" : "Fill this screen") {
                            run("open_output", ["output_id": output.id, "destination_id": fullScreen ? preview.id : fullScreenID])
                        }
                    }
                    Divider()
                    Button("Remove display", role: .destructive) {
                        run("request_operator_removal", ["kind": "display", "target_id": output.id])
                    }.disabled(store.ownOutputs.count <= 1)
                } label: {
                    Image(systemName: "ellipsis").frame(width: 24, height: 26)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .deskIcon("Options for " + output.name)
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
