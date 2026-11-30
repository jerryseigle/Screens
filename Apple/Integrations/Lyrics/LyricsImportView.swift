import SwiftUI

@MainActor
final class LyricImportDraft: ObservableObject {
    static let shared = LyricImportDraft()
    @Published private(set) var text = ""
    @Published private(set) var section = "Worship"
    @Published private(set) var includesCredits = false

    var inputs: JSONRecord { ["text": text, "section": section, "include_credits_slide": includesCredits] }

    func register(in store: StudioStore) {
        let fields = [
            CommandField("text", "string", "Lyric sheet in the operator's import form.", required: false),
            CommandField("section", "string", "Destination section.", required: false),
            CommandField("include_credits_slide", "boolean", "Append a slide with the source credits.", required: false)
        ]
        store.registerNativeTool(name: "get_lyric_import_draft", description: "Read the operator's unsaved lyric import fields. preview_lyrics_text and import_lyrics_text accept these fields directly.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure(fields), readOnly: true) { [self] _ in inputs }
        store.registerNativeTool(name: "set_lyric_import_draft", description: "Update the visible lyric import fields without importing or changing any outputs. Open the lyrics workspace to show the draft.",
                                 inputs: CommandField.structure(fields), outputSchema: PresentationCommands.ack) { [self] args in
            if let value = args["text"] as? String { text = value }
            if let value = args["section"] as? String { section = value }
            if let value = args["include_credits_slide"] as? Bool { includesCredits = value }
            return ["ok": true]
        }
        store.registerNativeTool(name: "finish_lyric_import", description: "Finish the operator's lyric draft. Accept to add the reviewed song and credits, or discard to cancel. Return to Run after either choice.",
                                 inputs: CommandField.structure([CommandField("accept", "boolean", "Add the song if true, discard this draft if false.")]),
                                 outputSchema: PresentationCommands.ack) { [self, weak store] args in
            guard let store else { throw StudioError("The service workspace has closed.") }
            if args["accept"] as? Bool == true { try store.perform("import_lyrics_text", inputs) }
            text = ""
            section = "Worship"
            includesCredits = false
            try store.perform("open_workspace_view", ["view": "run"])
            return ["ok": true]
        }
    }
}

struct LyricsImportView: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var draft = LyricImportDraft.shared
    private func finish(accept: Bool) {
        do { try store.perform("finish_lyric_import", ["accept": accept]) }
        catch { errorMessage = error.localizedDescription }
    }
    private func edit(_ fields: JSONRecord) {
        do { try store.perform("set_lyric_import_draft", fields) }
        catch { errorMessage = error.localizedDescription }
    }
    @State private var errorMessage: String?
    private var preview: ServiceItem? {
        guard let item = try? store.perform("preview_lyrics_text", draft.inputs)["item"] else { return nil }
        return try? StudioJSON.decode(ServiceItem.self, from: item)
    }

    var body: some View {
        let preview = self.preview
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                DeskSymbolTile(symbol: "music.note.list")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Import lyrics").font(Desk.font(size: 20, weight: .semibold)).tracking(-0.3)
                    Text("Paste a song with its title on the first line, or open a SongSelect text export.")
                        .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary).lineLimit(2)
                }
                Spacer(minLength: 8)
                Button("Cancel") { finish(accept: false) }.buttonStyle(DeskControl(floating: true)).keyboardShortcut(.cancelAction)
                Button("Add to service") { finish(accept: true) }.buttonStyle(DeskControl(primary: true))
                    .disabled(preview == nil || draft.section.trimmingCharacters(in: .whitespaces).isEmpty)
            }.padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 12)
            DeskPageColumn(maxWidth: 720) {
                DeskSection(title: "Lyric sheet") {
                    Button {
                        do { try store.perform("choose_lyric_file") }
                        catch { errorMessage = error.localizedDescription }
                    } label: { Label("Choose text file…", systemImage: "doc.text") }.buttonStyle(DeskControl())
                } content: {
                    VStack(alignment: .leading, spacing: 12) {
                        TextEditor(text: Binding(get: { draft.text }, set: { edit(["text": $0]) }))
                            .font(.system(size: 13)).scrollContentBackground(.hidden)
                            .padding(6).frame(minHeight: 150)
                            .background(.black.opacity(0.22), in: Desk.rounded(8))
                            .overlay { Desk.rounded(8).strokeBorder(Desk.edge.opacity(0.7), lineWidth: 1).allowsHitTesting(false) }
                            .accessibilityLabel("Song title, lyrics and credits")
                        LabeledContent {
                            TextField("Service section", text: Binding(get: { draft.section }, set: { edit(["section": $0]) }))
                                .textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                        } label: {
                            Text("Service section").font(Desk.font(size: 12.5, weight: .medium))
                        }
                    }
                    .deskCard(padding: 14)
                }
                if let item = preview {
                    DeskSection(title: "Import preview", detail: item.title) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(item.slides.enumerated()), id: \.offset) { index, slide in
                                if index > 0 { DeskRule() }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(slide.label).font(Desk.font(size: 10.5, weight: .semibold)).foregroundStyle(Desk.accent)
                                    Text(slide.text).font(Desk.font(size: 13))
                                }.padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            if let credits = item.songCredits?.sourceFooter {
                                DeskRule()
                                Text(credits).font(.caption).foregroundStyle(Desk.secondary).padding(.vertical, 9)
                                Toggle("Add credits slide", isOn: Binding(get: { draft.includesCredits }, set: { edit(["include_credits_slide": $0]) }))
                                    .toggleStyle(.switch).controlSize(.small).font(Desk.font(size: 12.5, weight: .medium))
                                    .padding(.bottom, 9)
                            }
                        }
                        .padding(.horizontal, 14)
                        .deskCard(padding: 0)
                    }
                }
                if let errorMessage { Text(errorMessage).foregroundStyle(Desk.live) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
