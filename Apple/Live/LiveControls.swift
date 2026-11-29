import SwiftUI
import UniformTypeIdentifiers

struct LiveClearStrip: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun

    var body: some View {
        if let output = store.selectedOutput {
            ViewThatFits(in: .horizontal) {
                segments(on: output).modifier(LayerControlSurface())
                ScrollView(.horizontal, showsIndicators: false) {
                    segments(on: output)
                }
                .fixedSize(horizontal: false, vertical: true)
                .modifier(LayerControlSurface())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 2)
            .padding(.vertical, 3)
        }
    }

    private func segments(on output: StudioOutput) -> some View {
        HStack(spacing: 0) {
            ForEach(LiveChannel.allCases) { channel in
                if channel != LiveChannel.allCases.first {
                    Divider().frame(height: 15).accessibilityHidden(true)
                }
                layerButton(channel, on: output)
            }
        }
        .fixedSize()
    }

    private func layerButton(_ channel: LiveChannel, on output: StudioOutput) -> some View {
        let active = output.isActive(channel)
        return Button {
            run("clear_output_channel", ["output_id": output.id, "channel": channel.rawValue])
        } label: {
            HStack(spacing: 5) {
                Image(systemName: channel.symbol)
                    .overlay(alignment: .topLeading) {
                        if active {
                            ActiveLayerLight().frame(width: 4, height: 4)
                                .offset(x: -5, y: -1).accessibilityHidden(true)
                        }
                    }
                Text(channel.title).lineLimit(1)
            }
            .font(Desk.font(size: 12, weight: .semibold))
            .foregroundStyle(active ? Desk.live : Desk.secondary)
            .padding(.horizontal, 12)
            #if os(iOS)
            .frame(minHeight: 44)
            #else
            .frame(minHeight: 25)
            #endif
            .contentShape(Rectangle())
        }
        .buttonStyle(LayerSegmentStyle())
        .background {
            if active { Rectangle().fill(Desk.live.opacity(0.11)).allowsHitTesting(false) }
        }
        .disabled(!active)
        .accessibilityIdentifier("channel-" + channel.rawValue)
        .accessibilityLabel("Clear \(channel.title) on \(output.name)")
        .accessibilityValue(active ? "Active" : "Inactive")
        .help(active ? "Clear \(channel.title.lowercased()) on \(output.name)" : "No active \(channel.title.lowercased()) on \(output.name)")
    }
}

private struct LayerSegmentStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

private struct LayerControlSurface: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, iOS 26, *) {
            content.clipShape(Capsule()).glassEffect(.regular, in: Capsule())
        } else {
            content.clipShape(Capsule())
                .background(.regularMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(.quaternary, lineWidth: 1).allowsHitTesting(false) }
        }
    }
}

struct ClearAllButton: View {
    let active: Bool
    let action: () -> Void

    var body: some View {
        styledButton
            .buttonBorderShape(.capsule)
            .controlSize(.regular)
            .disabled(!active)
            .fixedSize()
    }

    @ViewBuilder private var styledButton: some View {
        if #available(macOS 26, iOS 26, *) {
            button.buttonStyle(.glass)
        } else {
            button.buttonStyle(.bordered).tint(active ? Desk.live : .gray)
        }
    }

    private var button: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "xmark.circle")
                Text("Clear All").lineLimit(1)
            }
            .font(Desk.font(size: 12, weight: .semibold))
            .foregroundStyle(active ? Desk.live : Desk.secondary)
            #if os(iOS)
            .frame(minHeight: 32)
            #endif
        }
    }
}

private struct ActiveLayerLight: View {
    @Environment(\.operatorMotionEnabled) private var motionEnabled
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        if motionEnabled && scenePhase == .active {
            Circle().fill(Desk.live)
                .phaseAnimator([false, true]) { light, dimmed in
                    light.opacity(dimmed ? 0.6 : 1)
                } animation: { _ in .easeInOut(duration: 1.5) }
        } else {
            Circle().fill(Desk.live)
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
    private var choices: [ServiceItem] { draft.presentations(in: store.service) }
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
                    if channel == .announcement {
                        Picker("Announcement slides", selection: binding("show_all_slides", \.showAllSlides)) {
                            Text("Announcements").tag(false)
                            Text("All slides").tag(true)
                        }.pickerStyle(.segmented)
                        if choices.isEmpty && !draft.showAllSlides {
                            Text("Choose All slides or use Play as Announcement on a slide or service item.")
                                .font(.callout).foregroundStyle(Desk.secondary)
                        }
                    }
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
