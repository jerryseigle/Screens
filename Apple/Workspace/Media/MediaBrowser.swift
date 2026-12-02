import SwiftUI

/// An on-demand side shelf keeps the active slide and drop destinations visible.
struct MediaBrowser: View {
    @ObservedObject var store: StudioStore
    let horizontal: Bool
    let close: () -> Void
    @ObservedObject private var browser = MediaBrowserState.shared
    @ObservedObject private var files = ServiceFiles.shared
    @ObservedObject private var playback = PlaybackButtonSettings.shared
    private var playingID: String? { MediaLibraryItem.playingID(on: store.selectedOutput) }
    private var entries: [MediaLibraryItem] { browser.entries(in: store) }
    private var search: Binding<String> {
        Binding(get: { browser.query }, set: { query in
            do { try store.perform("set_media_browser_search", ["query": query]) }
            catch { ServiceFiles.shared.issue = error.localizedDescription }
        })
    }
    var body: some View {
        let targetName = playback.scope.destination(in: store).label
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                Text("Media").font(Desk.font(size: 14, weight: .semibold))
                Spacer()
                Button {
                    do { try store.perform("choose_media_files") }
                    catch { files.issue = error.localizedDescription }
                } label: { Image(systemName: "square.and.arrow.down") }
                    .deskIcon("Import media")
                Button(action: close) { Image(systemName: "xmark") }.deskIcon("Close media browser")
            }.buttonStyle(DeskIconButton(size: 26)).padding(.leading, 14).padding(.trailing, 8).padding(.top, horizontal ? 4 : 10).padding(.bottom, horizontal ? 0 : 6)
            if !horizontal || !browser.query.isEmpty {
                DeskSearchField(prompt: "Search media", text: search).padding(.horizontal, 10).padding(.bottom, 8)
            }
            if files.operation?.kind == .media, files.operation?.phase == .loading { ProgressView().controlSize(.small).padding(5) }
            if horizontal {
                ScrollView(.horizontal) { HStack(spacing: 10) { ForEach(entries) { entry in card(entry, targetName: targetName).frame(width: 104) } }.padding(.horizontal, 12).padding(.vertical, 6) }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 9)], alignment: .leading, spacing: 11) {
                        ForEach(entries) { card($0, targetName: targetName) }
                    }.padding(.horizontal, 10).padding(.top, 2).padding(.bottom, 10)
                    if entries.isEmpty { Text("No matching media").font(.caption).foregroundStyle(Desk.secondary) }
                }
            }
            if !horizontal, let entry = entries.first(where: { $0.id == playingID }) {
                DeskRule().padding(.horizontal, 10)
                VStack(alignment: .leading, spacing: 8) {
                    Text(entry.name).font(Desk.font(size: 13, weight: .semibold)).lineLimit(1)
                    Button("Attach to slide") {
                        if let slide = store.selectedSlide { place(entry, at: .background(slide.id)) }
                    }.disabled(store.selectedSlide == nil)
                    Button("Add as slide") {
                        if let item = store.selectedItem { place(entry, at: .append(item.id)) }
                    }.disabled(store.selectedItem == nil)
                    if case .asset(let asset) = entry {
                        Button("Media transition…") { TransitionEditTarget.asset(asset.id).open(in: store) }
                    }
                }.buttonStyle(DeskControl()).padding(12)
            }
        }.deskMediaDrop(store: store, target: .library)

    }
    private func card(_ entry: MediaLibraryItem, targetName: String) -> some View {
        let playing = playingID == entry.id
        return Button {
            do {
                try store.perform("play_browser_media", ["entry_id": entry.id])
            }
            catch { ServiceFiles.shared.issue = error.localizedDescription }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Color.clear.aspectRatio(16/9, contentMode: .fit).overlay {
                    switch entry { case .asset(let asset): MediaBackdrop(asset: asset); case .theme(let theme): ThemeBackdrop(theme: theme) }
                }.deskPreviewFrame(ring: playing ? Desk.live : nil, emphasized: playing, radius: min(Desk.slideRadius, 6))
                Label(entry.name, systemImage: entry.symbol).font(Desk.font(size: 10, weight: .medium)).lineLimit(1)
                    .foregroundStyle(playing ? Desk.primary : Desk.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(DeskTileButton())
        .accessibilityIdentifier("media-card-" + entry.id)
        .accessibilityValue(playing ? "Playing on " + (store.selectedOutput?.name ?? "selected display") : "")
        .accessibilityHint("Play media on " + targetName)
        .help("Play " + entry.name + " on " + targetName)
        .onDrag { DeskDrag.provider(type: DeskDrag.asset, value: entry.id) }
        .contextMenu {
            if let slide = store.selectedSlide {
                Button("Attach to selected slide") { place(entry, at: .background(slide.id)) }
            }
            if let item = store.selectedItem {
                if let next = browser.nextSlide(in: store) {
                    Button("Insert slide after selection") { place(entry, at: .insert(item: item.id, before: next.id)) }
                }
                Button("Create slide from media") { place(entry, at: .append(item.id)) }
            }
            if case .asset(let asset) = entry {
                Button("Media transition…") { TransitionEditTarget.asset(asset.id).open(in: store) }
                Divider()
                Button("Remove from Library…", role: .destructive) {
                    do { try store.perform("request_operator_removal", ["kind": "media", "target_id": asset.id]) }
                    catch { ServiceFiles.shared.issue = error.localizedDescription }
                }
            }
        }
    }
    private func place(_ entry: MediaLibraryItem, at target: DeskDropTarget) {
        do { try DeskMediaFiles.apply([entry.commandFields], to: target, store: store) }
        catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}
