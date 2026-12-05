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
    #if os(macOS)
    private static let platformSections: [[Self]] = [
        // Setup lives in the Settings window; the More menu keeps what is used while preparing and running a service.
        [Self("Find Scripture…", "book", .view(.bible)),
         Self("Import lyrics…", "music.note.list", .view(.lyrics))],
        [Self("Show mode", "lock.display", .command("enter_show_mode")),
         Self("Controls drawer", "slider.horizontal.3", .command("toggle_controls_drawer")),
         Self("Song and slide tools…", "music.note.list", .view(.song))],
        [Self("Display looks…", "rectangle.3.group", .view(.looks)),
         Self("Broadcast studio…", "dot.radiowaves.left.and.right", .view(.broadcast))],
        [Self("Undo edit", "arrow.uturn.backward", .command("undo")),
         Self("Redo edit", "arrow.uturn.forward", .command("redo"))],
        [Self("Settings…", "gearshape", .command("open_settings"))]
    ]
    #else
    private static let platformSections: [[Self]] = [
        [Self("Find Scripture…", "book", .view(.bible)),
         Self("Import lyrics…", "music.note.list", .view(.lyrics)),
         Self("Connections…", "link", .view(.connections))],
        [Self("Show mode", "lock.display", .command("enter_show_mode")),
         Self("Controls drawer", "slider.horizontal.3", .command("toggle_controls_drawer")),
         Self("Song and slide tools…", "music.note.list", .view(.song))],
        [Self("Control and MIDI…", "dial.medium", .view(.control)),
         Self("Sync…", "music.quarternote.3", .view(.band)),
         Self("Library, imports and backups…", "books.vertical", .view(.library))],
        [Self("Display setup…", "display.2", .view(.displays)),
         Self("Display looks…", "rectangle.3.group", .view(.looks)),
         Self("Broadcast studio…", "dot.radiowaves.left.and.right", .view(.broadcast))],
        [Self("Undo edit", "arrow.uturn.backward", .command("undo")),
         Self("Redo edit", "arrow.uturn.forward", .command("redo"))],
        [Self("Appearance…", "paintpalette", .view(.appearance)),
         Self("Assistant settings…", "sparkles", .view(.assistant))]
    ]
    #endif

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

#if os(iOS)
struct WorkspaceMenuItems: View {
    @ObservedObject var store: StudioStore

    var body: some View {
        ForEach(WorkspaceMenuAction.sections.indices, id: \.self) { index in
            Section {
                ForEach(WorkspaceMenuAction.sections[index]) { action in
                    Button { action.perform(in: store) } label: { Label(action.title, systemImage: action.symbol) }
                        .disabled(!action.isEnabled(in: store))
                        .accessibilityIdentifier(action.identifier)
                        .keyboardShortcut(action.shortcut)
                }
            }
        }
    }
}

private extension WorkspaceMenuAction {
    var shortcut: KeyboardShortcut? {
        switch id {
        case Self.openFile.id: KeyboardShortcut("o")
        case Self.exportFile.id: KeyboardShortcut("s", modifiers: [.command, .shift])
        default: nil
        }
    }
}

struct WorkspaceOptionsMenu: View {
    let store: StudioStore
    var includesChat = false
    var showsTitle = false

    var body: some View {
        Menu {
            if includesChat {
                AssistantLaunchButton(store: store)
                Divider()
            }
            WorkspaceMenuItems(store: store)
        } label: {
            MobileToolbarLabel("More", icon: "ellipsis.circle", showsTitle: showsTitle)
        }
        .accessibilityLabel("Workspace options")
        .accessibilityIdentifier("workspace-options")
    }
}
#endif
