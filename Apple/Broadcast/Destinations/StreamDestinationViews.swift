import SwiftUI

/// A service's tile: its color with a symbol or its first letters. Screens draws these itself and uses no service's logo.
struct StreamServiceTile: View {
    let service: StreamService
    var size: CGFloat = 30
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).fill(Color(slideHex: service.tint).gradient)
            .frame(width: size, height: size)
            .overlay {
                Group {
                    if let symbol = service.symbol { Image(systemName: symbol).font(.system(size: size * 0.44, weight: .semibold)) }
                    else { Text(service.initials).font(.system(size: size * (service.initials.count > 1 ? 0.38 : 0.5), weight: .bold, design: .rounded)) }
                }.foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

/// Typing a stream key. It is never shown again, only replaced, and goes straight to the command that keeps it.
struct StreamKeyField: View {
    let saved: Bool
    let commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        SecureField("", text: $text, prompt: Text(saved ? "Saved" : "Paste the stream key")).labelsHidden()
            .focused($focused)
            .onSubmit(save)
            .onChange(of: text) { old, next in if next.count > old.count + 5 { save() } }
            .onChange(of: focused) { _, isFocused in if !isFocused { save() } }
    }

    private func save() {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        commit(text)
        text = ""
    }
}

/// Settings › Streaming › Stream to: every destination with its switch, and the button that adds another.
struct StreamDestinationsSection: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var destinations = StreamDestinations.shared
    @ObservedObject private var broadcast = BroadcastCoordinator.shared
    @ObservedObject private var youTube = YouTubeAccount.shared
    @ObservedObject private var twitch = TwitchAccount.shared

    var body: some View {
        Section {
            if destinations.all.isEmpty {
                Text("Add YouTube, Facebook or anywhere else you stream. You set each one up once.").foregroundStyle(.secondary)
            }
            ForEach(destinations.all) { row($0) }
            HStack {
                if youTube.signingIn || twitch.signingIn {
                    ProgressView().controlSize(.small)
                    Text("Finish signing in with the page in your browser.").foregroundStyle(.secondary)
                    Button("Cancel") { run(youTube.signingIn ? "cancel_youtube_sign_in" : "cancel_twitch_sign_in", [:]) }
                }
                Spacer()
                Button("Add Destination…") { run("set_stream_destination_form", ["open": true]) }
            }
        } header: {
            Text("Stream to")
        } footer: {
            if destinations.chosen.count > 0 {
                Text("The stream goes to every one that is on, with the same picture and sound. Together they need about \(destinations.uploadNeeded(kbps: broadcast.settings.kbps).formatted(.number.precision(.fractionLength(0...1)))) Mb/s of upload.")
                    .foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: Binding(get: { destinations.form != nil }, set: { if !$0, destinations.form != nil { run("set_stream_destination_form", ["open": false]) } })) {
            StreamDestinationSheet(store: store)
        }
    }

    private func row(_ destination: StreamDestinations.Destination) -> some View {
        let ended = destination.signedIn && (destination.service.signIn == .twitch ? twitch.expired : youTube.expired)
        return HStack(spacing: 12) {
            StreamServiceTile(service: destination.service)
            VStack(alignment: .leading, spacing: 2) {
                Text(destination.name)
                Text(destinations.detail(destination)).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            if ended { Button("Sign In…") { signIn(destination.serviceID, store: store) } }
            Menu {
                if destination.signedIn {
                    Button { signOut(destination) } label: { MenuPictureLabel("Sign Out", systemImage: "rectangle.portrait.and.arrow.right") }
                } else {
                    Button { run("set_stream_destination_form", ["destination_id": destination.id]) } label: { MenuPictureLabel("Edit…", systemImage: "pencil") }
                    if destination.service.keyURL != nil {
                        Button { run("open_stream_key_page", ["service": destination.serviceID]) } label: { MenuPictureLabel("Open Stream Key Page", systemImage: "key") }
                    }
                    Divider()
                    Button { run("remove_stream_destination", ["destination_id": destination.id]) } label: { MenuPictureLabel("Remove", systemImage: "trash") }
                }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More for \(destination.name)").accessibilityLabel("More for \(destination.name)")
            Toggle("", isOn: Binding(get: { destination.enabled }, set: { run("update_stream_destination", ["destination_id": destination.id, "enabled": $0]) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(broadcast.streaming && destination.signedIn)
                .accessibilityLabel("Stream to \(destination.name)")
        }
    }

    private func signOut(_ destination: StreamDestinations.Destination) {
        Task { @MainActor in
            if destination.service.signIn == .twitch {
                do { _ = try await store.performAsync("sign_out_twitch") } catch { twitch.report(error) }
            } else {
                do { _ = try await store.performAsync("sign_out_youtube") } catch { youTube.report(error) }
            }
        }
    }
}

/// Opens a service's sign-in page. What goes wrong shows in an alert on the Settings page.
@MainActor
private func signIn(_ service: String, store: StudioStore) {
    Task { @MainActor in
        if service == StreamService.SignIn.twitch.rawValue {
            do { _ = try await store.performAsync("sign_in_twitch") } catch { TwitchAccount.shared.report(error) }
        } else {
            do { _ = try await store.performAsync("sign_in_youtube") } catch { YouTubeAccount.shared.report(error) }
        }
    }
}

/// Adding a destination: pick the service, then sign in, or paste its key. The same second step edits one.
struct StreamDestinationSheet: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var destinations = StreamDestinations.shared
    /// The stream key is a secret, so it stays on screen only until Add or Save takes it.
    @State private var key = ""

    private var form: StreamDestinations.Form { destinations.form ?? .init() }
    private var service: StreamService? { form.serviceID.map(StreamService.named) }
    private var editing: StreamDestinations.Destination? { destinations.all.first { $0.id == form.destinationID } }

    var body: some View {
        VStack(spacing: 0) {
            if let service { setUp(service) } else { choose }
        }
        .frame(width: 560, height: 560)
    }

    private func set(_ fields: JSONRecord) { _ = try? store.perform("set_stream_destination_form", fields) }
    private func text(_ name: String, _ value: String) -> Binding<String> { Binding(get: { value }, set: { set([name: $0]) }) }

    // MARK: Choosing the service

    private var choose: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Where do you want to stream?").font(.title3.weight(.semibold))
                Spacer()
                TextField("", text: text("search", form.search), prompt: Text("Search services")).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 180)
            }.padding(20)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    let found = StreamService.search(form.search)
                    ForEach(StreamService.Group.allCases, id: \.self) { group in
                        let services = found.filter { $0.group == group }
                        if !services.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(group.title).font(.headline)
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                                    ForEach(services) { tile($0) }
                                }
                            }
                        }
                    }
                    if found.isEmpty {
                        HStack {
                            Text("Not listed? Any service with an RTMP address and a stream key works.").foregroundStyle(.secondary)
                            Button("Other Service…") { set(["service": StreamService.customID]) }
                        }
                    }
                }.padding(.horizontal, 20).padding(.bottom, 16)
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { set(["open": false]) }.keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 20).padding(.vertical, 14)
        }
    }

    private func tile(_ service: StreamService) -> some View {
        Button { set(["service": service.id]) } label: {
            HStack(spacing: 9) {
                StreamServiceTile(service: service, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(service.name).lineLimit(1)
                    if StreamDestinations.canSignIn(service) { Text("Sign in").font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            .padding(8).frame(maxWidth: .infinity, minHeight: 46)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    // MARK: Setting it up

    private func setUp(_ service: StreamService) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                StreamServiceTile(service: service, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(editing?.name ?? (service.id == StreamService.customID ? "Another service" : "Stream to \(service.name)")).font(.title3.weight(.semibold))
                    if !service.note.isEmpty { Text(service.note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer()
            }.padding([.horizontal, .top], 20)
            Form {
                if editing == nil, StreamDestinations.canSignIn(service), let way = service.signIn { signInSection(service, way) }
                keySection(service)
            }.formStyle(.grouped)
            if !destinations.issue.isEmpty {
                Label(destinations.issue, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 10)
            }
            Divider()
            HStack {
                if editing == nil { Button("Back") { key = ""; set(["service": ""]) } }
                Spacer()
                Button("Cancel") { key = ""; set(["open": false]) }.keyboardShortcut(.cancelAction)
                Button(editing == nil ? "Add" : "Save") { save(service) }.keyboardShortcut(.defaultAction)
                    .disabled(form.server.isEmpty || (editing == nil && key.isEmpty && !form.newKeyEachTime))
            }.padding(.horizontal, 20).padding(.vertical, 14)
        }
    }

    private func signInSection(_ service: StreamService, _ way: StreamService.SignIn) -> some View {
        Section {
            let already = destinations.signedIn(way) != nil
            LabeledContent {
                Button("Sign In…") { set(["open": false]); signIn(service.id, store: store) }.buttonStyle(.borderedProminent).disabled(already)
            } label: {
                Text(already ? "Already signed in" : "Sign in with your browser")
                Text(way == .youTube ? "Screens makes each broadcast, picks the server, gets the key and shows the chat. Nothing to copy."
                     : "Screens gets the key and sets the title. Nothing to copy.")
            }
        } header: { Text("Easiest") }
    }

    private func keySection(_ service: StreamService) -> some View {
        Section {
            TextField("Name", text: text("name", form.name), prompt: Text(service.id == StreamService.customID ? "Such as Church website" : service.name))
            TextField("Server", text: text("server", form.server), prompt: Text("rtmps://"))
            SecureField("Stream key", text: $key, prompt: Text(editing?.hasKey == true ? "Saved" : "Paste it here"))
            Toggle(isOn: Binding(get: { form.newKeyEachTime }, set: { set(["new_key_each_time": $0]) })) {
                Text("The key changes every time")
                Text("Screens asks for the new one before each stream.")
            }
        } header: {
            if editing == nil, StreamDestinations.canSignIn(service) { Text("Or use a stream key") }
        } footer: {
            HStack {
                if service.keyURL != nil {
                    Button("Get Your Stream Key…") { run("open_stream_key_page", ["service": service.id]) }
                }
                Text(service.id == StreamService.customID ? "The service gives you both. The key stays in this Mac's Keychain." : "The key stays in this Mac's Keychain.").foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    private func run(_ name: String, _ args: JSONRecord) { _ = try? store.perform(name, args) }

    private func save(_ service: StreamService) {
        var fields: JSONRecord = ["name": form.name, "server": form.server, "new_key_each_time": form.newKeyEachTime]
        if !key.isEmpty { fields["key"] = key }
        if let editing { fields["destination_id"] = editing.id } else { fields["service"] = service.id }
        run(editing == nil ? "add_stream_destination" : "update_stream_destination", fields)
        if destinations.form == nil { key = "" }
    }
}

/// The places a stream goes, in the sheet that starts it and on the Live page: how each is doing, its switch, and its key
/// when it needs one for this stream.
struct StreamDestinationRow: View {
    @ObservedObject var store: StudioStore
    let destination: StreamDestinations.Destination
    @ObservedObject private var destinations = StreamDestinations.shared
    @ObservedObject private var broadcast = BroadcastCoordinator.shared

    var body: some View {
        let state = destinations.status(destination)
        HStack(spacing: 10) {
            StreamServiceTile(service: destination.service, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(destination.name).font(Desk.font(size: 12.5, weight: .medium))
                Text(destinations.detail(destination)).font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            if destination.enabled, !destination.signedIn, !destination.hasKey {
                StreamKeyField(saved: false) { run(["key": $0]) }.textFieldStyle(.roundedBorder).frame(width: 170)
            }
            if broadcast.streaming, destination.enabled { DeskPill(text: state == .onAir ? "LIVE" : state.rawValue, color: state == .onAir ? Desk.live : Desk.secondary) }
            Toggle("", isOn: Binding(get: { destination.enabled }, set: { run(["enabled": $0]) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                .disabled(broadcast.streaming && (destination.signedIn || (destination.enabled && destinations.chosen.count == 1)))
                .accessibilityLabel("Stream to \(destination.name)")
        }.frame(minHeight: 34)
    }

    private func run(_ fields: JSONRecord) {
        do { try store.perform("update_stream_destination", fields.merging(["destination_id": destination.id]) { value, _ in value }); broadcast.controlIssue = nil }
        catch { broadcast.controlIssue = error.localizedDescription }
    }
}
