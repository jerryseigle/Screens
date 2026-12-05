import SwiftUI

struct DisplayPanel: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var router = OutputRouter.shared
    @ObservedObject private var broadcast = BroadcastCoordinator.shared
    let run: DeskRun
    let show: ShowDeskSheet
    let prepare: (StudioOutput, LiveChannel) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Text("Display").font(Desk.font(size: 14, weight: .semibold))
                Text("\(store.outputs.count)")
                    .font(Desk.font(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(Desk.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(.white.opacity(0.08), in: Capsule())
                Spacer()
                Button { run("open_workspace_view", ["view": "looks"]) } label: {
                    Label("Looks", systemImage: "rectangle.3.group")
                        .font(Desk.font(size: 11.5, weight: .semibold)).foregroundStyle(Desk.accent)
                        .fixedSize().padding(.horizontal, 7).frame(height: 26)
                }
                .buttonStyle(DeskRowButton(radius: 7))
                .accessibilityLabel("Configure display Looks")
                .accessibilityIdentifier("display-looks")
                Button { show(.addOutput) } label: { Image(systemName: "plus") }
                    .buttonStyle(DeskIconButton(size: 26)).deskIcon("Add display")
            }.padding(.leading, 14).padding(.trailing, 8).padding(.top, 10).padding(.bottom, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(store.outputs.enumerated()), id: \.element.id) { index, output in
                        outputCard(output, index: index + 1)
                    }
                }.padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 10)
            }
        }

    }

    private func outputCard(_ output: StudioOutput, index: Int) -> some View {
        let isSelected = store.selectedOutput?.id == output.id
        let route = router.routes[output.id]
        let status = OutputCardStatus(output: output, route: route, broadcastOutputID: broadcast.onAirOutputID)
        let onAir = status == .live
        let cueColor = onAir ? Desk.live : status == .clear ? Desk.quiet : Desk.accent
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Button { run("select_output", ["output_id": output.id]) } label: {
                    HStack(spacing: 7) {
                        Text("\(index)").font(Desk.font(size: 10.5, weight: .bold)).monospacedDigit()
                            .foregroundStyle(isSelected ? Desk.onAccent : Desk.secondary)
                            .frame(width: 18, height: 18)
                            .background(isSelected ? Desk.accent : .white.opacity(0.09), in: Desk.rounded(5.5))
                            .operatorFeedback(for: isSelected)
                        Text(output.name).font(Desk.font(size: 12.5, weight: .semibold)).lineLimit(1)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).deskIcon("Target \(output.name)")
                    .accessibilityIdentifier("target-output-" + output.id)
                Spacer(minLength: 2)
                if output.liveSlideWasEdited(in: store.service) {
                    // Edited since it went live, here or on another computer. The audience sees the edit at the next cue.
                    DeskPill(text: "Updated", color: Desk.secondary).help("This slide changed after it went live. Take it again to show the change.")
                }
                DeskPill(text: status.rawValue, color: cueColor, filled: onAir, label: Desk.label(on: .live))
                    .operatorFeedback(for: status)
            }
            ZStack {
                Color.black.aspectRatio(16.0 / 9, contentMode: .fit)
                    .overlay {
                        OutputSurface(output: output)
                        if !output.hasContent && output.channels?.clearingMedia == nil {
                            VStack(spacing: 6) {
                                Image(systemName: "display").font(Desk.font(size: 17, weight: .light))
                                Text("Output clear").font(Desk.font(size: 10, weight: .medium))
                            }.foregroundStyle(Desk.quiet.opacity(0.7))
                        }
                    }
            }
            .accessibilityLabel(output.hasContent ? output.contentSummary : "Output clear")
            .deskPreviewFrame(ring: onAir ? Desk.live : nil, emphasized: onAir)
            HStack(spacing: 2) {
                Menu {
                    if let slide = store.selectedSlide {
                        Button("Send selected slide to this display") { run("show_slide", ["slide_id": slide.id, "output_id": output.id]) }
                        Button("Play selected slide’s media") {
                            run("show_output_slide_channel", ["slide_id": slide.id, "output_id": output.id, "channel": "media"])
                        }.disabled(!slide.hasAssignedMedia)
                    }
                    Menu("Prepare content…") {
                        ForEach(LiveChannel.allCases) { channel in
                            Button { prepare(output, channel) } label: { Label(channel.title, systemImage: channel.symbol) }
                        }
                    }
                    Divider()
                    Button("Configure Look…") { run("open_workspace_view", ["view": "looks", "look_output_id": output.id]) }
                        .accessibilityIdentifier("output-look-" + output.id)
                    Button("Rename display") { show(.renameOutput(output)) }
                    Button("Remove display", role: .destructive) { run("request_operator_removal", ["kind": "display", "target_id": output.id]) }
                        .disabled(store.outputs.count <= 1)
                } label: {
                    Text(output.contentSummary)
                        .font(Desk.font(size: 11, weight: .medium)).lineLimit(1)
                        .foregroundStyle(Desk.secondary)
                }.menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("output-content-" + output.id)
                Spacer(minLength: 0)
                Button {
                    if let slide = store.selectedSlide { run("show_slide", ["slide_id": slide.id, "output_id": output.id]) }
                } label: {
                    Image(systemName: "paperplane")
                }
                .buttonStyle(DeskIconButton(size: 24)).disabled(store.selectedSlide == nil)
                .deskIcon("Send selected slide to " + output.name + " only")
                .accessibilityIdentifier("direct-slide-" + output.id)
                if output.hasContent {
                    Button { run("clear_output", ["output_id": output.id]) } label: {
                        Image(systemName: "rectangle.slash")
                    }.buttonStyle(DeskIconButton(size: 24, tint: Desk.live)).deskIcon("Clear \(output.name)")
                }
                OutputWindowButton(outputID: output.id, store: store)
                    .controlSize(.small)
            }
            if let route, let destination = router.destinations.first(where: { $0.contains(route: route) }) {
                Label(destination.label(for: route), systemImage: route == "preview" ? "macwindow" : "cable.connector")
                    .font(Desk.font(size: 10)).foregroundStyle(Desk.quiet).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let elsewhere = ChurchDisplays.shared.elsewhereLabel(for: output) {
                Label(elsewhere, systemImage: "display")
                    .font(Desk.font(size: 10)).foregroundStyle(Desk.quiet).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(9)
        .background(isSelected ? Desk.selected.opacity(0.55) : .white.opacity(0.04), in: Desk.cardShape)
        .overlay {
            Desk.cardShape.strokeBorder(isSelected ? Desk.accent.opacity(0.55) : Desk.edge.opacity(0.6), lineWidth: 1)
                .operatorFeedback(for: isSelected).allowsHitTesting(false)
        }
    }

}
