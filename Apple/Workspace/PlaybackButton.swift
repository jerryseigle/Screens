import SwiftUI

enum PlaybackAction: String, CaseIterable {
    case nextSlide = "next_slide"
    case previousSlide = "previous_slide"
    case nextItem = "next_item"
    case restartItem = "restart_item"

    var title: String {
        switch self {
        case .nextSlide: return "Next"
        case .previousSlide: return "Previous"
        case .nextItem: return "Next item"
        case .restartItem: return "Restart item"
        }
    }

    var menuTitle: String {
        switch self {
        case .nextSlide: return "Next slide"
        case .previousSlide: return "Previous slide"
        case .nextItem: return "First slide of next service item"
        case .restartItem: return "First slide of current service item"
        }
    }
}

extension ServicePlan {
    func playableItem(after id: String) -> ServiceItem? {
        guard let position = items.firstIndex(where: { $0.id == id }) else { return nil }
        return items.dropFirst(position + 1).first { !$0.slides.isEmpty }
    }
}

@MainActor
final class PlaybackButtonSettings: ObservableObject {
    static let shared = PlaybackButtonSettings(defaults: ScreensPreferences.current)
    @Published private(set) var action: PlaybackAction
    private let key = "screens.primaryPlaybackAction"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        action = PlaybackAction(rawValue: defaults.string(forKey: key) ?? "") ?? .nextSlide
    }

    func register(in store: StudioStore) {
        let actionSchema = CommandField.structure([
            CommandField("action", "string", "Action assigned to the playback button.", choices: PlaybackAction.allCases.map(\.rawValue))
        ])
        let empty = CommandField.structure([])
        store.registerNativeTool(name: "get_playback_button", description: "Read the action assigned to the main playback button.",
                                 inputs: empty, outputSchema: actionSchema, readOnly: true) { [self] _ in ["action": action.rawValue] }
        store.registerNativeTool(name: "set_playback_button", description: "Assign the main playback button. Changing the assignment does not trigger playback.",
                                 inputs: actionSchema, outputSchema: actionSchema) { [self] args in
            guard let value = args["action"] as? String, let choice = PlaybackAction(rawValue: value) else { throw StudioError("Choose a playback action.") }
            action = choice
            defaults.set(value, forKey: key)
            return ["action": value]
        }
        store.registerNativeTool(name: "press_playback_button", description: "Perform the assigned playback action on the selected display.",
                                 inputs: empty, outputSchema: PresentationCommands.ack) { [self, weak store] _ in
            guard let store, let output = store.selectedOutput else { throw StudioError("Choose a display.") }
            switch action {
            case .nextSlide, .previousSlide:
                try store.perform(action.rawValue, ["output_id": output.id])
            case .nextItem, .restartItem:
                let itemID = output.cue(in: store.service)?.itemID ?? store.selectedItem?.id
                guard let itemID else { throw StudioError("Choose a service item.") }
                let item = action == .nextItem ? store.service.playableItem(after: itemID) : store.service.items.first { $0.id == itemID }
                guard let slide = item?.slides.first else { throw StudioError("There is no slide for this action.") }
                try store.perform("show_slide", ["output_id": output.id, "slide_id": slide.id])
            }
            return ["ok": true]
        }
    }
}

struct PrimaryPlaybackButton: View {
    @ObservedObject private var settings = PlaybackButtonSettings.shared
    let run: DeskRun

    var body: some View {
        HStack(spacing: 0) {
            Button { run("press_playback_button", [:]) } label: {
                Label(settings.action.title, systemImage: settings.action == .previousSlide ? "backward.fill" : "play.fill")
                    .padding(.horizontal, 8).frame(minHeight: 27).contentShape(Rectangle())
            }
            .accessibilityLabel(settings.action.menuTitle).accessibilityIdentifier("primary-playback")
            .keyboardShortcut(.return, modifiers: .command)
            Rectangle().fill(Desk.canvas.opacity(0.28)).frame(width: 1, height: 15)
            Menu {
                ForEach(PlaybackAction.allCases, id: \.self) { action in
                    Button { run("set_playback_button", ["action": action.rawValue]) } label: {
                        if action == settings.action { Label(action.menuTitle, systemImage: "checkmark") }
                        else { Text(action.menuTitle) }
                    }
                }
            } label: {
                Image(systemName: "chevron.down").font(Desk.font(size: 9, weight: .bold))
                    .frame(width: 23, height: 27).contentShape(Rectangle())
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Assign playback button").accessibilityIdentifier("assign-playback")
        }
        .buttonStyle(.plain).font(Desk.font(size: 12, weight: .bold)).foregroundStyle(Desk.canvas)
        .background(Desk.accent, in: RoundedRectangle(cornerRadius: 5))
    }
}
