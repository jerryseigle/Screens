import SwiftUI

/// Move from ProPresenter, at the top of Settings › Import: one button that brings a church's whole ProPresenter over, how
/// it is going, and what it couldn't bring.
struct ProPresenterMoveSection: View {
    @ObservedObject private var move = ProPresenterMove.shared
    let run: DeskRun

    var body: some View {
        DeskSection(title: "Move from ProPresenter", detail: "Brings your library, playlists, media, music, themes, timers and more into Screens") {
            VStack(alignment: .leading, spacing: 10) {
                if move.status == .moving { working } else { ready }
                if let issue = move.issue { Text(issue).font(Desk.font(size: 11.5)).foregroundStyle(Desk.primary).fixedSize(horizontal: false, vertical: true) }
                if let report = move.report { results(report) }
            }.frame(maxWidth: .infinity, alignment: .leading).deskCard()
        }.task { await move.refresh() }
    }

    @ViewBuilder private var ready: some View {
        if let found = move.found {
            SettingRow(title: "Found \(found.words)", detail: "ProPresenter doesn't need to be open, and nothing in it changes.") {
                Button("Move from ProPresenter") { run("move_from_propresenter", [:]) }.buttonStyle(DeskControl(primary: true))
            }
        } else {
            SettingRow(title: move.looked ? "Where is ProPresenter's folder?" : "Looking for ProPresenter…",
                       detail: "It is usually named ProPresenter, in Documents. Choosing it starts the move.") {
                Button("Choose Folder…") { run("open_file_chooser", ["purpose": "propresenter_folder"]) }.buttonStyle(DeskControl(primary: true)).disabled(!move.looked)
            }
        }
    }

    private var working: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: move.progress)
                Text(move.doing).font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).lineLimit(1).truncationMode(.middle)
            }
            Button("Cancel") { run("cancel_propresenter_move", [:]) }.buttonStyle(DeskControl())
        }
    }

    @ViewBuilder private func results(_ report: ProPresenterMove.Report) -> some View {
        DeskRule()
        Text(report.words).font(Desk.font(size: 12.5, weight: .semibold)).foregroundStyle(Desk.primary).fixedSize(horizontal: false, vertical: true)
        ForEach(report.problems) { problem in
            VStack(alignment: .leading, spacing: 2) {
                Text(problem.reason).font(Desk.font(size: 11.5)).foregroundStyle(Desk.primary)
                Text(problem.names.joined(separator: ", ")).font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).textSelection(.enabled)
            }.fixedSize(horizontal: false, vertical: true)
        }
        Text("Looks, macros and screen setup aren't moved. Set them up in Screens.").font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
    }
}
