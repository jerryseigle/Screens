import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The Music tab in the controls drawer, laid out like a music player: a player bar for what is playing, the
/// playlists down the side, and the chosen playlist's tracks. Songs are dragged in from Finder and dragged to reorder.
struct MusicTab: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var workspace = ShowWorkspace.shared
    @ObservedObject private var choices = ScreenChoices.shared
    let run: DeskRun

    /// Rename (open_show_editor) shows that playlist; otherwise the one chosen, playing or first.
    private var shown: MusicPlaylist? {
        let id: String?
        if case .musicPlaylist(let editing)? = workspace.editor { id = editing } else { id = choices.shownPlaylistID(in: store) }
        return store.showSetup.musicPlaylists.first { $0.id == id }
    }

    var body: some View {
        VStack(spacing: 8) {
            MusicPlayerBar(store: store, shown: shown, run: run)
            HStack(alignment: .top, spacing: 0) {
                PlaylistSidebar(store: store, shownID: shown?.id, run: run).frame(minWidth: 130, idealWidth: 190, maxWidth: 190)
                DeskRule(vertical: true)
                if let shown {
                    PlaylistTracks(store: store, playlist: shown, run: run)
                } else {
                    Text("Make a playlist for walk-in, offering or after the service, then drag songs into it from Finder.")
                        .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(12)
                }
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 10)
    }
}

// MARK: Player bar

/// Transport, the track's timeline, the level meter, volume and fade out.
private struct MusicPlayerBar: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var other = OtherMac.shared
    let shown: MusicPlaylist?
    let run: DeskRun
    /// Where the timeline or volume is being dragged to; the command runs when the drag ends.
    @State private var scrub: Double?
    @State private var volume: Double?

    private var music: MusicStatus { other.music }
    private var loaded: Bool { music.trackID != nil }
    private var playlistName: String? { store.showSetup.musicPlaylists.first { $0.id == music.playlistID }?.name }

    var body: some View {
        HStack(spacing: 14) {
            transport
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(music.trackName ?? "Nothing playing").font(Desk.font(size: 13, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(loaded ? Desk.primary : Desk.secondary)
                    if let playlistName, loaded { Text(playlistName).font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).lineLimit(1) }
                    if !music.playing, loaded { DeskPill(text: "Paused", color: Desk.secondary) }
                    if let issue = music.issue { Text(issue).font(Desk.font(size: 11)).foregroundStyle(Desk.live).lineLimit(1) }
                }
                timeline
            }
            .frame(minWidth: 130, maxWidth: .infinity)
            volumeControl
            Button { run("fade_out_music", ["seconds": 4]) } label: { Text("Fade out").lineLimit(1).fixedSize() }
                .buttonStyle(DeskControl(primary: music.fadingOut)).disabled(!music.playing || music.fadingOut)
                .help(music.fadingOut ? "Fading out…" : "Fade the music out over 4 seconds")
                // Flashes while the music fades, until it is silent.
                .phaseAnimator(music.fadingOut ? [1.0, 0.35] : [1.0]) { button, opacity in button.opacity(opacity) } animation: { _ in .easeInOut(duration: 0.45) }
                .accessibilityValue(music.fadingOut ? "Fading out" : "")
        }
        .deskCard(padding: 10)
    }

    private var transport: some View {
        HStack(spacing: 4) {
            Button { run("previous_music_track", [:]) } label: { Image(systemName: "backward.end.fill") }
                .buttonStyle(DeskIconButton(size: 26)).deskIcon("Previous track").disabled(!loaded)
            Button { run("skip_music", ["seconds": -10]) } label: { Image(systemName: "gobackward.10") }
                .buttonStyle(DeskIconButton(size: 26)).deskIcon("Back 10 seconds").disabled(!loaded)
            Button { playPause() } label: {
                Image(systemName: music.playing ? "pause.fill" : "play.fill").font(.system(size: 15, weight: .semibold))
            }
            .buttonStyle(DeskIconButton(size: 36, tint: Desk.accent, active: true))
            .deskIcon(music.playing ? "Pause" : "Play").keyboardShortcut(.space, modifiers: [.option])
            .disabled(!loaded && (shown?.trackIDs.isEmpty ?? true))
            Button { run("skip_music", ["seconds": 10]) } label: { Image(systemName: "goforward.10") }
                .buttonStyle(DeskIconButton(size: 26)).deskIcon("Forward 10 seconds").disabled(!loaded)
            Button { run("next_music_track", [:]) } label: { Image(systemName: "forward.end.fill") }
                .buttonStyle(DeskIconButton(size: 26)).deskIcon("Next track").disabled(!loaded)
            Button { run("stop_music", [:]) } label: { Image(systemName: "stop.fill") }
                .buttonStyle(DeskIconButton(size: 26, tint: loaded ? Desk.live : nil)).deskIcon("Stop").disabled(!loaded)
        }
    }

    private func playPause() {
        if music.playing { run("pause_music", [:]) }
        else if loaded { run("resume_music", [:]) }
        else if let shown { run("play_music_playlist", ["playlist_id": shown.id]) }
    }

    private var timeline: some View {
        // Each tick lays out the window, so it comes no more often than the seconds beside the track need.
        TimelineView(.periodic(from: .now, by: music.playing ? 0.5 : 1)) { _ in
            let duration = loaded ? max(music.duration, 0.01) : 1
            let position = loaded ? min(scrub ?? music.elapsed, duration) : 0
            HStack(spacing: 8) {
                Text(clock(position)).frame(width: 40, alignment: .trailing)
                Slider(value: Binding(get: { position }, set: { scrub = $0 }), in: 0...duration) { editing in
                    if !editing, let target = scrub {
                        run("seek_music", ["seconds": target])
                        scrub = nil
                    }
                }
                .controlSize(.mini).tint(Desk.accent).disabled(!loaded)
                .accessibilityLabel("Track position")
                Text("-" + clock(loaded ? duration - position : 0)).frame(width: 44, alignment: .leading)
            }
            .font(Desk.font(size: 10.5)).monospacedDigit().foregroundStyle(Desk.secondary)
        }
    }

    private var volumeControl: some View {
        HStack(spacing: 5) {
            Image(systemName: "speaker.fill").font(.system(size: 10)).foregroundStyle(Desk.secondary)
            // Sound meters are read many times a second, so only this Mac's are shown.
            if other.isRunning { volumeSlider } else { volumeSlider.soundMeterBelow({ MusicPlayer.shared.meter }, gap: 4) }
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 10)).foregroundStyle(Desk.secondary)
        }
    }

    private var volumeSlider: some View {
        Slider(value: Binding(get: { volume ?? other.musicLevel(in: store) }, set: {
            volume = $0
            if !other.isRunning { player.draggedLevel = $0 }
        }), in: 0...1) { editing in
            if !editing, let level = volume {
                run("set_music_level", ["level": level])
                volume = nil
                player.draggedLevel = nil
            }
        }
        .controlSize(.mini).frame(width: 80).accessibilityLabel("Music volume")
    }

    private func clock(_ seconds: Double) -> String { TimerClock.text(max(0, seconds), format: .automatic) }
}

// MARK: Playlists

private struct PlaylistSidebar: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var other = OtherMac.shared
    @ObservedObject private var choices = ScreenChoices.shared
    let shownID: String?
    let run: DeskRun

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionCaption(label: "Playlists").padding(.leading, 4)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(store.showSetup.musicPlaylists) { playlist in row(playlist) }
                }
            }
            if editable(store) {
                Button { run("set_new_playlist_form", ["open": true]) } label: {
                    Label("New playlist", systemImage: "plus").font(Desk.font(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain).foregroundStyle(Desk.secondary).padding(.leading, 4)
                .popover(isPresented: Binding(get: { choices.newPlaylist.open }, set: { if !$0 { run("set_new_playlist_form", ["open": false]) } }), arrowEdge: .top) {
                    NewPlaylistForm(run: run)
                }
            }
        }
        .padding(.trailing, 8)
    }

    private func row(_ playlist: MusicPlaylist) -> some View {
        let music = other.music
        let playing = music.playlistID == playlist.id && music.trackID != nil
        return Button { run("select_music_playlist", ["playlist_id": playlist.id]) } label: {
            HStack(spacing: 8) {
                Image(systemName: playing ? (music.playing ? "speaker.wave.2.fill" : "pause.fill") : "music.note.list")
                    .font(.system(size: 11)).foregroundStyle(playing ? Desk.accent : Desk.secondary).frame(width: 16)
                Text(playlist.name).font(Desk.font(size: 12.5, weight: .medium)).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(playlist.trackIDs.count)").font(Desk.font(size: 11)).monospacedDigit().foregroundStyle(Desk.quiet)
            }
            .padding(.horizontal, 8).frame(height: 28)
        }
        .buttonStyle(DeskRowButton(selected: playlist.id == shownID))
        .accessibilityValue(playing ? "Playing" : "")
        .contextMenu {
            Button { run("play_music_playlist", ["playlist_id": playlist.id]) } label: { MenuPictureLabel("Play", systemImage: "play.fill") }
            if editable(store) {
                Button { run("open_show_editor", ["kind": "music_playlist", "id": playlist.id]) } label: { MenuPictureLabel("Rename…", systemImage: "pencil") }
                Divider()
                Button(role: .destructive) { run("delete_music_playlist", ["playlist_id": playlist.id]) } label: { MenuPictureLabel("Delete playlist", systemImage: "trash") }
            }
        }
    }
}

/// New playlist asks for the name and how it plays before making it.
private struct NewPlaylistForm: View {
    @ObservedObject private var choices = ScreenChoices.shared
    let run: DeskRun
    private var form: ScreenChoices.NewPlaylist { choices.newPlaylist }
    private func set(_ values: JSONRecord) { run("set_new_playlist_form", values) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New playlist").font(Desk.font(size: 13, weight: .semibold))
            TextField("Name, such as Walk-in or Offering", text: Binding(get: { form.name }, set: { set(["name": $0]) }))
                .textFieldStyle(.plain).font(Desk.font(size: 12.5)).deskField()
                .onSubmit { create() }
            VStack(spacing: 6) {
                SettingRow(title: "Shuffle") { Toggle("Shuffle", isOn: Binding(get: { form.shuffle }, set: { set(["shuffle": $0]) })).labelsHidden() }
                SettingRow(title: "Loop", detail: "Start over after the last song.") { Toggle("Loop", isOn: Binding(get: { form.loop }, set: { set(["loop": $0]) })).labelsHidden() }
                SettingRow(title: "Crossfade", detail: form.crossfade > 0 ? "Each song fades into the next over \(Int(form.crossfade)) seconds." : "Each song ends before the next starts.") {
                    HStack(spacing: 6) {
                        if form.crossfade > 0 {
                            Stepper("\(Int(form.crossfade)) s", value: Binding(get: { form.crossfade }, set: { set(["crossfade": $0]) }), in: 1...20)
                                .font(Desk.font(size: 11.5)).monospacedDigit()
                        }
                        Toggle("Crossfade", isOn: Binding(get: { form.crossfade > 0 }, set: { set(["crossfade": $0 ? 4 : 0]) })).labelsHidden()
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { run("finish_new_playlist_form", ["create": false]) }.buttonStyle(DeskControl())
                Button("Create") { create() }.buttonStyle(DeskControl(primary: true))
                    .disabled(form.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(14).frame(width: 300)
    }

    private func create() {
        guard !form.name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        run("finish_new_playlist_form", ["create": true])
    }
}

// MARK: Tracks

/// The chosen playlist: its playing options as switches, then its tracks with the playing one marked.
private struct PlaylistTracks: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var workspace = ShowWorkspace.shared
    let playlist: MusicPlaylist
    let run: DeskRun
    @State private var dropping = false

    private var renaming: Bool { if case .musicPlaylist(let id)? = workspace.editor { return id == playlist.id } else { return false } }
    private var tracks: [MusicTrack?] { playlist.trackIDs.map { id in store.showSetup.audio.tracks.first { $0.id == id } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            list
        }
        .padding(.leading, 12)
    }

    /// One row, or the playing options under the name where there isn't room for both.
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { name; Spacer(minLength: 8); options.fixedSize(); buttons }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) { name; Spacer(minLength: 8); buttons }
                options
            }
        }
    }

    @ViewBuilder private var name: some View {
        if renaming {
            CommitField(prompt: "Playlist name", value: playlist.name, width: 180) { update(["name": $0]) }
        } else {
            Text(playlist.name).font(Desk.font(size: 14, weight: .semibold)).lineLimit(1)
        }
        Text(summary).font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).lineLimit(1)
    }

    private var options: some View {
        HStack(spacing: 12) {
            Toggle("Shuffle", isOn: Binding(get: { playlist.shuffle }, set: { update(["shuffle": $0]) }))
            Toggle("Loop", isOn: Binding(get: { playlist.loop }, set: { update(["loop": $0]) }))
            Toggle("Crossfade", isOn: Binding(get: { playlist.crossfade > 0 }, set: { update(["crossfade": $0 ? 4 : 0]) }))
            if playlist.crossfade > 0 {
                Stepper("\(Int(playlist.crossfade)) s", value: Binding(get: { playlist.crossfade }, set: { update(["crossfade": $0]) }), in: 1...20)
                    .monospacedDigit().accessibilityLabel("Crossfade seconds")
            }
        }
        // How a playlist plays is a running choice, like its volume and Fade out, so Show mode leaves it open.
        .toggleStyle(.switch).controlSize(.mini).font(Desk.font(size: 11.5)).lineLimit(1)
    }

    @ViewBuilder private var buttons: some View {
        if editable(store) {
            Button { addFiles() } label: { Image(systemName: "plus") }.buttonStyle(DeskIconButton(size: 26)).deskIcon("Add songs from this Mac")
        }
        menu
    }

    private var summary: String {
        let total = tracks.compactMap { $0?.duration }.reduce(0, +)
        let count = playlist.trackIDs.count
        return "\(count) song" + (count == 1 ? "" : "s") + (total > 0 ? " · " + TimerClock.text(total, format: .automatic) : "")
    }

    private var menu: some View {
        Menu {
            Button { run("play_music_playlist", ["playlist_id": playlist.id]) } label: { MenuPictureLabel("Play from the start", systemImage: "play.fill") }
            if editable(store) {
                Button { addFiles() } label: { MenuPictureLabel("Add songs…", systemImage: "plus") }
                Menu {
                    ForEach(store.showSetup.audio.tracks.filter { !playlist.trackIDs.contains($0.id) }) { track in
                        Button(track.name) { update(["track_ids": playlist.trackIDs + [track.id]]) }
                    }
                } label: { MenuPictureLabel("Add from the music library", systemImage: "music.note") }
                Menu {
                    ForEach([1.0, 0.8, 0.6, 0.4], id: \.self) { level in
                        MenuCheckChoice(title: "\(Int(level * 100))%", checked: abs(playlist.volume - level) < 0.01) { update(["volume": level]) }
                    }
                } label: { MenuPictureLabel("Playlist volume", systemImage: "speaker.wave.2") }
                Button { run("open_show_editor", ["kind": "music_playlist", "id": playlist.id]) } label: { MenuPictureLabel("Rename…", systemImage: "pencil") }
                Divider()
                Button(role: .destructive) { run("delete_music_playlist", ["playlist_id": playlist.id]); run("close_show_editor", [:]) } label: { MenuPictureLabel("Delete playlist", systemImage: "trash") }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .macMenuStyle().menuIndicator(.hidden).fixedSize().deskIcon("Playlist options")
    }

    private var list: some View {
        List {
            ForEach(Array(playlist.trackIDs.enumerated()), id: \.offset) { index, id in
                TrackRow(store: store, playlist: playlist, index: index, trackID: id, run: run, move: move, remove: remove)
                    .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
                    .listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
            .onMove { from, to in
                guard editable(store) else { return }
                var ids = playlist.trackIDs
                ids.move(fromOffsets: from, toOffset: to)
                update(["track_ids": ids])
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
        .overlay {
            if playlist.trackIDs.isEmpty || dropping {
                VStack(spacing: 4) {
                    Image(systemName: "square.and.arrow.down").font(.system(size: 18))
                    Text(dropping ? "Drop to add to \(playlist.name)" : "Drag songs here from Finder, or press + to choose them.").font(Desk.font(size: 12))
                }
                .foregroundStyle(dropping ? Desk.accent : Desk.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(dropping ? Desk.accent.opacity(0.08) : .clear, in: Desk.rounded(8))
                .overlay { Desk.rounded(8).strokeBorder(dropping ? Desk.accent : Desk.edge, style: StrokeStyle(lineWidth: 1, dash: [5, 4])) }
                .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard editable(store) else { return false }
            add(urls.filter(\.isFileURL).map(\.path))
            return true
        } isTargeted: { dropping = $0 && editable(store) }
    }

    private func move(_ index: Int, by step: Int) {
        let target = index + step
        guard playlist.trackIDs.indices.contains(target) else { return }
        var ids = playlist.trackIDs
        ids.swapAt(index, target)
        update(["track_ids": ids])
    }

    private func remove(_ index: Int) {
        update(["track_ids": playlist.trackIDs.enumerated().filter { $0.offset != index }.map(\.element)])
    }

    private func update(_ fields: JSONRecord) {
        var args = fields
        args["playlist_id"] = playlist.id
        run("update_music_playlist", args)
    }

    private func add(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        let id = playlist.id
        Task { _ = try? await ScreensSession.store.performAsync("add_music_files", ["paths": paths, "playlist_id": id]) }
    }

    private func addFiles() { run("open_file_chooser", ["purpose": "music", "playlist_id": playlist.id]) }
}

/// One track: its number, or a play button on hover, or the playing mark; name, artist and length.
private struct TrackRow: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var other = OtherMac.shared
    @ObservedObject private var cloudMedia = CloudMedia.shared
    let playlist: MusicPlaylist
    let index: Int
    let trackID: String
    let run: DeskRun
    let move: (Int, Int) -> Void
    let remove: (Int) -> Void
    @State private var hovering = false

    private var track: MusicTrack? { store.showSetup.audio.tracks.first { $0.id == trackID } }
    /// Where its audio is, in a cloud workspace with storage.
    private var cloudState: String? { track.map { cloudMedia.state(of: $0.asset) } }
    private var music: MusicStatus { other.music }
    private var current: Bool { music.trackID == trackID && music.playlistID == playlist.id }
    private func play() { run("play_music_playlist", ["playlist_id": playlist.id, "track_id": trackID]) }

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if hovering, !current {
                    Button { play() } label: { Image(systemName: "play.fill").font(.system(size: 10)) }.buttonStyle(.plain).deskIcon("Play " + (track?.name ?? "track"))
                } else if current {
                    Image(systemName: music.playing ? "speaker.wave.2.fill" : "pause.fill").font(.system(size: 11)).foregroundStyle(Desk.accent)
                } else {
                    Text("\(index + 1)").font(Desk.font(size: 11)).monospacedDigit().foregroundStyle(Desk.quiet)
                }
            }
            .frame(width: 22)
            Text(track?.name ?? "Missing track").font(Desk.font(size: 12.5, weight: current ? .semibold : .regular)).lineLimit(1)
                .foregroundStyle(current ? Desk.accent : track == nil ? Desk.live : Desk.primary)
            if let artist = track?.artist { Text(artist).font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).lineLimit(1) }
            Spacer(minLength: 8)
            // Only while its audio isn't on every computer yet, so a synced playlist stays quiet.
            if let cloudState, cloudState != "synced", let badge = MediaBrowser.cloudBadge(cloudState) {
                Image(systemName: badge.symbol).font(.system(size: 10)).foregroundStyle(Desk.secondary).help(badge.help)
            }
            Text(TimerClock.text(track?.duration ?? 0, format: .automatic)).font(Desk.font(size: 11)).monospacedDigit().foregroundStyle(Desk.secondary)
            if editable(store) {
                Button { remove(index) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(.plain).foregroundStyle(Desk.quiet).opacity(hovering ? 1 : 0).deskIcon("Remove from playlist")
            }
        }
        .padding(.horizontal, 8).frame(height: 30)
        .background(current ? Desk.accent.opacity(0.14) : hovering ? .white.opacity(0.05) : .clear, in: Desk.rounded(7))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { play() }
        .contextMenu {
            Button { play() } label: { MenuPictureLabel("Play", systemImage: "play.fill") }
            if editable(store) {
                Divider()
                Button { move(index, -1) } label: { MenuPictureLabel("Move up", systemImage: "arrow.up") }.disabled(index == 0)
                Button { move(index, 1) } label: { MenuPictureLabel("Move down", systemImage: "arrow.down") }.disabled(index == playlist.trackIDs.count - 1)
                Button(role: .destructive) { remove(index) } label: { MenuPictureLabel("Remove from playlist", systemImage: "minus.circle") }
                if let track, cloudMedia.deletesEverywhere {
                    Divider()
                    Toggle("Sync to Cloud", isOn: Binding(get: { track.syncToCloud ?? true }, set: { run("set_media_cloud_sync", ["media_id": track.id, "sync": $0]) }))
                    Button(role: .destructive) { run("request_operator_removal", ["kind": "media_everywhere", "target_id": track.id]) } label: { MenuPictureLabel("Delete from All Computers…", systemImage: "trash") }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(current ? (music.playing ? "Playing" : "Paused") : "")
        .accessibilityAction(named: "Play") { play() }
    }
}
