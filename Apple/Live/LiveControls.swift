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
        }
    }

    private func segments(on output: StudioOutput) -> some View {
        HStack(spacing: 0) {
            ForEach(LiveChannel.allCases) { channel in
                if channel != LiveChannel.allCases.first {
                    Rectangle().fill(Desk.edge).frame(width: 1, height: 14).accessibilityHidden(true)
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
            .frame(minHeight: 30)
            #endif
            .contentShape(Rectangle())
        }
        .buttonStyle(LayerSegmentStyle())
        .background {
            if active { Rectangle().fill(Desk.live.opacity(0.16)).allowsHitTesting(false) }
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
    func body(content: Content) -> some View {
        content.clipShape(Capsule()).deskGlass(in: Capsule())
    }
}

struct ClearAllButton: View {
    let active: Bool
    let action: () -> Void

    var body: some View {
        styledButton
            .buttonBorderShape(.capsule)
            .controlSize(Desk.barControlSize)
            .disabled(!active)
            .fixedSize()
    }

    @ViewBuilder private var styledButton: some View {
        if #available(macOS 26, iOS 26, *), Desk.usesGlass {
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
            #else
            .frame(minHeight: 20)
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
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    DeskSymbolTile(symbol: channel.symbol)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(channel.title).font(Desk.font(size: 20, weight: .semibold)).tracking(-0.3)
                        Label(store.selectedOutput?.name ?? "Choose a display", systemImage: "display")
                            .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary)
                    }
                }.padding(.bottom, 2)
                if [.message, .stage, .overlay].contains(channel) {
                    Text(channel == .stage ? "Stage direction" : channel == .overlay ? "Corner text" : "Audience message")
                        .font(Desk.font(size: 13, weight: .semibold))
                    TextEditor(text: binding("text", \.text)).font(.system(size: 15)).scrollContentBackground(.hidden)
                        .padding(10).frame(minHeight: 110)
                        .background(.white.opacity(0.05), in: Desk.cardShape)
                        .overlay { Desk.cardShape.strokeBorder(Desk.edge.opacity(0.75), lineWidth: 1).allowsHitTesting(false) }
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
                    Text(channel == .announcement ? "Announcement slide" : "Choose a slide").font(Desk.font(size: 13, weight: .semibold))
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
                        VStack(alignment: .leading, spacing: 2) {
                            Label(item.title, systemImage: itemSymbol(item.kind)).font(Desk.font(size: 12.5, weight: .semibold))
                                .padding(.horizontal, 8).padding(.bottom, 4)
                            ForEach(item.slides) { slide in
                                let chosen = draft.slideID == slide.id
                                Button {
                                    run("set_live_draft", ["slide_id": slide.id])
                                } label: {
                                    HStack(spacing: 9) {
                                        Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(chosen ? Desk.accent : Desk.quiet)
                                        Text(slide.label).font(Desk.font(size: 12.5, weight: chosen ? .semibold : .medium))
                                        Spacer()
                                        Text(slide.text.replacingOccurrences(of: "\n", with: " ")).font(Desk.font(size: 12)).foregroundStyle(
                                            Desk.secondary
                                        ).lineLimit(1)
                                    }.padding(.horizontal, 8).frame(minHeight: 32).contentShape(Rectangle())
                                }.buttonStyle(DeskRowButton(selected: chosen))
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).deskCard(padding: 8)
                    }
                }
                if let problem { Text(problem).font(.caption).foregroundStyle(Desk.live) }
            }.padding(.horizontal, 22).padding(.vertical, 12).frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                Spacer()
                Menu {
                    Button("Send to following displays") { run("send_live_draft_to_service", [:]) }
                        .disabled(!store.outputs.contains { $0.displayLook.followsService })
                } label: {
                    Image(systemName: "rectangle.on.rectangle")
                }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Other destinations").disabled(draft.sendAction(in: store) == nil)
                Button {
                    run("send_live_draft", [:])
                } label: {
                    Label("Send to " + (store.selectedOutput?.name ?? "display"), systemImage: "arrow.up.right.rectangle")
                }
                .disabled(draft.sendAction(in: store) == nil).buttonStyle(DeskControl(primary: true))
            }
            .padding(.horizontal, 10).frame(height: 46)
            .deskGlass(in: Capsule())
            .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, Desk.panelInset)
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
