import SwiftUI

struct DisplaySetupDesk: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var router = OutputRouter.shared
    let run: DeskRun
    let show: ShowDeskSheet
    let done: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DeskHeading(title: "Displays", symbol: "display.2", detail: "Choose where each output appears", done: done)
            DeskRule()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(store.outputs.enumerated()), id: \.element.id) { index, output in
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Image(systemName: "display").foregroundStyle(Desk.accent)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(output.name).font(.headline)
                                    Text("Output " + String(index + 1)).font(.caption).foregroundStyle(Desk.secondary)
                                }
                                Spacer()
                                Button { show(.renameOutput(output)) } label: { Image(systemName: "pencil") }
                                    .buttonStyle(.plain).deskIcon("Rename " + output.name)
                            }
                            DeskRule()
                            ForEach(router.destinations) { destination in
                                let active = router.routes[output.id] == destination.id
                                Button {
                                    if active { run("close_output", ["output_id":output.id]) }
                                    else { run("open_output", ["output_id":output.id,"destination_id":destination.id]) }
                                } label: {
                                    HStack(spacing: 9) {
                                        Image(systemName: destination.id == "preview" ? "macwindow" : "cable.connector").foregroundStyle(Desk.secondary)
                                        Text(destination.name)
                                        Spacer()
                                        if active { Image(systemName:"checkmark.circle.fill").foregroundStyle(Desk.next) }
                                    }.padding(8).background(active ? Desk.next.opacity(0.08) : Desk.inset, in: RoundedRectangle(cornerRadius: 5))
                                }.buttonStyle(.plain).help(active ? "Disconnect this output" : "Send this output to " + destination.name)
                            }
                        }.padding(14).background(Desk.panel,in:RoundedRectangle(cornerRadius:9))
                         .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(Desk.edge))
                    }
                    Button { show(.addOutput) } label: { Label("Add display", systemImage:"plus") }.buttonStyle(DeskControl())
                }.frame(maxWidth:680).padding(16).frame(maxWidth:.infinity)
            }
        }.background(Desk.canvas)
    }
}
