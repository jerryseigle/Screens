import SwiftUI

/// The small prompt over the slides that asks for one thing to be typed: how long a slide stays up, or an
/// arrangement's name. Its commands open it, type in it and press its buttons, as the operator does.
@MainActor
final class WorkspacePrompt: ObservableObject {
    static let shared = WorkspacePrompt()

    enum Kind: String, CaseIterable {
        case slideTiming = "slide_timing", presentationTiming = "presentation_timing"
        case newArrangement = "new_arrangement", renameArrangement = "rename_arrangement"
        var isTiming: Bool { self == .slideTiming || self == .presentationTiming }
    }

    struct Open: Equatable {
        var kind: Kind
        var itemID: String
        var slideID: String?
        var arrangementID: String?
        var text: String

        var title: String {
            switch kind {
            case .slideTiming, .presentationTiming: "Custom slide timing"
            case .newArrangement: "New arrangement"
            case .renameArrangement: "Rename arrangement"
            }
        }
        var fieldName: String { kind.isTiming ? "Seconds" : "Arrangement name" }
        var button: String {
            switch kind {
            case .slideTiming, .presentationTiming: "Apply"
            case .newArrangement: "Create"
            case .renameArrangement: "Rename"
            }
        }
        var message: String {
            switch kind {
            case .slideTiming: "Set how many seconds this slide stays on screen (0.1–3,600)."
            case .presentationTiming: "Set how many seconds each slide in this presentation stays on screen (0.1–3,600)."
            case .newArrangement: "It starts with the master's order. Drag sections to change it; the slides stay where they are."
            case .renameArrangement: "Choose a name the band will recognize, such as Sunday or Acoustic."
            }
        }
        /// The time typed, when it is a number a slide can hold.
        var seconds: Double? {
            let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let seconds = input.wholeMatch(of: FloatingPointFormatStyle<Double>.number)?.output,
                  (SlideTiming.minimum...SlideTiming.maximum).contains(seconds) else { return nil }
            return seconds
        }
        var ready: Bool { kind.isTiming ? seconds != nil : !text.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    @Published private(set) var open: Open?

    private init() {}

    private var record: JSONRecord {
        guard let open else { return ["open": false] }
        var result: JSONRecord = ["open": true, "kind": open.kind.rawValue, "item_id": open.itemID, "text": open.text, "ready": open.ready]
        result["slide_id"] = open.slideID
        result["arrangement_id"] = open.arrangementID
        return result
    }

    func register(in store: StudioStore) {
        let kinds = Kind.allCases.map(\.rawValue)
        let state = CommandField.structure([
            CommandField("open", "boolean", "A prompt is open over the slides."),
            CommandField("kind", "string", "What it asks for.", required: false, choices: kinds),
            CommandField("item_id", "string", "The presentation it is about.", required: false),
            CommandField("slide_id", "string", "The slide it times.", required: false),
            CommandField("arrangement_id", "string", "The arrangement it renames.", required: false),
            CommandField("text", "string", "What is typed in it.", required: false),
            CommandField("ready", "boolean", "Its button can be pressed.", required: false)
        ])
        store.registerNativeTool(name: "get_workspace_prompt", description: "Read the prompt open over the slides: a custom slide time, or the name of a new or renamed arrangement.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { [self] _ in record }
        store.registerNativeTool(name: "open_workspace_prompt", description: "Open the prompt that Custom… in a slide's Auto-advance menu, or New arrangement… and Rename… in the arrangement menu, opens. To skip the prompt, use set_slide_auto_advance, set_presentation_auto_advance or save_arrangement.",
                                 inputs: CommandField.structure([
                                    CommandField("kind", "string", "What to ask for.", choices: kinds),
                                    CommandField("slide_id", "string", "The slide, for slide_timing. Defaults to the selected slide.", required: false),
                                    CommandField("item_id", "string", "The presentation, for the others. Defaults to the selected one.", required: false),
                                    CommandField("arrangement_id", "string", "The arrangement, for rename_arrangement. Defaults to the chosen one.", required: false),
                                    CommandField("text", "string", "What to start with. Defaults to the time or name now.", required: false)
                                 ]), outputSchema: state) { [self, weak store] args in
            guard let store, let kind = Kind(rawValue: args["kind"] as? String ?? "") else { throw StudioError("Choose what to ask for.") }
            var slide: StudioSlide?
            if kind == .slideTiming {
                slide = store.service.items.lazy.flatMap(\.slides).first { $0.id == args["slide_id"] as? String ?? store.selectedSlide?.id }
                guard slide != nil else { throw StudioError("Choose a slide of this service.") }
            }
            let itemID = args["item_id"] as? String ?? store.selectedItem?.id
            guard let item = store.service.items.first(where: { item in
                if let slide { return item.slides.contains { $0.id == slide.id } }
                return item.id == itemID
            }) else { throw StudioError("Choose a presentation in this service.") }
            var next = Open(kind: kind, itemID: item.id, slideID: slide?.id, text: "")
            switch kind {
            case .slideTiming, .presentationTiming:
                let times = Set((slide.map { [$0] } ?? item.slides).map { $0.autoAdvanceSeconds ?? 0 })
                let now = times.count == 1 ? times.first ?? 0 : 0
                next.text = (now > 0 ? now : 10).formatted(.number.grouping(.never).precision(.fractionLength(0...15)))
            case .newArrangement:
                guard item.sections?.isEmpty == false else { throw StudioError("Start a section in this presentation first.") }
                next.text = item.uniqueArrangementName("New arrangement")
            case .renameArrangement:
                let id = args["arrangement_id"] as? String ?? item.chosenArrangement?.id
                guard let arrangement = item.arrangements?.first(where: { $0.id == id }) else { throw StudioError("Choose an arrangement to rename.") }
                next.arrangementID = arrangement.id
                next.text = arrangement.name
            }
            if let text = args["text"] as? String { next.text = text }
            if DeskNavigation.shared.destination != .run { DeskNavigation.shared.open(.run) }
            open = next
            return record
        }
        store.registerNativeTool(name: "set_workspace_prompt", description: "Type into the prompt open over the slides.",
                                 inputs: CommandField.structure([CommandField("text", "string", "The seconds or the name.")]), outputSchema: state) { [self] args in
            guard open != nil else { throw StudioError("No prompt is open over the slides.") }
            open?.text = args["text"] as? String ?? ""
            return record
        }
        store.registerNativeTool(name: "finish_workspace_prompt", description: "Press Apply, Create or Rename in the prompt open over the slides, or Cancel.",
                                 inputs: CommandField.structure([CommandField("save", "boolean", "Use what is typed. false cancels.")]), outputSchema: state) { [self, weak store] args in
            guard let store, let asked = open else { throw StudioError("No prompt is open over the slides.") }
            if args["save"] as? Bool == true {
                let name = asked.text.trimmingCharacters(in: .whitespaces)
                switch asked.kind {
                case .slideTiming, .presentationTiming:
                    guard let seconds = asked.seconds else { throw StudioError("Choose a hold time between 0.1 and 3,600 seconds.") }
                    if let slide = asked.slideID { try store.perform("set_slide_auto_advance", ["slide_id": slide, "seconds": seconds]) }
                    else { try store.perform("set_presentation_auto_advance", ["item_id": asked.itemID, "seconds": seconds]) }
                case .newArrangement:
                    guard !name.isEmpty else { throw StudioError("Type a name first.") }
                    try store.perform("save_arrangement", ["item_id": asked.itemID, "name": name, "choose": true])
                case .renameArrangement:
                    guard !name.isEmpty else { throw StudioError("Type a name first.") }
                    try store.perform("save_arrangement", ["item_id": asked.itemID, "arrangement_id": asked.arrangementID ?? "", "name": name])
                }
            }
            open = nil
            return record
        }
    }
}

/// Shows the open prompt over the slides.
struct WorkspacePromptAlert: ViewModifier {
    let run: DeskRun
    @ObservedObject private var prompt = WorkspacePrompt.shared

    func body(content: Content) -> some View {
        content.alert(prompt.open?.title ?? "", isPresented: Binding(get: { prompt.open != nil }, set: { _ in }), presenting: prompt.open) { open in
            TextField(open.fieldName, text: Binding(get: { prompt.open?.text ?? open.text }, set: { run("set_workspace_prompt", ["text": $0]) }))
                #if os(iOS)
                .keyboardType(open.kind.isTiming ? .decimalPad : .default)
                #endif
                .accessibilityLabel(open.kind.isTiming ? "Seconds before advancing" : open.fieldName)
            Button("Cancel", role: .cancel) { run("finish_workspace_prompt", ["save": false]) }
            Button(open.button) { run("finish_workspace_prompt", ["save": true]) }.disabled(prompt.open?.ready != true)
        } message: { Text($0.message) }
    }
}
