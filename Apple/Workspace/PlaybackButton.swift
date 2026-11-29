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

enum PlaybackScope: String, CaseIterable {
    case service
    case selectedOutput = "selected_output"

    @MainActor
    func destination(in store: StudioStore) -> (label: String, outputIDs: [String]) {
        switch self {
        case .selectedOutput:
            guard let output = store.selectedOutput else { return ("No Display Selected", []) }
            return (output.name, [output.id])
        case .service:
            let ids = store.serviceFollowerIDs
            let total = store.outputs.count
            if ids.isEmpty { return ("No Following Displays", []) }
            if ids.count == total { return ("All Displays", ids) }
            return ("Following Displays (\(ids.count) of \(total))", ids)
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
    @Published private(set) var scope: PlaybackScope
    private let key = "screens.primaryPlaybackAction"
    private let scopeKey = "screens.playbackScope"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        action = PlaybackAction(rawValue: defaults.string(forKey: key) ?? "") ?? .nextSlide
        scope = PlaybackScope(rawValue: defaults.string(forKey: scopeKey) ?? "") ?? .service
    }

    func currentSlideID(in store: StudioStore) -> String? {
        switch scope {
        case .service: store.servicePlaybackSlideID
        case .selectedOutput: store.selectedOutput?.playbackSlideID(in: store.service)
        }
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
        let scopeField = CommandField("scope", "string", "Send slide clicks, Media bin clicks and transport actions to following displays or only the selected display.", choices: PlaybackScope.allCases.map(\.rawValue))
        let scopeResult = CommandField.structure([
            scopeField,
            CommandField("label", "string", "Current playback destination shown beside Next."),
            CommandField("output_ids", "array", "Configured displays that will receive the next playback action.", items: ["type": "string"])
        ])
        let scopeState = { [self, weak store] () throws -> JSONRecord in
            guard let store else { throw StudioError("Open the operator workspace.") }
            let target = scope.destination(in: store)
            return ["scope": scope.rawValue, "label": target.label, "output_ids": target.outputIDs]
        }
        store.registerNativeTool(name: "get_playback_scope", description: "Read the current playback destination label and the IDs of the displays it targets.", inputs: empty, outputSchema: scopeResult, readOnly: true) { _ in
            try scopeState()
        }
        store.registerNativeTool(name: "set_playback_scope", description: "Switch between service playback and direct playback on the selected display. Takes effect on the next action.", inputs: CommandField.structure([scopeField]), outputSchema: scopeResult) { [self] args in
            guard let next = PlaybackScope(rawValue: args["scope"] as? String ?? "") else { throw StudioError("Choose a playback destination.") }
            scope = next
            defaults.set(next.rawValue, forKey: scopeKey)
            return try scopeState()
        }
        store.registerNativeTool(name: "step_workspace_playback", description: "Advance or step back using the operator’s current playback destination.", inputs: actionSchema, outputSchema: PresentationCommands.ack) { [self, weak store] args in
            guard let store, let choice = PlaybackAction(rawValue: args["action"] as? String ?? "") else { throw StudioError("Choose a playback action.") }
            try step(choice, in: store)
            return ["ok": true]
        }
        store.registerNativeTool(name: "press_playback_button", description: "Perform the assigned playback action using the operator’s current playback destination.",
                                 inputs: empty, outputSchema: PresentationCommands.ack) { [self, weak store] _ in
            guard let store else { throw StudioError("Open the operator workspace.") }
            try step(action, in: store)
            return ["ok": true]
        }
    }

    private func step(_ action: PlaybackAction, in store: StudioStore) throws {
        if scope == .service {
            try store.perform("step_service_playback", ["action": action.rawValue])
            return
        }
        guard let output = store.selectedOutput else { throw StudioError("Choose a display.") }
        switch action {
        case .nextSlide, .previousSlide:
            try store.perform(action.rawValue, ["output_id": output.id])
        case .nextItem, .restartItem:
            let slideID = output.playbackSlideID(in: store.service)
            let itemID = store.service.items.first { item in item.slides.contains { $0.id == slideID } }?.id ?? store.selectedItem?.id
            guard let itemID else { throw StudioError("Choose a service item.") }
            let item = action == .nextItem ? store.service.playableItem(after: itemID) : store.service.items.first { $0.id == itemID }
            guard let slide = item?.slides.first else { throw StudioError("There is no slide for this action.") }
            try store.perform("show_slide", ["output_id": output.id, "slide_id": slide.id])
        }
    }
}

struct PlaybackScopePicker: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var playback = PlaybackButtonSettings.shared
    let nameWidth: CGFloat
    let run: DeskRun

    var body: some View {
        let oneDisplay = playback.scope == .selectedOutput
        let serviceLabel = PlaybackScope.service.destination(in: store).label
        let currentLabel = oneDisplay ? playback.scope.destination(in: store).label : serviceLabel
        Menu {
            Button {
                run("set_playback_scope", ["scope": PlaybackScope.service.rawValue])
            } label: {
                Label(serviceLabel, systemImage: oneDisplay ? "rectangle.on.rectangle" : "checkmark")
            }
            Section("Send only to") {
                ForEach(store.outputs) { output in
                    Button {
                        run("select_output", ["output_id": output.id])
                        run("set_playback_scope", ["scope": PlaybackScope.selectedOutput.rawValue])
                    } label: {
                        if oneDisplay && output.id == store.selectedOutput?.id { Label(output.name, systemImage: "checkmark") }
                        else { Text(output.name) }
                    }
                }
            }
            Divider()
            Button("Configure display looks…") { run("open_workspace_view", ["view": "looks"]) }
        } label: {
            Label(currentLabel,
                  systemImage: oneDisplay ? "display" : "rectangle.on.rectangle")
                .font(Desk.font(size: 12, weight: .semibold)).lineLimit(1)
                .frame(maxWidth: oneDisplay ? nameWidth : nil, alignment: .leading)
        }.menuStyle(.borderlessButton)
            .fixedSize().deskIcon("Playback destination").accessibilityValue(currentLabel)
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
            Rectangle().fill(Desk.canvas.opacity(0.22)).frame(width: 1, height: 13)
            Menu {
                ForEach(PlaybackAction.allCases, id: \.self) { action in
                    Button { run("set_playback_button", ["action": action.rawValue]) } label: {
                        if action == settings.action { Label(action.menuTitle, systemImage: "checkmark") }
                        else { Text(action.menuTitle) }
                    }
                }
            } label: {
                Color.clear.contentShape(Rectangle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Assign playback button")
                    .accessibilityIdentifier("assign-playback")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .frame(width: 24, height: 27)
            .overlay {
                Image(systemName: "chevron.down")
                    .font(Desk.font(size: 9, weight: .medium))
                    .foregroundStyle(Desk.canvas.opacity(0.85))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .help("Choose what the playback button does")
        }
        .buttonStyle(.plain).font(Desk.font(size: 12, weight: .bold)).foregroundStyle(Desk.canvas)
        .background(Desk.accent, in: RoundedRectangle(cornerRadius: 5))
    }
}
