import SwiftUI

/// New broadcast: where it goes, what viewers see and when it starts, already filled in with the usual details so most
/// weeks it is one click. The same sheet changes a broadcast that is scheduled.
struct StreamSheet: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var youTube = YouTubeLive.shared
    @ObservedObject private var broadcast = BroadcastCoordinator.shared
    @ObservedObject private var destinations = StreamDestinations.shared
    @ObservedObject private var choices = ScreenChoices.shared

    private var details: StreamDetails { youTube.details }
    private var editing: Bool { youTube.sheet == .edit }
    private var setups: [StreamSetup] { store.showSetup.streamSetups }
    private var setup: StreamSetup? { setups.first { $0.details == details } }
    private var existing: YouTubeAPI.Broadcast? { toYouTube && !later ? youTube.waiting.first { $0.id == youTube.chosenBroadcastID } : nil }
    private var setupName: String { choices.field("broadcast", "setup_name") }
    private var signedIn: [StreamDestinations.Destination] { destinations.chosen.filter(\.signedIn) }
    private var toYouTube: Bool { signedIn.contains { $0.service.signIn == .youTube } }
    private var later: Bool { youTube.starts != nil }
    private var busy: Bool { youTube.phase == .preparing || youTube.working || broadcast.configuring }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(editing ? "Edit broadcast" : "New broadcast").font(.title3.weight(.semibold))
                Spacer()
                if !editing, existing == nil, !signedIn.isEmpty { setupsMenu }
            }.padding([.horizontal, .top], 20)
            Form {
                if editing {
                    StreamDetailFields(details: details, set: set, choosePicture: choosePicture, editing: true, day: youTube.starts ?? Date())
                    Section { time("Starts") }
                } else {
                    if !later { places }
                    if toYouTube, !later, !youTube.waiting.isEmpty { source }
                    if let existing { chosen(existing) }
                    else if !signedIn.isEmpty || later {
                        StreamDetailFields(details: details, set: set, choosePicture: choosePicture, youTube: toYouTube || later, day: youTube.starts ?? Date())
                        if toYouTube || later { when }
                        keep
                    }
                }
            }
            .formStyle(.grouped)
            if let issue = broadcast.controlIssue {
                Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 8)
            }
            Divider()
            footer.padding(.horizontal, 20).padding(.vertical, 14)
        }
        .deskSheetSize(width: 560, height: signedIn.isEmpty && !later && !editing ? 340 : 660)
        .interactiveDismissDisabled(busy)
    }

    /// Why the button at the bottom can't be pressed yet.
    private var missing: String? {
        if editing { return nil }
        if !later {
            if destinations.chosen.isEmpty { return "Turn on a place to stream to." }
            if let place = destinations.needingKey.first { return "Paste \(place.name)'s stream key." }
        }
        return (toYouTube || later) && existing == nil && details.madeForKids == nil ? "Answer Made for kids." : nil
    }

    private var footer: some View {
        HStack {
            if busy {
                ProgressView().controlSize(.small)
                Text(youTube.working ? "Saving on YouTube…" : "Getting everything ready…").foregroundStyle(.secondary)
            } else if let missing {
                Text(missing).font(.callout).foregroundStyle(.secondary)
            } else if !editing, !later, !destinations.chosen.isEmpty {
                Text("Needs about \(destinations.uploadNeeded(kbps: broadcast.settings.kbps).formatted(.number.precision(.fractionLength(0...1)))) Mb/s of upload").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") { run("set_stream_sheet", ["sheet": "none"]) }.keyboardShortcut(.cancelAction).disabled(busy)
            if editing {
                Button("Save") { action("update_youtube_broadcast", ["broadcast_id": youTube.chosenBroadcastID ?? ""]) }.keyboardShortcut(.defaultAction).disabled(busy)
            } else if later {
                Button("Schedule") { action("schedule_youtube_broadcast") }.keyboardShortcut(.defaultAction).disabled(busy || missing != nil)
            } else {
                Button("Start Stream") { action("start_stream") }.keyboardShortcut(.defaultAction).disabled(busy || missing != nil)
            }
        }
    }

    // MARK: Where it goes

    private var places: some View {
        Section {
            ForEach(destinations.all) { StreamDestinationRow(store: store, destination: $0) }
        } header: {
            HStack {
                Text("Stream to")
                Spacer()
                Button("Set Up…") { run("open_settings", ["page": SettingsPage.streaming.rawValue]) }.linkButton().font(.callout)
            }
        }
    }

    /// A new broadcast, or one that is already on the channel.
    private var source: some View {
        Section {
            Picker(selection: Binding(get: { youTube.chosenBroadcastID ?? "" }, set: { run("set_stream_sheet", ["broadcast_id": $0]) })) {
                Text("A new one").tag("")
                Section("Already on YouTube") { ForEach(youTube.waiting) { Text(label($0)).tag($0.id) } }
            } label: {
                Text("Broadcast")
                Text(existing != nil && existing?.id == youTube.due?.id ? "This one is scheduled for about now, so Screens picked it." : "Make a new one, or use one that is scheduled.")
            }
        }
    }

    private func label(_ broadcast: YouTubeAPI.Broadcast) -> String {
        if broadcast.isLive { return broadcast.title + " (live now)" }
        return broadcast.title + (broadcast.starts.map { " (" + $0.formatted(date: .abbreviated, time: .shortened) + ")" } ?? "")
    }

    private func chosen(_ broadcast: YouTubeAPI.Broadcast) -> some View {
        Section {
            LabeledContent("Title", value: broadcast.title)
            LabeledContent("Who can watch", value: StreamDetails.Privacy(rawValue: broadcast.privacy)?.title ?? broadcast.privacy)
            LabeledContent("Made for kids", value: broadcast.madeForKids ? "Yes" : "No")
        } footer: {
            HStack {
                if !broadcast.isLive { Button("Edit…") { run("set_stream_sheet", ["sheet": "edit", "broadcast_id": broadcast.id]) } }
                Spacer()
            }
        }
    }

    // MARK: When

    private var when: some View {
        Section {
            Picker("Start", selection: Binding(get: { later }, set: { setTime($0 ? YouTubeLive.nextHour : nil) })) {
                Text("Now").tag(false)
                Text("Later").tag(true)
            }.pickerStyle(.segmented)
            if later { time("Day and time") }
        } footer: {
            if later { Text("It appears on your channel now, so people can find it and set a reminder. Press Start stream that day and Screens picks it by itself.").foregroundStyle(.secondary) }
        }
    }

    private func time(_ title: String) -> some View {
        DatePicker(title, selection: Binding(get: { youTube.starts ?? YouTubeLive.nextHour }, set: { setTime($0) }), displayedComponents: [.date, .hourAndMinute])
    }

    private func setTime(_ date: Date?) { run("set_stream_sheet", ["starts": date.map { ISO8601DateFormatter().string(from: $0) } ?? ""]) }

    // MARK: Using the details again

    private var setupsMenu: some View {
        Menu {
            Toggle("Usual details", isOn: Binding(get: { details == youTube.usual }, set: { _ in set(youTube.usual.fieldValues) }))
            if !setups.isEmpty {
                Section("Saved setups") {
                    ForEach(setups) { item in Toggle(item.name, isOn: Binding(get: { setup?.id == item.id }, set: { _ in set(["setup_id": item.id]) })) }
                }
            }
        } label: { Label(details == youTube.usual ? "Usual details" : setup?.name ?? "Changed for this one", systemImage: "list.bullet.rectangle") }
            .fixedSize()
    }

    private var keep: some View {
        Section {
            if details != youTube.usual {
                LabeledContent {
                    Button("Use Every Time") { run("set_usual_stream_details", ["from_sheet": true]) }
                } label: {
                    Text("Make these the usual details")
                    Text("Otherwise they are only for this broadcast.")
                }
            }
            if let setup {
                LabeledContent("Saved as \(setup.name)") {
                    Button("Delete Setup") { run("delete_stream_setup", ["setup_id": setup.id]) }
                }
            } else {
                LabeledContent {
                    HStack {
                        TextField("", text: Binding(get: { setupName }, set: { run("set_page_fields", ["page": "broadcast", "values": ["setup_name": $0]]) }), prompt: Text("Wednesday Night"))
                            .labelsHidden().frame(width: 150)
                        Button("Save") { save() }.disabled(setupName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } label: {
                    Text("Save as a setup")
                    Text("For another kind of service, with one choice.")
                }
            }
        }
    }

    /// Saving under a name already used changes that setup.
    private func save() {
        let name = setupName.trimmingCharacters(in: .whitespaces)
        var args = details.fieldValues
        args["name"] = name
        args["setup_id"] = setups.first { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }?.id
        run("save_stream_setup", args)
        if broadcast.controlIssue == nil { run("set_page_fields", ["page": "broadcast", "values": ["setup_name": ""]]) }
    }

    private func choosePicture() { run("open_file_chooser", ["purpose": "stream_picture"]) }
    private func set(_ fields: JSONRecord) { run("set_stream_details", fields) }

    private func run(_ name: String, _ args: JSONRecord) {
        do { try store.perform(name, args); broadcast.controlIssue = nil } catch { broadcast.controlIssue = error.localizedDescription }
    }

    private func action(_ name: String, _ args: JSONRecord = [:]) {
        Task { @MainActor in
            do { _ = try await store.performAsync(name, args); broadcast.controlIssue = nil } catch { broadcast.controlIssue = error.localizedDescription }
        }
    }
}
