import SwiftUI

@MainActor
final class ScriptureBrowser: ObservableObject {
    static let shared = ScriptureBrowser()
    enum Mode: String { case reference, words }
    let pageSize = 25
    struct ViewState {
        var mode = Mode.reference
        var query = "John 3:16"
        var section = "Word"
        var reference: String?
        var preview: [ScriptureVerse] = []
        var matches: [ScriptureVerse] = []
        var offset = 0
        var hasMore = false
        var searched = false

        var canSearch: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var canAdd: Bool {
            reference != nil && !section.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && preview.contains { !$0.text.isEmpty }
        }

        var fields: JSONRecord {
            var result: JSONRecord = ["mode": mode.rawValue, "query": query, "section": section, "offset": offset,
                                      "has_more": hasMore, "searched": searched, "can_search": canSearch, "can_add": canAdd, "matches": matches.map(verse), "preview": preview.map(verse)]
            if let reference { result["reference"] = reference }
            return result
        }

        private func verse(_ verse: ScriptureVerse) -> JSONRecord { ["reference": verse.reference, "text": verse.text] }
    }
    @Published private(set) var state = ViewState()
    @Published var issue: String?

    func sectionNames(in store: StudioStore) -> [String] {
        Set(store.service.items.map(\.section)).union(["Word"]).sorted()
    }

    private func report(_ action: () throws -> Void) rethrows -> JSONRecord {
        do {
            try action()
            issue = nil
            return ["ok": true]
        } catch {
            issue = error.localizedDescription
            throw error
        }
    }

    func register(in store: StudioStore) {
        let mode = CommandField("mode", "string", "Look up a reference or search for words.", required: false, choices: ["reference", "words"])
        let query = CommandField("query", "string", "Text in the operator's Bible search field.", required: false)
        let section = CommandField("section", "string", "Destination service section.", required: false)
        let offset = CommandField("offset", "integer", "Starting index for a word-search page. Defaults to zero.", required: false, min: 0)
        let reference = CommandField("reference", "string", "Verse or passage to preview.", required: false)
        let verse = CommandField.structure([CommandField("reference", "string", "Verse reference."), CommandField("text", "string", "Published verse text.")])
        let result = CommandField.structure([mode, query, section, offset, reference, CommandField("has_more", "boolean", "Another word-search page is available."),
                                            CommandField("page_size", "integer", "Number of matches per page."),
                                            CommandField("previous_offset", "integer", "Offset for the previous results page.", required: false),
                                            CommandField("next_offset", "integer", "Offset for the next results page.", required: false),
                                            CommandField("can_search", "boolean", "The current query enables Search."),
                                            CommandField("can_add", "boolean", "The preview can be added to its destination."),
                                            CommandField("sections", "array", "The destination choices shown in the Bible workspace.", items: ["type": "string"]),
                                            CommandField("issue", "string", "The message shown in the Bible workspace.", required: false),
                                            CommandField("searched", "boolean", "A word search has run."), CommandField("matches", "array", "Current page of matches.", items: verse),
                                            CommandField("preview", "array", "Verses in the preview.", items: verse)])
        store.registerNativeTool(name: "get_scripture_browser", description: "Read the Bible workspace search mode, typed query, results, selected passage and destination section.",
                                 inputs: CommandField.structure([]), outputSchema: result, readOnly: true) { [self, weak store] _ in
            guard let store else { throw StudioError("The Bible workspace has closed.") }
            var fields = state.fields
            fields["page_size"] = pageSize
            if state.offset > 0 { fields["previous_offset"] = max(0, state.offset - pageSize) }
            if state.hasMore { fields["next_offset"] = state.offset + pageSize }
            fields["sections"] = sectionNames(in: store)
            fields["issue"] = issue
            return fields
        }
        store.registerNativeTool(name: "set_scripture_browser", description: "Update the operator's Bible workspace. Use search to run the query, preview with a reference to show a passage, or back_to_matches to return to results. Open the bible workspace to show it.",
                                 inputs: CommandField.structure([mode, query, section, offset, reference, CommandField("action", "string", "Optional browser action.", required: false,
                                                                                                                   choices: ["search", "preview", "back_to_matches"])]),
                                 outputSchema: PresentationCommands.ack) { [self, weak store] args in
            guard let store else { throw StudioError("The Bible workspace has closed.") }
            return try report { try update(args, in: store) }
        }
        store.registerNativeTool(name: "add_previewed_scripture", description: "Add the Bible passage currently previewed by the operator to its chosen service section and return to Run. Live outputs continue playing.",
                                 inputs: CommandField.structure([]), outputSchema: PresentationCommands.ack) { [self, weak store] _ in
            try report {
                guard let store, let reference = state.reference else { throw StudioError("Preview a Bible passage first.") }
                guard state.canAdd else { throw StudioError("Choose a service section and a passage that contains text.") }
                try store.perform("add_scripture_passage", ["reference": reference, "section": state.section.trimmingCharacters(in: .whitespacesAndNewlines)])
                try store.perform("open_workspace_view", ["view": "run"])
            }
        }
    }

    private func update(_ args: JSONRecord, in store: StudioStore) throws {
        var next = state
        let mode = (args["mode"] as? String).flatMap(Mode.init(rawValue:)) ?? state.mode
        let query = args["query"] as? String ?? (mode == state.mode ? state.query : "")
        if mode != state.mode || query != state.query {
            next = ViewState(mode: mode, query: query, section: state.section)
        }
        if let section = args["section"] as? String { next.section = section }
        switch args["action"] as? String {
        case "search" where mode == .words:
            let offset = args["offset"] as? Int ?? 0
            let result = try store.perform("search_scripture", ["query": query, "limit": pageSize, "offset": offset])
            next.matches = try StudioJSON.decode([ScriptureVerse].self, from: result["verses"] ?? [])
            next.hasMore = result["has_more"] as? Bool == true
            next.offset = offset
            next.searched = true
            next.reference = nil
            next.preview = []
        case "preview", "search":
            let selected = args["action"] as? String == "preview" ? args["reference"] as? String : query
            guard let selected else { throw StudioError("Specify the Bible reference to preview.") }
            let result = try store.perform("get_scripture_passage", ["reference": selected])
            next.preview = try StudioJSON.decode([ScriptureVerse].self, from: result["verses"] ?? [])
            next.reference = result["reference"] as? String
        case "back_to_matches":
            next.preview = []
            next.reference = nil
        default: break
        }
        state = next
    }
}

struct ScriptureLibraryView: View {
    @ObservedObject var store: StudioStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.deskClose) private var deskClose
    private func finish() { if let deskClose { deskClose() } else { dismiss() } }
    @ObservedObject private var browser = ScriptureBrowser.shared

    var body: some View {
        let state = browser.state
        VStack(spacing: 0) {
            DeskHeading(title: "Bible", symbol: "book", detail: "World English Bible · Protestant Edition", done: finish)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Desk.quiet)
                        TextField(state.mode == .reference ? "Book, chapter, or verse range" : "Word or phrase", text: Binding(get: { state.query }, set: { edit(["query": $0]) }))
                            .textFieldStyle(.plain).onSubmit { search() }
                    }
                    .font(Desk.font(size: 14)).padding(.horizontal, 12).frame(height: 36)
                    .background(.white.opacity(0.07), in: Capsule())
                    .overlay { Capsule().strokeBorder(Desk.edge.opacity(0.8), lineWidth: 1).allowsHitTesting(false) }
                    Button("Search") { search() }.buttonStyle(DeskControl(primary: true)).controlSize(.large)
                        .disabled(!state.canSearch)
                }
                Picker("Search by", selection: Binding(get: { state.mode }, set: { edit(["mode": $0.rawValue]) })) {
                    Text("Passage").tag(ScriptureBrowser.Mode.reference)
                    Text("Word search").tag(ScriptureBrowser.Mode.words)
                }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("Search by").frame(maxWidth: 260)
                if let problem = browser.issue { Text(problem).font(.callout).foregroundStyle(Desk.live) }
            }.padding(.horizontal, 20).padding(.bottom, 12)
            DeskRule().padding(.horizontal, 20)
            if let reference = state.reference {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if state.mode == .words { Button("Back to matches") { edit(["action": "back_to_matches"]) }.buttonStyle(.plain).foregroundStyle(Desk.accent) }
                        Text(reference).font(.system(size:30,weight:.semibold,design:.serif)).tracking(-0.4)
                        ForEach(state.preview) { verse in
                            VStack(alignment:.leading,spacing:4) {
                                if state.preview.count > 1 { Text(verse.reference).font(.caption.bold()).foregroundStyle(Desk.accent) }
                                Text(verbatim: verse.text.isEmpty ? "This edition has no text at this verse number." : verse.text)
                                    .font(.system(size:20,design:.serif)).lineSpacing(6).textSelection(.enabled)
                            }
                        }
                    }.frame(maxWidth:680,alignment:.leading).padding(.horizontal, 22).padding(.vertical, 18).frame(maxWidth:.infinity,alignment:.leading)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    HStack(spacing:8) {
                        Text("Add to section").font(Desk.font(size: 11.5, weight: .medium)).foregroundStyle(Desk.secondary).fixedSize()
                        TextField("Service section", text: Binding(get: { state.section }, set: { edit(["section": $0]) }))
                            .textFieldStyle(.plain).font(Desk.font(size: 12.5)).deskField()
                        Menu {
                            ForEach(browser.sectionNames(in: store),id: \.self) { name in Button(name) { edit(["section": name]) } }
                        } label: { Image(systemName:"list.bullet") }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Choose service section")
                        Button("Add to service") { add() }.buttonStyle(DeskControl(primary:true))
                            .disabled(!state.canAdd)
                    }
                    .padding(.leading, 16).padding(.trailing, 8).frame(height: 46)
                    .deskGlass(in: Capsule())
                    .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, Desk.panelInset)
                }
            } else if state.mode == .words, state.searched {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:2) {
                        if state.matches.isEmpty, browser.issue == nil { Text("No matching verses.").foregroundStyle(Desk.secondary).padding() }
                        ForEach(state.matches) { verse in
                            Button { edit(["action": "preview", "reference": verse.reference]) } label: {
                                VStack(alignment:.leading,spacing:3) {
                                    Text(verse.reference).font(Desk.font(size: 13, weight: .semibold)).foregroundStyle(Desk.accent)
                                    Text(verbatim:verse.text).font(.system(size: 14, design: .serif)).foregroundStyle(Desk.primary.opacity(0.86)).lineLimit(3)
                                }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal, 12).padding(.vertical, 9).contentShape(Rectangle())
                            }.buttonStyle(DeskRowButton(radius: 10))
                        }
                    }.padding(.horizontal, 10).padding(.vertical, 8)
                }
                if state.offset > 0 || state.hasMore {
                    HStack {
                        Button("Previous") { search(startingAt:max(0, state.offset - browser.pageSize)) }.disabled(state.offset == 0)
                        Spacer()
                        Button("Next") { search(startingAt: state.offset + browser.pageSize) }.disabled(!state.hasMore)
                    }.buttonStyle(DeskControl(floating: true)).padding(.horizontal, 16).padding(.vertical, 10)
                }
            } else { Spacer() }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
        .onAppear { if state.reference == nil && !state.searched && state.mode == .reference && !state.query.isEmpty { search() } }
    }

    private func edit(_ fields: JSONRecord) {
        do { try store.perform("set_scripture_browser", fields) }
        catch { browser.issue = error.localizedDescription }
    }

    private func search(startingAt offset: Int = 0) {
        edit(["action": "search", "offset": offset])
    }

    private func add() {
        do { try store.perform("add_previewed_scripture") }
        catch { browser.issue = error.localizedDescription }
    }

}
