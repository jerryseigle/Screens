import SwiftUI

/// A step through the service. The item steps land on the first slide of a service item.
enum PlaybackAction: String, CaseIterable {
    case nextSlide = "next_slide"
    case previousSlide = "previous_slide"
    case nextItem = "next_item"
    case previousItem = "previous_item"
    case restartItem = "restart_item"

    var menuTitle: String {
        switch self {
        case .nextSlide: return "Next slide"
        case .previousSlide: return "Previous slide"
        case .nextItem: return "First slide of next service item"
        case .previousItem: return "First slide of previous service item"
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
        return items.dropFirst(position + 1).first { $0.firstPlayableSlide != nil }
    }
}

@MainActor
final class PlaybackButtonSettings: ObservableObject {
    static let shared = PlaybackButtonSettings(defaults: ScreensPreferences.current)
    @Published private(set) var scope: PlaybackScope
    private let scopeKey = "screens.playbackScope"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        scope = PlaybackScope(rawValue: defaults.string(forKey: scopeKey) ?? "") ?? .service
    }

    func currentSlideID(in store: StudioStore, here: Bool = false) -> String? {
        switch scope {
        case .service: store.session(here: here).currentServicePlaybackSlideID
        case .selectedOutput: store.outputs(here: here).first { $0.id == store.selectedOutput?.id }?.playbackSlideID(in: store.service)
        }
    }

    func register(in store: StudioStore) {
        let actionSchema = CommandField.structure([
            CommandField("action", "string", "Playback step. next_item and previous_item go to the first slide of the next or previous service item.", choices: PlaybackAction.allCases.map(\.rawValue))
        ])
        let empty = CommandField.structure([])
        let scopeField = CommandField("scope", "string", "Send slide clicks, Media bin clicks and transport actions to following displays or only the selected display.", choices: PlaybackScope.allCases.map(\.rawValue))
        let scopeResult = CommandField.structure([
            scopeField,
            CommandField("label", "string", "Current playback destination, shown at the foot of the Display panel as Send to."),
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
        store.registerNativeTool(name: "step_workspace_playback", description: "Advance or step back using the operator’s current playback destination. The Mac toolbar's transport buttons run it: Prev is previous_item, Next is next_slide and Fwd is next_item.", inputs: actionSchema, outputSchema: PresentationCommands.ack) { [self, weak store] args in
            guard let store, let choice = PlaybackAction(rawValue: args["action"] as? String ?? "") else { throw StudioError("Choose a playback action.") }
            try step(choice, in: store)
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
        case .nextItem, .previousItem, .restartItem:
            let slideID = output.playbackSlideID(in: store.service)
            let itemID = store.service.items.first { item in item.slides.contains { $0.id == slideID } }?.id ?? store.selectedItem?.id
            guard let itemID else { throw StudioError("Choose a service item.") }
            let item: ServiceItem? = switch action {
            case .nextItem: store.service.playableItem(after: itemID)
            case .previousItem: store.service.items.prefix(while: { $0.id != itemID }).last { $0.firstPlayableSlide != nil }
            default: store.service.items.first { $0.id == itemID }
            }
            guard let slide = item?.firstPlayableSlide else { throw StudioError("There is no slide for this action.") }
            try store.perform("show_slide", ["output_id": output.id, "slide_id": slide.id])
        }
    }
}

/// Send to: all following displays or only one. It sits at the foot of the Display panel.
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
            Label("Send to " + currentLabel,
                  systemImage: oneDisplay ? "display" : "rectangle.on.rectangle")
                .font(Desk.font(size: 12, weight: .medium)).lineLimit(1)
                .frame(maxWidth: oneDisplay ? nameWidth : nil, alignment: .leading)
        }.menuStyle(.borderlessButton).tint(Desk.primary)
            .fixedSize().deskIcon("Where slide clicks and Next send").accessibilityValue(currentLabel)
    }
}

/// The transport: first slide of the previous service item, Next, and first slide of the next service item.
/// Next steps through the current item; the outer buttons jump between items. Each runs `step_workspace_playback`,
/// so it follows Send to at the foot of the Display panel.
struct PlaybackTransport: View {
    let run: DeskRun

    var body: some View {
        HStack(spacing: 2) {
            itemButton(.previousItem, symbol: "backward.fill", id: "previous-item")
            // Next is drawn like the layer buttons beside it, an icon and a word with no fill of its own;
            // the blue play icon marks it as the main action.
            Button { run("step_workspace_playback", ["action": PlaybackAction.nextSlide.rawValue]) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "play.fill").foregroundStyle(Desk.accent)
                    Text("Next").foregroundStyle(Desk.primary)
                }
                .font(Desk.font(size: 12, weight: .semibold))
                .padding(.horizontal, 8).frame(minHeight: 28).contentShape(Capsule())
            }
            .buttonStyle(LayerSegmentStyle())
            .accessibilityLabel(PlaybackAction.nextSlide.menuTitle).accessibilityIdentifier("primary-playback")
            .keyboardShortcut(.return, modifiers: .command)
            itemButton(.nextItem, symbol: "forward.fill", id: "next-item")
        }
    }

    private func itemButton(_ action: PlaybackAction, symbol: String, id: String) -> some View {
        Button { run("step_workspace_playback", ["action": action.rawValue]) } label: {
            Image(systemName: symbol).font(Desk.font(size: 11, weight: .semibold))
        }
        .buttonStyle(DeskIconButton(size: 28, tint: Desk.primary))
        .deskIcon(action.menuTitle).accessibilityIdentifier(id)
    }
}
