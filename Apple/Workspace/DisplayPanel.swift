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
                Image(systemName: "display").foregroundStyle(Desk.secondary)
                Text("Display").font(Desk.font(size: 15, weight: .semibold))
                Text("\(store.outputs.count)")
                    .font(Desk.font(size: 10, design: .monospaced)).foregroundStyle(Desk.secondary)
                    .padding(.horizontal, 5).padding(.vertical, 2).background(Desk.inset, in: RoundedRectangle(cornerRadius: 3))
                Spacer()
                Button { show(.addOutput) } label: { Image(systemName: "plus").frame(width: 24, height: 28) }
                    .buttonStyle(.plain).deskIcon("Add display")
            }.padding(.horizontal, 13).frame(height: 44)
            DeskRule()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(store.outputs.enumerated()), id: \.element.id) { index, output in
                        outputCard(output, index: index + 1)
                        DeskRule()
                    }
                    if let slide = store.selectedSlide, store.outputs.allSatisfy({ !$0.hasContent }) {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack {
                                SectionCaption(label: "Selected slide")
                                Spacer()
                                Image(systemName: "eye").font(Desk.font(size: 11)).foregroundStyle(Desk.quiet)
                            }
                            SlideCanvas(slide: slide, media: store.media(for: slide))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Desk.edge))
                            Text("\(store.selectedItem?.title ?? "")  ·  \(slide.label)")
                                .font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
                        }.padding(13)
                    }
                }
            }
        }.background(Desk.panel)

    }

    private func outputCard(_ output: StudioOutput, index: Int) -> some View {
        let isSelected = store.selectedOutput?.id == output.id
        let route = router.routes[output.id]
        let onAir = broadcast.onAirOutputID == output.id || (output.hasContent && route != nil && route != "preview")
        let cueColor = onAir ? Desk.live : !output.hasContent ? Desk.quiet : Desk.accent
        let cueStatus = onAir ? "Live" : !output.hasContent ? "Clear" : route == "preview" ? "Preview" : "Cued"
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Button { run("select_output", ["output_id": output.id]) } label: {
                    HStack(spacing: 7) {
                        Text("\(index)").font(Desk.font(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(isSelected ? Desk.accent : Desk.secondary)
                            .frame(width: 19, height: 17)
                            .background(isSelected ? Desk.accent.opacity(0.12) : Desk.inset,
                                        in: RoundedRectangle(cornerRadius: 3))
                        Text(output.name).font(Desk.font(size: 12, weight: .semibold)).lineLimit(1)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).deskIcon("Target \(output.name)")
                    .accessibilityIdentifier("target-output-" + output.id)
                Spacer(minLength: 2)
                HStack(spacing: 4) {
                    Circle().fill(cueColor).frame(width: 5, height: 5)
                    Text(cueStatus).font(Desk.font(size: 10, weight: .medium))
                        .foregroundStyle(cueColor)
                }
            }
            ZStack {
                Color.black.aspectRatio(16.0 / 9, contentMode: .fit)
                    .overlay {
                        LiveProgramView(output: output)
                        if !output.hasContent && output.channels?.clearingMedia == nil {
                            VStack(spacing: 6) {
                                Image(systemName: "display").font(Desk.font(size: 16, weight: .light))
                                Text("Output clear").font(Desk.font(size: 10, weight: .medium))
                            }.foregroundStyle(Desk.quiet.opacity(0.78))
                        }
                    }
            }
            .accessibilityLabel(output.hasContent ? output.contentSummary : "Output clear")
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(!output.hasContent ? Desk.edge : cueColor.opacity(0.66)))
            HStack(spacing: 6) {
                Menu {
                    if let slide = store.selectedSlide {
                        Button("Show selected slide") { run("show_slide", ["slide_id": slide.id, "output_id": output.id]) }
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
                if output.hasContent {
                    Button { run("clear_output", ["output_id": output.id]) } label: {
                        Image(systemName: "rectangle.slash").frame(width: 23, height: 22)
                    }.buttonStyle(.plain).deskIcon("Clear \(output.name)")
                }
                OutputWindowButton(outputID: output.id, store: store)
                    .controlSize(.small)
            }
            if let route, let destination = router.destinations.first(where: { $0.id == route }) {
                Label(destination.name, systemImage: "cable.connector")
                    .font(Desk.font(size: 10)).foregroundStyle(Desk.quiet).lineLimit(1)
            }
        }.padding(.horizontal, 12).padding(.vertical, 12)
    }

}
