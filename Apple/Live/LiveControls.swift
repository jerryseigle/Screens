import SwiftUI
import UniformTypeIdentifiers

struct LiveClearStrip: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                if let output = store.selectedOutput {
                    ForEach(LiveChannel.allCases) { channel in
                        let active = output.isActive(channel)
                        Button {
                            run("clear_output_channel", ["output_id": output.id, "channel": channel.rawValue])
                        } label: {
                            Label(channel.title, systemImage: channel.symbol)
                                .font(.system(size: 11, weight: active ? .bold : .medium))
                                .padding(.horizontal, 8).frame(height: 28)
                                .foregroundStyle(active ? Desk.live : Desk.secondary)
                                .background(
                                    active ? Desk.live.opacity(0.13) : Desk.inset, in: RoundedRectangle(cornerRadius: 5)
                                )
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(active ? Desk.live.opacity(0.65) : Desk.edge))
                        }.buttonStyle(.plain)
                            .disabled(!active)
                            .accessibilityIdentifier("channel-" + channel.rawValue)
                            .accessibilityLabel("Clear \(channel.title) on \(output.name)")
                            .accessibilityValue(active ? "Active" : "Inactive")
                            .help(active ? "Clear \(channel.title.lowercased()) on \(output.name)" : "No active \(channel.title.lowercased()) on \(output.name)")
                    }
                }
            }.padding(.vertical, 2)
        }
    }
}

struct LiveComposer: View {
    @ObservedObject var store: StudioStore
    let channel: LiveChannel
    let run: DeskRun
    @ObservedObject private var audio = OutputAudio.shared
    @ObservedObject private var navigation = DeskNavigation.shared
    @State private var problem: String?

    private var draft: LiveComposerDraft { navigation.liveDraft ?? LiveComposerDraft(channel: channel, store: store) }
    private var choices: [ServiceItem] { LiveComposerDraft.presentations(for: channel, in: store.service) }
    private func binding<T>(_ field: String, _ key: KeyPath<LiveComposerDraft, T>) -> Binding<T> {
        Binding(get: { draft[keyPath: key] }, set: { run("set_live_draft", [field: $0]) })
    }
    private var mediaItems: [MediaLibraryItem] { MediaLibraryItem.items(in: store.service) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Image(systemName: channel.symbol).font(.title2).foregroundStyle(Desk.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(channel.title).font(.title2.bold())
                        Text(store.selectedOutput?.name ?? "Choose a display").font(.subheadline).foregroundStyle(
                            Desk.secondary)
                    }
                }
                DeskRule()
                if [.message, .stage, .overlay].contains(channel) {
                    Text(channel == .stage ? "Stage direction" : channel == .overlay ? "Corner text" : "Audience message").font(
                        .headline)
                    TextEditor(text: binding("text", \.text)).font(.body).scrollContentBackground(.hidden)
                        .padding(8).frame(minHeight: 96)
                        .background(Desk.inset, in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityLabel("Message text")
                    if channel == .overlay {
                        Picker("Logo", selection: binding("image_id", \.photoID)) {
                            Text("Use corner text").tag("")
                            ForEach(store.service.media.filter { $0.mimeType.hasPrefix("image/") }) { Text($0.name).tag($0.id) }
                        }
                    }
                } else if channel == .media {
                    Picker("Media", selection: binding("media_id", \.mediaID)) {
                        Text("Choose media").tag("")
                        ForEach(mediaItems) { entry in Label(entry.name, systemImage: entry.symbol).tag(entry.id) }
                    }
                } else if channel == .audio {
                    Button {
                        run("set_live_audio_picker", ["open": true])
                    } label: {
                        Label("Import audio", systemImage: "square.and.arrow.down")
                    }.buttonStyle(DeskControl())
                    Picker("Clip", selection: binding("audio_id", \.audioID)) {
                        Text("Choose a clip").tag("")
                        ForEach(audio.clips) { Text($0.name).tag($0.id) }
                    }
                    HStack {
                        Text("Volume")
                        Slider(value: binding("volume", \.volume))
                        Text("\(Int(draft.volume*100))%").monospacedDigit()
                    }
                    Text("Audio plays on this device’s selected sound output.").font(.caption).foregroundStyle(Desk.secondary)
                } else {
                    Text(channel == .announcement ? "Announcement slide" : "Choose a slide").font(.headline)
                    ForEach(choices) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.title).font(.subheadline.bold())
                            ForEach(item.slides) { slide in
                                Button {
                                    run("set_live_draft", ["slide_id": slide.id])
                                } label: {
                                    HStack {
                                        Image(systemName: draft.slideID == slide.id ? "largecircle.fill.circle" : "circle")
                                        Text(slide.label)
                                        Spacer()
                                        Text(slide.text.replacingOccurrences(of: "\n", with: " ")).foregroundStyle(
                                            Desk.secondary
                                        ).lineLimit(1)
                                    }.padding(8).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }.padding(10).background(Desk.inset, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                if let problem { Text(problem).font(.caption).foregroundStyle(Desk.live) }
            }.padding(22).frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                Menu {
                    Button("Send to following displays") { run("send_live_draft_to_service", [:]) }
                        .disabled(!store.outputs.contains { $0.displayLook.followsService })
                } label: {
                    Image(systemName: "rectangle.on.rectangle")
                }.fixedSize().accessibilityLabel("Other destinations").disabled(draft.sendAction(in: store) == nil)
                Button {
                    run("send_live_draft", [:])
                } label: {
                    Label("Send to " + (store.selectedOutput?.name ?? "display"), systemImage: "arrow.up.right.rectangle")
                }
                .disabled(draft.sendAction(in: store) == nil).buttonStyle(DeskControl(primary: true))
            }.padding(12).background(Desk.panel)
        }
        .fileImporter(isPresented: Binding(get: { channel == .audio && navigation.audioPickerOpen }, set: { if navigation.composer == .audio { run("set_live_audio_picker", ["open": $0]) } }), allowedContentTypes: [.audio]) { result in
            do { importAudio([try result.get()]) } catch { problem = error.localizedDescription }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard channel == .audio, !urls.isEmpty else { return false }
            importAudio(urls)
            return true
        }
    }
    private func importAudio(_ urls: [URL]) {
        Task { @MainActor in
            do {
                for url in urls {
                    let data = try await Task.detached(priority: .utility) {
                        guard url.isFileURL else { throw StudioError("Choose a local audio file.") }
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                        guard size <= 32 * 1024 * 1024 else { throw StudioError("Choose audio up to 32 MiB.") }
                        return try Data(contentsOf: url).base64EncodedString()
                    }.value
                    let clip = try await store.performAsync("import_audio_clip", ["name": url.lastPathComponent, "data": data])
                    if navigation.composer == .audio, let id = clip["audio_id"] as? String {
                        try store.perform("set_live_draft", ["audio_id": id])
                    }
                }
                problem = nil
            } catch { problem = error.localizedDescription }
        }
    }
}
