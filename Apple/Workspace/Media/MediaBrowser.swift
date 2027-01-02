import QuickLookThumbnailing
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// An on-demand side shelf keeps the active slide and drop destinations visible.
struct MediaBrowser: View {
    @ObservedObject var store: StudioStore
    let horizontal: Bool
    let close: () -> Void
    @ObservedObject private var browser = MediaBrowserState.shared
    @ObservedObject private var files = ServiceFiles.shared
    @ObservedObject private var playback = PlaybackButtonSettings.shared
    @ObservedObject private var cloudMedia = CloudMedia.shared
    private var playingID: String? { MediaLibraryItem.playingID(on: store.selectedOutput) }
    private var entries: [MediaLibraryItem] { browser.entries(in: store) }
    private var search: Binding<String> {
        Binding(get: { browser.query }, set: { query in
            do { try store.perform("set_media_browser_search", ["query": query]) }
            catch { ServiceFiles.shared.issue = error.localizedDescription }
        })
    }
    /// On iPhone the bin is a tab of its own, with cards large enough to see and to tap.
    private var inPhoneTab: Bool { PhoneLayout.isPhone }
    private var cardWidth: CGFloat { inPhoneTab ? 150 : 92 }
    private var cardGap: CGFloat { inPhoneTab ? 12 : 9 }
    private var nameSize: CGFloat { inPhoneTab ? 14 : 10 }
    private var edge: CGFloat { inPhoneTab ? 16 : 10 }
    private var cardRadius: CGFloat { inPhoneTab ? 11 : min(Desk.slideRadius, 6) }

    var body: some View {
        let targetName = playback.scope.destination(in: store).label
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                sourceMenu
                Spacer()
                Button {
                    do { try store.perform("choose_media_files") }
                    catch { files.issue = error.localizedDescription }
                } label: { Image(systemName: "square.and.arrow.down") }
                    .deskIcon("Import media")
                if !inPhoneTab { Button(action: close) { Image(systemName: "xmark") }.deskIcon("Close media browser") }
            }.buttonStyle(DeskIconButton(size: inPhoneTab ? 40 : 26)).padding(.leading, inPhoneTab ? 16 : 14).padding(.trailing, 8).padding(.top, horizontal || inPhoneTab ? 4 : 10).padding(.bottom, horizontal ? 0 : 6)
            if !horizontal || !browser.query.isEmpty {
                DeskSearchField(prompt: "Search media", text: search).padding(.horizontal, edge).padding(.bottom, 8)
            }
            if files.operation?.kind == .media, files.operation?.phase == .loading { ProgressView().controlSize(.small).padding(5) }
            if let folder = browser.folder(in: store) {
                folderShelf(folder, targetName: targetName)
            } else if horizontal {
                ScrollView(.horizontal) { HStack(spacing: 10) { ForEach(entries) { entry in card(entry, targetName: targetName).frame(width: 104) } }.padding(.horizontal, 12).padding(.vertical, 6) }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: cardWidth), spacing: cardGap)], alignment: .leading, spacing: inPhoneTab ? 14 : 11) {
                        ForEach(entries) { card($0, targetName: targetName) }
                    }.padding(.horizontal, edge).padding(.top, 2).padding(.bottom, 10)
                    if entries.isEmpty { Text("No matching media").font(.caption).foregroundStyle(Desk.secondary) }
                }
            }
            // On iPhone the same actions are in each card's menu, which leaves the room to the media.
            if !horizontal, !inPhoneTab, browser.folderID == nil, let entry = entries.first(where: { $0.id == playingID }) {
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
        .task {
            // A linked video can move while the bin is open; look again every two seconds.
            while !Task.isCancelled {
                browser.refreshLinked(in: store)
                try? await Task.sleep(for: .seconds(2))
            }
        }

    }
    // MARK: Source

    /// Service media, or one of the church's Mac folders.
    private var sourceMenu: some View {
        let folder = browser.folder(in: store)
        return Menu {
            Toggle(isOn: Binding(get: { folder == nil }, set: { _ in choose("") })) { MenuPictureLabel("Service media", systemImage: "photo.on.rectangle") }
            if !store.showSetup.mediaFolders.isEmpty {
                Section("Folders on this Mac") {
                    ForEach(store.showSetup.mediaFolders) { candidate in
                        Toggle(isOn: Binding(get: { folder?.id == candidate.id }, set: { _ in choose(candidate.id) })) { MenuPictureLabel(candidate.name, systemImage: "folder") }
                            .disabled(!FileManager.default.fileExists(atPath: candidate.path))
                    }
                }
            }
            Divider()
            Button { perform("open_file_chooser", ["purpose": "media_folder"]) } label: { MenuPictureLabel("Add a folder…", systemImage: "folder.badge.plus") }
        } label: {
#if os(macOS)
            HStack(spacing: 4) {
                Text(folder?.name ?? "Media").font(Desk.font(size: 14, weight: .semibold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Desk.secondary)
            }
#else
            if inPhoneTab {
                HStack(spacing: 7) {
                    Text(folder?.name ?? "Service media").font(Desk.font(size: 17, weight: .semibold)).foregroundStyle(Desk.primary).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(Desk.font(size: 10, weight: .bold)).foregroundStyle(Desk.secondary)
                }.frame(minHeight: 40).contentShape(Rectangle())
            } else {
                MacMenuTitle(folder?.name ?? "Media", systemImage: "chevron.down")
            }
#endif
        }
        .macMenuStyle().menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Media source")
        .help("Show the service's media or a folder on this Mac")
    }

    private func choose(_ folderID: String) {
        do { try store.perform("set_media_browser_source", ["folder_id": folderID]) }
        catch { files.issue = error.localizedDescription }
    }

    // MARK: Folder

    /// A Mac folder's files, shown in place. New files appear on their own; a file joins the service the first time
    /// it is used.
    private func folderShelf(_ folder: MediaFolder, targetName: String) -> some View {
        let found = browser.folderEntries(in: store)
        return Group {
            if horizontal {
                ScrollView(.horizontal) { HStack(spacing: 10) { ForEach(found) { folderCard($0, targetName: targetName).frame(width: 104) } }.padding(.horizontal, 12).padding(.vertical, 6) }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: cardWidth), spacing: cardGap)], alignment: .leading, spacing: inPhoneTab ? 14 : 11) {
                        ForEach(found) { folderCard($0, targetName: targetName) }
                    }.padding(.horizontal, edge).padding(.top, 2).padding(.bottom, 10)
                    if found.isEmpty {
                        Text(browser.query.isEmpty ? "No pictures, videos or sounds in \(folder.name) yet." : "No matching files")
                            .font(.caption).foregroundStyle(Desk.secondary).multilineTextAlignment(.center).padding(12)
                    }
                }
            }
        }
        .task(id: folder.id + "|" + String(folder.includesSubfolders)) {
            while !Task.isCancelled {
                browser.refreshFolder(in: store)
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func folderCard(_ file: MediaBrowserState.FolderEntry, targetName: String) -> some View {
        let used = MediaFolders.existingMediaID(for: file.url, in: store)
        let playing = used != nil && used == playingID
        return Button {
            do { try store.perform("play_browser_media", ["entry_id": file.id]) }
            catch { files.issue = error.localizedDescription }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Color.clear.aspectRatio(16/9, contentMode: .fit).overlay { FolderThumbnail(file: file) }
                    .overlay(alignment: .topTrailing) {
                        if used != nil { Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(Desk.next).padding(4).help("In this service's media") }
                    }
                    .deskPreviewFrame(ring: playing ? Desk.live : nil, emphasized: playing, radius: cardRadius)
                Label(file.name, systemImage: file.symbol).font(Desk.font(size: nameSize, weight: .medium)).lineLimit(1)
                    .foregroundStyle(playing ? Desk.primary : Desk.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(DeskTileButton())
        .overlay(alignment: .topLeading) {
            if let asset = store.service.media.first(where: { $0.id == used }), asset.isMovie { VideoLoopControl(asset: asset, place: .card, large: inPhoneTab, run: perform) }
        }
        .accessibilityIdentifier("media-card-" + file.id)
        .accessibilityHint(file.kind == "sound" ? "Play in the music player" : "Play media on " + targetName)
        .help(file.kind == "sound" ? "Play " + file.name + " as music" : "Play " + file.name + " on " + targetName)
        #if os(macOS)
        .onDrag { NSItemProvider(contentsOf: file.url) ?? NSItemProvider() }
        #endif
        .contextMenu {
            if file.kind == "sound" {
                Button("Add to music") { use(file, play: false) }
            } else {
                Button("Add to service media") { use(file, play: false) }
                if let slide = store.selectedSlide {
                    Button("Attach to selected slide") { placeFile(file, at: .background(slide.id)) }
                }
                if let item = store.selectedItem {
                    if let next = browser.nextSlide(in: store) {
                        Button("Insert slide after selection") { placeFile(file, at: .insert(item: item.id, before: next.id)) }
                    }
                    Button("Create slide from media") { placeFile(file, at: .append(item.id)) }
                }
                if let asset = store.service.media.first(where: { $0.id == MediaFolders.existingMediaID(for: file.url, in: store) }), asset.isMovie {
                    VideoSoundMenu(asset: asset, run: perform)
                    VideoLoopControl(asset: asset, place: .menu, run: perform)
                }
            }
            Divider()
            Button("Show in \(FilesApp.name)") { perform("show_media_in_finder", ["path": file.url.path]) }
        }
    }

    private func use(_ file: MediaBrowserState.FolderEntry, play: Bool) {
        Task {
            do { _ = try await store.performAsync("use_folder_media", ["path": file.url.path, "play": play]) }
            catch { files.issue = error.localizedDescription }
        }
    }

    private func placeFile(_ file: MediaBrowserState.FolderEntry, at target: DeskDropTarget) {
        do { try DeskMediaFiles.apply([["media_id": try MediaFolders.importFile(file.url, store: store)]], to: target, store: store) }
        catch { files.issue = error.localizedDescription }
    }

    // MARK: Service media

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
                }
                .overlay(alignment: .topTrailing) {
                    // A linked video plays from its place on this Mac; a warning shows when that file has moved.
                    if case .asset(let asset) = entry, asset.isLinked {
                        let found = !browser.missingLinked.contains(asset.id)
                        Image(systemName: found ? "link" : "exclamationmark.triangle.fill")
                            .font(.system(size: 10, weight: .semibold)).foregroundStyle(found ? Desk.secondary : Desk.live)
                            .padding(4).background(.black.opacity(0.45), in: Circle()).padding(3)
                            .help(found ? "Plays from " + (asset.path ?? "") : "Cannot be found at " + (asset.path ?? "") + ". Right-click to find it.")
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if case .asset(let asset) = entry, let badge = Self.cloudBadge(cloudMedia.state(of: asset)) {
                        Image(systemName: badge.symbol)
                            .font(.system(size: 9, weight: .semibold)).foregroundStyle(badge.active ? Desk.accent : Desk.secondary)
                            .padding(4).background(.black.opacity(0.45), in: Circle()).padding(3)
                            .help(badge.help)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if case .asset(let asset) = entry, asset.isMovie, asset.adjustments?.soundChoice == .off {
                        Image(systemName: "speaker.slash.fill")
                            .font(.system(size: 9, weight: .semibold)).foregroundStyle(Desk.secondary)
                            .padding(4).background(.black.opacity(0.45), in: Circle()).padding(3)
                            .help("This video's sound is off. Right-click and choose Sound to turn it on.")
                    }
                }
                .deskPreviewFrame(ring: playing ? Desk.live : nil, emphasized: playing, radius: cardRadius)
                Label(entry.name, systemImage: entry.symbol).font(Desk.font(size: nameSize, weight: .medium)).lineLimit(1)
                    .foregroundStyle(playing ? Desk.primary : Desk.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(DeskTileButton())
        .overlay(alignment: .topLeading) {
            if case .asset(let asset) = entry, asset.isMovie { VideoLoopControl(asset: asset, place: .card, large: inPhoneTab, run: perform) }
        }
        .accessibilityIdentifier("media-card-" + entry.id)
        .accessibilityValue(playing ? "Playing on " + (store.selectedOutput?.name ?? "selected display") : "")
        .accessibilityHint(browser.missingLinked.contains(entry.id) ? "Cannot be found. Right-click to find the moved video." : "Play media on " + targetName)
        .help(browser.missingLinked.contains(entry.id) ? entry.name + " cannot be found. Right-click to find it." : "Play " + entry.name + " on " + targetName)
        .onDrag { DeskDrag.provider(type: DeskDrag.asset, value: entry.id) }
        .contextMenu {
            if case .asset(let asset) = entry, asset.isLinked {
                if browser.missingLinked.contains(asset.id) {
                    Button("Find Moved Video…") { perform("open_file_chooser", ["purpose": "moved_video", "media_id": asset.id]) }
                } else {
                    Button("Show in \(FilesApp.name)") { perform("show_media_in_finder", ["media_id": asset.id]) }
                }
                Divider()
            }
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
                if asset.isMovie {
                    VideoSoundMenu(asset: asset, run: perform)
                    VideoLoopControl(asset: asset, place: .menu, run: perform)
                }
                if cloudMedia.state(of: asset) != "off" {
                    Toggle("Sync to Cloud", isOn: Binding(get: { asset.syncsToCloud }, set: { sync in
                        do { try store.perform("set_media_cloud_sync", ["media_id": asset.id, "sync": sync]) }
                        catch { ServiceFiles.shared.issue = error.localizedDescription }
                    }))
                }
                Divider()
                // In a cloud workspace every computer has the same media, so deleting is for all of them.
                Button(cloudMedia.deletesEverywhere ? "Delete from All Computers…" : "Remove from Library…", role: .destructive) {
                    do { try store.perform("request_operator_removal", ["kind": cloudMedia.deletesEverywhere ? "media_everywhere" : "media", "target_id": asset.id]) }
                    catch { ServiceFiles.shared.issue = error.localizedDescription }
                }
            }
        }
    }
    /// The small mark on a tile in a cloud workspace with media sync on, from CloudMedia's state for the asset.
    static func cloudBadge(_ state: String) -> (symbol: String, help: String, active: Bool)? {
        switch state {
        case "synced": ("icloud", "In the cloud.", false)
        case "uploading": ("icloud.and.arrow.up", "Uploading to the cloud.", true)
        case "waiting_to_upload": ("icloud.and.arrow.up", "Waiting to upload to the cloud.", false)
        case "downloading": ("icloud.and.arrow.down", "Downloading from the cloud.", true)
        case "waiting_to_download": ("icloud.and.arrow.down", "Waiting to download from the cloud.", false)
        case "on_another_computer": ("desktopcomputer", "On another computer. It arrives here once that computer uploads it.", false)
        case "not_synced": ("icloud.slash", "Kept out of the cloud. Right-click and choose Sync to Cloud to send it.", false)
        default: nil
        }
    }

    private func perform(_ name: String, _ args: JSONRecord) {
        do { try store.perform(name, args) } catch { files.issue = error.localizedDescription }
    }

    private func place(_ entry: MediaLibraryItem, at target: DeskDropTarget) {
        do { try DeskMediaFiles.apply([entry.commandFields], to: target, store: store) }
        catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}

/// A folder file's picture, made by Quick Look and kept while Screens runs.
private struct FolderThumbnail: View {
    let file: MediaBrowserState.FolderEntry
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: file.symbol).font(.system(size: 18)).foregroundStyle(Desk.quiet)
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .task(id: file.url) { image = await FolderThumbnails.image(for: file.url) }
    }
}

@MainActor
enum FolderThumbnails {
    private static var cache: [String: CGImage] = [:]

    static func image(for url: URL) async -> CGImage? {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        let key = url.path + "|" + String(modified)
        if let cached = cache[key] { return cached }
        guard MediaFolders.kind(url) != "sound" else { return nil }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 192, height: 108), scale: 2, representationTypes: .thumbnail)
        guard let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else { return nil }
        let image = made.cgImage
        if cache.count > 600 { cache.removeAll() }
        cache[key] = image
        return image
    }
}
