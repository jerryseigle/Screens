import SwiftUI

struct WorkspaceMenuAction: Identifiable {
    private enum Target {
        case view(DeskDestination)
        case command(String)
    }

    let title: String
    let symbol: String
    private let target: Target

    private init(_ title: String, _ symbol: String, _ target: Target) {
        self.title = title
        self.symbol = symbol
        self.target = target
    }

    static let openFile = Self("Open service…", "folder", .command("choose_service_file"))
    static let exportFile = Self("Export service…", "square.and.arrow.up", .command("export_service_file"))
    static let sections: [[Self]] = [[openFile, exportFile]] + platformSections
    private static let platformSections: [[Self]] = [
        // Setup lives in the Settings window; the More menu keeps what is used while preparing and running a service.
        [Self("Find Scripture…", "book", .view(.bible)),
         Self("Import lyrics…", "music.note.list", .view(.lyrics))],
        [Self("Show mode", "lock.display", .command("enter_show_mode")),
         Self("Controls drawer", "slider.horizontal.3", .command("toggle_controls_drawer")),
         Self("Song and slide tools…", "music.note.list", .view(.song))],
        [Self("Edit Looks…", "rectangle.3.group", .view(.looks)),
         Self("Live…", "dot.radiowaves.left.and.right", .view(.broadcast))],
        [Self("Undo edit", "arrow.uturn.backward", .command("undo")),
         Self("Redo edit", "arrow.uturn.forward", .command("redo"))],
        [Self("Settings…", "gearshape", .command("open_settings"))]
    ]

    var id: String { identifier }
    var identifier: String {
        switch target {
        case .view(.bible): "find-scripture"
        case .view(let view): "workspace-option-" + view.rawValue
        case .command(let command): "workspace-option-" + command
        }
    }

    @MainActor func isEnabled(in store: StudioStore) -> Bool {
        switch target {
        case .command("undo"): store.canUndo
        case .command("redo"): store.canRedo
        default: true
        }
    }

    @MainActor func perform(in store: StudioStore) {
        do {
            switch target {
            case .view(let view): try store.perform("open_workspace_view", ["view": view.rawValue])
            case .command(let command): try store.perform(command)
            }
        } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}

