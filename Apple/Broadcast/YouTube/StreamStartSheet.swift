import SwiftUI

/// What YouTube is told before a stream starts: a saved setup, a broadcast already on the channel, or new words. The
/// last stream's details are already filled in, so most weeks this is one click.
struct StreamStartSheet: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var youTube = YouTubeLive.shared
    @ObservedObject private var broadcast = BroadcastCoordinator.shared
    @ObservedObject private var choices = ScreenChoices.shared
    @Environment(\.dismiss) private var dismiss

    private var details: StreamDetails { youTube.details }
    private var setups: [StreamSetup] { store.showSetup.streamSetups }
    private var setup: StreamSetup? { setups.first { $0.details == details } }
    private var existing: YouTubeAPI.Broadcast? { youTube.waiting.first { $0.id == youTube.chosenBroadcastID } }
    private var setupName: String { choices.field("broadcast", "setup_name") }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Start a stream").font(.title3.weight(.semibold))
                Spacer()
                Text(youTube.account.channel?.title ?? "").foregroundStyle(.secondary).lineLimit(1)
            }.padding([.horizontal, .top], 20)
            Form {
                Section { source }
                if let existing { chosen(existing) } else { fields }
            }
            .formStyle(.grouped)
            if let issue = broadcast.controlIssue {
                Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 10)
            }
            HStack {
                if youTube.phase == .preparing {
                    ProgressView().controlSize(.small)
                    Text("Getting YouTube ready…").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(youTube.phase == .preparing)
                Button("Start Stream") { start() }.keyboardShortcut(.defaultAction)
                    .disabled(youTube.phase == .preparing || (existing == nil && details.madeForKids == nil))
            }.padding([.horizontal, .bottom], 20)
        }
        .frame(width: 520, height: 600)
    }

    private var source: some View {
        Picker(selection: Binding(get: { youTube.chosenBroadcastID.map { "broadcast:" + $0 } ?? setup.map { "setup:" + $0.id } ?? "" }, set: choose)) {
            Text("New details").tag("")
            if !setups.isEmpty {
                Section("Saved setups") { ForEach(setups) { Text($0.name).tag("setup:" + $0.id) } }
            }
            if !youTube.waiting.isEmpty {
                Section("Already on YouTube") {
                    ForEach(youTube.waiting) { Text(label($0)).tag("broadcast:" + $0.id) }
                }
            }
        } label: {
            Text("Use")
            Text(youTube.loadingWaiting ? "Looking for streams already on your channel…" : "A saved setup, or a stream you made on YouTube.")
        }
    }

    private func label(_ broadcast: YouTubeAPI.Broadcast) -> String {
        if broadcast.isLive { return broadcast.title + " (live now)" }
        return broadcast.title + (broadcast.starts.map { " (" + $0.formatted(date: .abbreviated, time: .shortened) + ")" } ?? "")
    }

    private func choose(_ tag: String) {
        if tag.hasPrefix("broadcast:") { run("set_stream_sheet", ["broadcast_id": String(tag.dropFirst(10))]); return }
        if youTube.chosenBroadcastID != nil { run("set_stream_sheet", ["broadcast_id": ""]) }
        if tag.hasPrefix("setup:") { run("set_stream_details", ["setup_id": String(tag.dropFirst(6))]) }
    }

    @ViewBuilder private func chosen(_ broadcast: YouTubeAPI.Broadcast) -> some View {
        Section {
            LabeledContent("Title", value: broadcast.title)
            LabeledContent("Who can watch", value: StreamDetails.Privacy(rawValue: broadcast.privacy)?.title ?? broadcast.privacy)
            LabeledContent("Made for kids", value: broadcast.madeForKids ? "Yes" : "No")
        } footer: {
            Text("Change these in YouTube Studio.")
        }
    }

    @ViewBuilder private var fields: some View {
        Section {
            TextField("Title", text: field("title", details.title), prompt: Text("What viewers see"))
            TextField("Description", text: field("description", details.description), prompt: Text("Optional"), axis: .vertical).lineLimit(2...5)
            if details.title.contains(StreamDetails.dateMark) || details.description.contains(StreamDetails.dateMark) {
                LabeledContent("Today's title", value: details.filled().title)
            }
        } footer: {
            Text("Type {date} where the day should go, so the same words work every week.")
        }
        Section {
            Picker(selection: field("privacy", details.privacy.rawValue)) {
                ForEach(StreamDetails.Privacy.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
            } label: {
                Text("Who can watch")
                Text(details.privacy.detail)
            }
            Picker(selection: Binding(get: { details.madeForKids.map { $0 ? "yes" : "no" } ?? "" }, set: { if !$0.isEmpty { run("set_stream_details", ["made_for_kids": $0 == "yes"]) } })) {
                if details.madeForKids == nil { Text("Choose…").tag("") }
                Text("No").tag("no")
                Text("Yes").tag("yes")
            } label: {
                Text("Made for kids")
                Text(details.madeForKids == true ? "YouTube turns off chat and comments." : "YouTube asks this for every video.")
            }
            Picker("Category", selection: field("category_id", details.categoryID)) {
                ForEach(StreamDetails.categories, id: \.id) { Text($0.title).tag($0.id) }
            }
            Picker(selection: field("latency", details.latency.rawValue)) {
                ForEach(StreamDetails.Latency.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
            } label: {
                Text("Delay for viewers")
                Text("Normal is the smoothest to watch. Low lets you answer the chat sooner.")
            }
            Toggle("Let viewers pause and go back", isOn: field("dvr", details.dvr))
        }
        Section {
            if let setup {
                LabeledContent("Saved as \(setup.name)") {
                    Button("Delete Setup") { run("delete_stream_setup", ["setup_id": setup.id]) }
                }
            } else {
                LabeledContent {
                    HStack {
                        TextField("", text: Binding(get: { setupName }, set: { run("set_page_fields", ["page": "broadcast", "values": ["setup_name": $0]]) }), prompt: Text("Sunday Service"))
                            .labelsHidden().frame(width: 150)
                        Button("Save") { save() }.disabled(setupName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } label: {
                    Text("Save as a setup")
                    Text("Use the same details again with one choice.")
                }
            }
        }
    }

    /// Saving under a name already used changes that setup.
    private func save() {
        let name = setupName.trimmingCharacters(in: .whitespaces)
        var args = details.record.filter { $0.key != "title_today" }
        args["name"] = name
        args["setup_id"] = setups.first { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }?.id
        run("save_stream_setup", args)
        if broadcast.controlIssue == nil { run("set_page_fields", ["page": "broadcast", "values": ["setup_name": ""]]) }
    }

    private func field<Value>(_ name: String, _ value: Value) -> Binding<Value> {
        Binding(get: { value }, set: { run("set_stream_details", [name: $0]) })
    }

    private func run(_ name: String, _ args: JSONRecord) {
        do { try store.perform(name, args); broadcast.controlIssue = nil } catch { broadcast.controlIssue = error.localizedDescription }
    }

    private func start() {
        Task { @MainActor in
            do { _ = try await store.performAsync("start_stream") } catch { broadcast.controlIssue = error.localizedDescription }
        }
    }
}
