import SwiftUI

/// A slide's words being typed in the Flow Editor, saved before a button or menu acts on the cursor.
@MainActor
protocol FlowTyping: AnyObject {
    func saveNow()
}

/// The Flow Editor's choices that are not saved: the size of its words, the slide whose words have the cursor and the
/// words selected there. Split slide, Delete at the start of a slide's words and the Edit menu's text styles act on
/// them, and a chatbot reads and places them with get_flow_editor and set_flow_editor.
@MainActor
final class FlowEditorState: ObservableObject {
    static let shared = FlowEditorState(defaults: ScreensPreferences.current)
    static let sizes: ClosedRange<Double> = 11...28

    @Published private(set) var textSize: Double
    @Published private(set) var slideID: String?
    @Published private(set) var textStart = 0
    @Published private(set) var textLength = 0
    /// The slide whose words take the keyboard next, set when a command places the cursor.
    @Published private(set) var focusSlideID: String?
    /// The words being typed, if any.
    weak var typing: FlowTyping?
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let saved = defaults.object(forKey: "screens.flowEditorTextSize") as? Double
        textSize = min(Self.sizes.upperBound, max(Self.sizes.lowerBound, saved ?? 15))
    }

    /// The cursor, kept inside the words of a slide of the presentation shown.
    func cursor(in item: ServiceItem?) -> (slideID: String, start: Int, length: Int)? {
        guard let id = slideID, let slide = item?.slides.first(where: { $0.id == id }) else { return nil }
        let count = slide.flowWords.count
        let start = min(textStart, count)
        return (id, start, min(textLength, count - start))
    }

    /// The selected words, when the Flow Editor is open and has some, for the Edit menu's text styles.
    func selectedWords(in store: StudioStore) -> (objectID: String, start: Int, length: Int)? {
        guard SlideViewSettings.shared.showsFlowEditor, DeskNavigation.shared.destination == .run,
              let cursor = cursor(in: store.selectedItem), cursor.length > 0,
              let slide = store.selectedItem?.slides.first(where: { $0.id == cursor.slideID }),
              let box = slide.flowTextIndex else { return nil }
        return (slide.objects[box].id, cursor.start, cursor.length)
    }

    /// Places the cursor. The view reports clicks and typing here, and commands use it to move the keyboard.
    func place(_ slideID: String?, start: Int, length: Int, focus: Bool) {
        if self.slideID != slideID || textStart != start || textLength != length {
            self.slideID = slideID
            textStart = start
            textLength = length
        }
        if focus { focusSlideID = slideID }
    }

    /// The slide's words have the keyboard, as asked.
    func focusTaken(_ slideID: String) {
        if focusSlideID == slideID { focusSlideID = nil }
    }

    /// Saves words still being typed, so the cursor and the slide's words agree.
    func saveTyping() { typing?.saveNow() }

    func register(in store: StudioStore) {
        let slideRecord = CommandField.structure([
            PresentationCommands.slideID,
            CommandField("number", "integer", "The slide's number in the presentation, as written."),
            CommandField("section", "string", "The section it is in, when it has one.", required: false),
            CommandField("label", "string", "Its own label, such as Instrumental, when it has one.", required: false),
            CommandField("words", "string", "Its words, as the Flow Editor shows them."),
            CommandField("object_id", "string", "The text box holding them, when it has one.", required: false),
            CommandField("can_join_previous", "boolean", "Whether it can join the slide before it (join_slide_to_previous)."),
            CommandField("disabled", "boolean", "Whether the slide is disabled, so it never goes live (edit_slide disabled)."),
            CommandField("destination", "string", "Where it goes when taken: all, or stage for stage screens only (edit_slide destination).", choices: SlideDestination.allCases.map(\.rawValue))
        ])
        let state = CommandField.structure([
            CommandField("open", "boolean", "The Flow Editor shows beside the slides (set_slide_view flow_editor)."),
            CommandField("item_id", "string", "The presentation it shows: the selected one.", required: false),
            CommandField("text_size", "number", "The size of its words in points.", min: Self.sizes.lowerBound, max: Self.sizes.upperBound),
            CommandField("slide_id", "string", "The slide whose words have the cursor.", required: false),
            CommandField("text_start", "integer", "Where the cursor or selection starts, in characters from the start of that slide's words."),
            CommandField("text_length", "integer", "How many characters are selected."),
            CommandField("selected_text", "string", "The selected words.", required: false),
            CommandField("slides", "array", "Every slide in the order it is written, with its section, label and words.", items: slideRecord)
        ])
        func snapshot() -> JSONRecord {
            let item = store.selectedItem
            var result: JSONRecord = ["open": SlideViewSettings.shared.showsFlowEditor, "text_size": textSize, "text_start": 0, "text_length": 0]
            result["item_id"] = item?.id
            if let item, let cursor = cursor(in: item) {
                result["slide_id"] = cursor.slideID
                result["text_start"] = cursor.start
                result["text_length"] = cursor.length
                if cursor.length > 0, let words = item.slides.first(where: { $0.id == cursor.slideID })?.flowWords {
                    result["selected_text"] = String(Array(words)[cursor.start..<cursor.start + cursor.length])
                }
            }
            result["slides"] = (item?.slides ?? []).enumerated().map { index, slide -> JSONRecord in
                var record: JSONRecord = ["slide_id": slide.id, "number": index + 1, "words": slide.flowWords,
                                          "can_join_previous": item?.joinProblem(at: index) == nil, "disabled": slide.isDisabled,
                                          "destination": (slide.destination ?? .all).rawValue]
                record["section"] = item?.section(of: slide)?.name
                record["label"] = item?.ownLabel(of: slide)
                record["object_id"] = slide.flowTextIndex.map { slide.objects[$0].id }
                return record
            }
            return result
        }
        store.registerNativeTool(name: "get_flow_editor", description: "Read the Flow Editor: whether it is open beside the slides, the size of its words, where its cursor and selection are, and every slide of the selected presentation in the order it is written, with its section, label and words.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { _ in snapshot() }
        store.registerNativeTool(name: "set_flow_editor", description: "Change the Flow Editor without changing any words: the size its words are shown at, or where the cursor and selection are, as clicking in a slide's words does. Placing the cursor selects that slide, without changing any display. Split slide (split_slide) splits at the cursor, and the Edit menu's text styles (format_selected_words) format the selected words. Only the inputs given change.",
                                 inputs: CommandField.structure([
                                    CommandField("text_size", "number", "Size of the words in points.", required: false, min: Self.sizes.lowerBound, max: Self.sizes.upperBound),
                                    CommandField("slide_id", "string", "The slide whose words get the cursor, from get_flow_editor. Empty takes the cursor away.", required: false),
                                    CommandField("text_start", "integer", "Where the cursor goes, in characters from the start of the slide's words. Defaults to the start.", required: false, min: 0),
                                    CommandField("text_length", "integer", "How many characters to select from there. Defaults to none.", required: false, min: 0)
                                 ]), outputSchema: state) { [self, weak store] args in
            guard let store else { return [:] }
            if let size = (args["text_size"] as? NSNumber)?.doubleValue {
                guard Self.sizes.contains(size) else { throw StudioError("Choose a size from 11 to 28 points.") }
                textSize = size
                defaults.set(size, forKey: "screens.flowEditorTextSize")
            }
            let id = args["slide_id"] as? String ?? (args["text_start"] != nil || args["text_length"] != nil ? slideID : nil)
            if let id {
                if id.isEmpty {
                    place(nil, start: 0, length: 0, focus: false)
                } else {
                    guard let slide = store.service.items.lazy.flatMap(\.slides).first(where: { $0.id == id }) else { throw StudioError("Choose a slide from get_flow_editor.") }
                    let count = slide.flowWords.count
                    let start = (args["text_start"] as? NSNumber)?.intValue ?? 0
                    let length = (args["text_length"] as? NSNumber)?.intValue ?? 0
                    guard start >= 0, length >= 0, start + length <= count else { throw StudioError("Choose a place inside the words: they have \(count) characters.") }
                    if store.selectedSlide?.id != id { _ = try store.perform("select_slide", ["slide_id": id]) }
                    place(id, start: start, length: length, focus: true)
                }
            }
            return snapshot()
        }
    }
}
