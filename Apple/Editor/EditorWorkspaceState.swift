import SwiftUI

/// The selection and preview shown in the operator's editor. These never enter a saved presentation.
@MainActor
final class EditorWorkspaceState: ObservableObject {
    static let shared = EditorWorkspaceState()

    struct Selection {
        var slideID: String?
        var objectID: String?
        var page = EditorInspectorPage.layers
        var arranging = false
        var arrangement: Set<String> = []
        var previewID: UUID?
        var previewDuration: Double?
        var fontBrowserOpen = false
        var fontQuery = ""
        /// Words selected in the text object's Text field, counted in characters from 0. The format bar acts on them.
        var textStart = 0
        var textLength = 0

        func record(message: String?) -> JSONRecord {
            var result: JSONRecord = ["inspector": page.rawValue, "arranging": arranging,
                                      "object_ids": arrangement.sorted(), "previewing": previewID != nil,
                                      "font_browser_open": fontBrowserOpen, "font_query": fontQuery,
                                      "text_start": textStart, "text_length": textLength]
            result["message"] = message
            result["slide_id"] = slideID
            result["object_id"] = objectID
            result["preview_duration"] = previewDuration
            return result
        }
    }

    @Published private var current = Selection()
    @Published var message: String?
    private var previewSlide: StudioSlide?
    private var previewTimer: Task<Void, Never>?

    func selection(in store: StudioStore) -> Selection {
        guard let slide = store.selectedSlide else { return Selection() }
        var result = current
        if result.slideID != slide.id {
            result = Selection(slideID: slide.id, objectID: slide.objects.last(where: { $0.hidden != true })?.id, page: current.page)
        } else {
            if let id = result.objectID, !slide.objects.contains(where: { $0.id == id }) {
                result.objectID = slide.objects.last?.id
            }
            result.arrangement.formIntersection(slide.objects.map(\.id))
        }
        if result.previewID != nil && slide != previewSlide { result.previewID = nil }
        let lastBuild = slide.objects.lazy.filter { $0.hidden != true }.map(\.buildEnd).max() ?? 0
        result.previewDuration = max(0.6, lastBuild + 0.2)
        if result.page == .chords && store.selectedItem?.kind != .song { result.page = .layers }
        if result.page != .format || result.objectID != current.objectID {
            result.fontBrowserOpen = false
            result.fontQuery = ""
        }
        let words = slide.objects.first { $0.id == result.objectID && $0.elementKind == .text }?.text.count ?? 0
        if result.objectID != current.objectID || result.textStart + result.textLength > words {
            result.textStart = min(result.textStart, words)
            result.textLength = result.objectID == current.objectID ? max(0, min(result.textLength, words - result.textStart)) : 0
            if result.objectID != current.objectID { result.textStart = 0 }
        }
        return result
    }

    func register(in store: StudioStore) {
        let inspector = CommandField("inspector", "string", "Section of the editor to display. Chords is available for songs.", required: false,
                                     choices: EditorInspectorPage.allCases.map(\.rawValue))
        let object = CommandField("object_id", "string", "Object on the selected slide. An empty string deselects it.", required: false)
        let multiple = CommandField("object_ids", "array", "Objects selected for arrangement on this slide. Supplying this list enables arrangement.", required: false,
                                    items: ["type": "string"])
        let arranging = CommandField("arranging", "boolean", "Enable or finish selecting multiple objects for arrangement.", required: false)
        let slide = CommandField("slide_id", "string", "Optional guard. If supplied, this must still be the selected draft slide.", required: false)
        let fonts = CommandField("font_browser_open", "boolean", "Open or close the typeface browser for the selected text object.", required: false)
        let fontQuery = CommandField("font_query", "string", "Filter installed font family names. Supplying a query opens the font browser.", required: false)
        let textStart = CommandField("text_start", "integer", "Select words in the selected text object's Text field: the first character, counting from 0. format_text and clear_text_formatting take the same start and length.", required: false, min: 0)
        let textLength = CommandField("text_length", "integer", "Number of selected characters. 0 places the cursor without selecting.", required: false, min: 0)
        let inputs = [slide, object, inspector, multiple, arranging, fonts, fontQuery, textStart, textLength]
        let output = CommandField.structure(inputs + [CommandField("selected_text", "string", "The selected words.", required: false),
                                                     CommandField("previewing", "boolean", "An animation preview is running in the editor."),
                                                     CommandField("preview_duration", "number", "Full preview length in seconds for the selected slide, including delayed entrances, holds and exits.", required: false),
                                                     CommandField("message", "string", "The message currently shown in the editor.", required: false)])
        store.registerNativeTool(name: "get_slide_editor", description: "Read the selected draft slide, object, inspector, arrangement selection and animation preview state.",
                                 inputs: CommandField.structure([]), outputSchema: output, readOnly: true) { [weak store] _ in
            guard let store else { throw StudioError("Open Screens to read its slide editor.") }
            return self.record(self.selection(in: store), in: store)
        }
        store.registerNativeTool(name: "set_slide_editor", description: "Open the editor for the selected draft slide and change its selection or inspector without affecting live displays. Use select_slide to switch drafts.",
                                 inputs: CommandField.structure(inputs), outputSchema: output) { [weak store] args in
            guard let store, let selected = store.selectedSlide else { throw StudioError("Select a slide to edit.") }
            try self.validateDraft(args, selected: selected)
            var next = self.selection(in: store)
            if let name = args["inspector"] as? String, let page = EditorInspectorPage(rawValue: name) {
                guard page != .chords || store.selectedItem?.kind == .song else { throw StudioError("Chord cues are available on song slides.") }
                next.page = page
            }
            let ids = Set(selected.objects.map(\.id))
            if let object = args["object_id"] as? String {
                guard object.isEmpty || ids.contains(object) else { throw StudioError("Choose an object on the selected slide.") }
                if next.objectID != (object.isEmpty ? nil : object) { next.textStart = 0; next.textLength = 0 }
                next.objectID = object.isEmpty ? nil : object
            }
            if args["text_start"] != nil || args["text_length"] != nil {
                guard let words = selected.objects.first(where: { $0.id == next.objectID && $0.elementKind == .text })?.text.count else {
                    throw StudioError("Choose a text object to select its words.")
                }
                let start = (args["text_start"] as? NSNumber)?.intValue ?? next.textStart
                let length = (args["text_length"] as? NSNumber)?.intValue ?? 0
                guard start >= 0, length >= 0, start + length <= words else { throw StudioError("Select words inside the text: it has \(words) characters.") }
                next.textStart = start
                next.textLength = length
            }
            if let enabled = args["arranging"] as? Bool {
                if enabled != next.arranging {
                    next.arrangement = enabled ? Set(next.objectID.map { [$0] } ?? []) : []
                }
                next.arranging = enabled
            }
            if let list = args["object_ids"] as? [String] {
                guard args["arranging"] as? Bool != false, Set(list).isSubset(of: ids) else {
                    throw StudioError("Choose objects on the selected slide and enable arrangement.")
                }
                next.arranging = true
                next.arrangement = Set(list)
            }
            if next.page != .format || next.objectID != self.selection(in: store).objectID || args["font_browser_open"] as? Bool == false {
                next.fontBrowserOpen = false
                next.fontQuery = ""
            }
            if args["font_browser_open"] as? Bool == true || args["font_query"] != nil {
                guard args["font_browser_open"] as? Bool != false,
                      args["inspector"] == nil || next.page == .format,
                      selected.objects.first(where: { $0.id == next.objectID })?.elementKind == .text else {
                    throw StudioError("Choose a text object in the Format inspector to browse fonts.")
                }
                next.page = .format
                next.fontBrowserOpen = true
                if let query = args["font_query"] as? String { next.fontQuery = query }
            }
            try self.openEditor(in: store)
            next.previewID = nil
            self.current = next
            return self.record(next, in: store)
        }
        store.registerNativeTool(name: "format_selected_words", description: "Turn bold, italic, underline or strikethrough on or off for the selected words, as the format bar, Edit › Bold, Italic, Underline and Strikethrough, and Command-B, I and U do: the words selected in the slide editor's Text field (set_slide_editor text_start and text_length), or in the Flow Editor while it is open in Run (set_flow_editor). Leave out on to switch it: on, unless every selected character already has it.",
                                 inputs: CommandField.structure([CommandField("style", "string", "The style.", choices: ["bold", "italic", "underline", "strikethrough"]),
                                                                 CommandField("on", "boolean", "Turn it on or off. Leave out to switch it.", required: false)]),
                                 outputSchema: CommandField.structure([CommandField("on", "boolean", "Whether the style is now on for the selected words."),
                                                                       CommandField("spans", "array", "Formatting on the text box.", items: ["type": "object"])])) { [weak store] args in
            guard let store else { throw StudioError("Select a slide to edit.") }
            guard let words = self.selectedWords(in: store) else {
                throw StudioError("Select words in the Text field or the Flow Editor first, or choose them with set_slide_editor or set_flow_editor text_start and text_length.")
            }
            let (object, start, length) = words
            let style = args["style"] as? String ?? "bold"
            let parts = TextSpan.look(of: object.spans ?? [], start: start, length: length, count: object.text.count)
            let on = args["on"] as? Bool ?? !object.hasStyle(style, throughout: parts)
            let result = try store.perform("format_text", ["object_id": object.id, "start": start, "length": length, style: on])
            return ["on": on, "spans": result["spans"] ?? []]
        }
        store.registerNativeTool(name: "dismiss_editor_message", description: "Dismiss the message shown at the bottom of the slide editor.",
                                 inputs: CommandField.structure([]), outputSchema: PresentationCommands.ack) { _ in
            self.message = nil
            return ["ok": true]
        }
        store.registerNativeTool(name: "preview_slide_animations", description: "Replay the selected draft slide's entrances, delays and exits in the operator's editor without changing an audience output.",
                                 inputs: CommandField.structure([slide]), outputSchema: output) { [weak store] args in
            guard let store, let selected = store.selectedSlide else { throw StudioError("Select a slide to preview.") }
            try self.validateDraft(args, selected: selected)
            try self.openEditor(in: store)
            var next = self.selection(in: store)
            self.previewSlide = selected
            next.previewID = UUID()
            self.current = next
            self.previewTimer?.cancel()
            let result = self.record(next, in: store)
            let duration = next.previewDuration ?? 0.6
            self.previewTimer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(duration))
                guard !Task.isCancelled else { return }
                self?.current.previewID = nil
                self?.previewSlide = nil
            }
            return result
        }
    }

    /// The words the Edit menu's text styles act on: those selected in the slide editor's Text field, or in the
    /// Flow Editor while it is open beside the slides.
    func selectedWords(in store: StudioStore) -> (object: SlideObject, start: Int, length: Int)? {
        FlowEditorState.shared.saveTyping()
        CanvasTyping.shared.save?()
        if let flow = FlowEditorState.shared.selectedWords(in: store), let location = try? store.session.objectLocation(flow.objectID) {
            return (store.session.service.items[location.item].slides[location.slide].objects[location.object], flow.start, flow.length)
        }
        guard let slide = store.selectedSlide else { return nil }
        let current = selection(in: store)
        guard current.textLength > 0, let object = slide.objects.first(where: { $0.id == current.objectID && $0.elementKind == .text }) else { return nil }
        return (object, current.textStart, current.textLength)
    }

    private func record(_ selection: Selection, in store: StudioStore) -> JSONRecord {
        var result = selection.record(message: message)
        if selection.textLength > 0, let text = store.selectedSlide?.objects.first(where: { $0.id == selection.objectID })?.text {
            result["selected_text"] = String(Array(text)[selection.textStart..<selection.textStart + selection.textLength])
        }
        return result
    }

    private func validateDraft(_ args: JSONRecord, selected: StudioSlide) throws {
        if let expected = args["slide_id"] as? String, expected != selected.id {
            throw StudioError("The selected slide has changed. Use select_slide to choose the draft.")
        }
    }

    private func openEditor(in store: StudioStore) throws {
        let navigation = DeskNavigation.shared
        if navigation.destination != .edit || navigation.form != nil || navigation.composer != nil {
            try store.perform("open_workspace_view", ["view": "edit"])
        }
    }
}
