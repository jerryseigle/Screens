#if os(iOS)
import SwiftUI

/// The Controls tab: a row of icons (PhoneControlPicker) and the one kind of control chosen in it, made for a thumb.
/// Whatever is on is red. It runs what the church has set up; making and editing those is done on a Mac or iPad.
struct PhoneControls: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    @ObservedObject private var workspace = ShowWorkspace.shared
    @ObservedObject private var layout = PhoneLayout.shared
    private let pair = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 2)

    var body: some View {
        VStack(spacing: 0) {
            PhoneControlPicker(store: store, run: run)
            control
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var control: some View {
        switch layout.control {
        case .macros:
            if store.showSetup.macros.isEmpty { DeskEmpty(icon: "bolt", title: "Macros made on a Mac or iPad show here, one tap from running.") }
            else { PhoneColumn { LazyVGrid(columns: pair, spacing: 10) { ForEach(store.showSetup.macros) { MacroTile(store: store, macro: $0, run: run, height: 72) } } } }
        case .timers: PhoneTimers(store: store, run: run)
        case .messages: PhoneMessages(store: store, run: run)
        case .stage: PhoneStage(store: store, run: run)
        case .overlays:
            if store.showSetup.overlays.isEmpty { DeskEmpty(icon: "square.2.layers.3d", title: "Overlays made on a Mac or iPad show here, one tap from showing.") }
            else { PhoneColumn { LazyVGrid(columns: pair, spacing: 12) { ForEach(store.showSetup.overlays) { OverlayTile(store: store, overlay: $0, run: run) } } } }
        case .music: PhoneMusic(store: store, run: run)
        case .video: VideoTab(store: store, run: run).padding(.horizontal, 4)
        case .looks: PhoneLooks(store: store, run: run)
        case .director: PhoneColumn { DirectorStrip(store: store, run: run).modifier(PhoneOnCard(on: false)) }
        }
    }
}

// MARK: Looks

/// The saved Looks, one tap from use. What each display shows is set on the Looks page.
private struct PhoneLooks: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun

    var body: some View {
        PhoneColumn {
            ForEach(store.lookPresets) { look in
                let on = store.activeLookPresetID == look.id
                Button { run("apply_look_preset", ["preset_id": look.id]) } label: {
                    HStack {
                        Text(look.name).font(Desk.font(size: 16, weight: .semibold)).foregroundStyle(Desk.primary).lineLimit(1)
                        Spacer(minLength: 4)
                        if on { Image(systemName: "checkmark").font(Desk.font(size: 15, weight: .bold)).foregroundStyle(Desk.accent) }
                    }
                    .modifier(PhoneOnCard(on: false))
                }
                .buttonStyle(PhonePressStyle()).accessibilityLabel("Look: " + look.name).accessibilityValue(on ? "In use" : "")
            }
            if store.lookPresets.isEmpty { Text("Looks you save show here, one tap from use.").font(Desk.font(size: 14)).foregroundStyle(Desk.secondary) }
            Button("What each display shows…") { run("open_workspace_view", ["view": "looks"]) }.buttonStyle(PhoneButton())
        }
    }
}

// MARK: Parts

/// A scrolling column of cards, as each kind of control uses.
private struct PhoneColumn<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12, content: content).padding(.horizontal, 16).padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.immediately)
    }
}

/// A button as wide as its share of a row.
struct PhoneButton: ButtonStyle {
    var primary = false
    var tint: Color?
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Desk.font(size: 15, weight: .semibold)).lineLimit(1)
            .foregroundStyle(!enabled ? Desk.quiet : primary ? Desk.onAccent : tint ?? Desk.primary)
            .frame(maxWidth: .infinity, minHeight: 46).padding(.horizontal, 8)
            .background(primary && enabled ? AnyShapeStyle(Desk.accent.gradient) : AnyShapeStyle(.white.opacity(0.08)), in: Desk.rounded(13))
            .opacity(configuration.isPressed ? 0.7 : 1).contentShape(Rectangle())
    }
}

/// Words typed for a message, saved as each letter is typed so a chatbot sees them too.
private struct PhoneWords: View {
    let prompt: String
    let text: String
    let type: (String) -> Void

    var body: some View {
        TextField(prompt, text: Binding(get: { text }, set: { type($0) }), axis: .vertical)
            .textFieldStyle(.plain).font(Desk.font(size: 16)).lineLimit(2...5)
            .padding(.horizontal, 13).padding(.vertical, 11)
            .background(.white.opacity(0.06), in: Desk.rounded(12))
            .overlay { Desk.rounded(12).strokeBorder(Desk.edge, lineWidth: 1).allowsHitTesting(false) }
    }
}

private func cardTitle(_ title: String, _ pill: String? = nil) -> some View {
    HStack(spacing: 8) {
        Text(title).font(Desk.font(size: 16, weight: .semibold))
        if let pill { DeskPill(text: pill, color: Desk.live) }
        Spacer(minLength: 0)
    }
}

// MARK: Timers

private struct PhoneTimers: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun

    var body: some View {
        if store.showSetup.timers.isEmpty {
            DeskEmpty(icon: "timer", title: "Timers made on a Mac or iPad show here to start, pause and adjust.")
        } else {
            PhoneColumn { ForEach(store.showSetup.timers) { timer in card(timer) } }
        }
    }

    /// The time and one button. Adding a minute and starting over are in the menu beside it.
    private func card(_ timer: ShowTimer) -> some View {
        let state = store.showLive.timers[timer.id], running = state?.running == true
        return HStack(spacing: 10) {
            Text(timer.name).font(Desk.font(size: 16, weight: .semibold)).lineLimit(2)
            Spacer(minLength: 4)
            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                let value = TimerClock.value(timer, run: state, setup: store.showSetup, at: context.date)
                Text(TimerClock.text(value, format: timer.format)).font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(value < 0 ? Desk.live : running ? Desk.primary : Desk.secondary).lineLimit(1).minimumScaleFactor(0.7)
            }
            Button { run("toggle_timer", ["timer_id": timer.id]) } label: { PhoneRoundIcon(symbol: running ? "pause.fill" : "play.fill", tint: running ? Desk.live : Desk.accent, size: 46) }
                .buttonStyle(.plain).accessibilityLabel((running ? "Pause " : "Start ") + timer.name)
            Menu {
                if !timer.kind.followsClock {
                    Button { run("adjust_timer", ["timer_id": timer.id, "seconds": 60]) } label: { Label("Add a minute", systemImage: "plus") }
                    Button { run("adjust_timer", ["timer_id": timer.id, "seconds": -60]) } label: { Label("Take away a minute", systemImage: "minus") }
                }
                Button { run("reset_timer", ["timer_id": timer.id]) } label: { Label("Reset", systemImage: "arrow.counterclockwise") }
            } label: { Image(systemName: "ellipsis").font(Desk.font(size: 16, weight: .bold)).foregroundStyle(Desk.secondary).frame(width: 30, height: 46).contentShape(Rectangle()) }
                .accessibilityLabel("Options for " + timer.name)
        }
        .modifier(PhoneOnCard(on: running, vertical: 9))
    }
}

// MARK: Messages

private struct PhoneMessages: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    @ObservedObject private var workspace = ShowWorkspace.shared
    @ObservedObject private var choices = ScreenChoices.shared
    @FocusState private var typing: Bool

    private var quick: String { choices.field("messages", "quick_text") }
    private var position: MessageTemplate.Position { MessageTemplate.Position(rawValue: choices.field("messages", "quick_position")) ?? .bottom }
    private var anyShowing: Bool { store.outputs.contains { $0.channels?.message != nil } }
    private func set(_ fields: [String: String]) { run("set_page_fields", ["page": "messages", "values": fields]) }

    var body: some View {
        PhoneColumn {
            ForEach(store.showSetup.messages) { message in saved(message) }
            VStack(alignment: .leading, spacing: 12) {
                cardTitle("Quick message", store.outputs.contains { $0.channels?.message != nil && $0.channels?.messageID == nil } ? "Showing" : nil)
                PhoneWords(prompt: "Type a message for the screens", text: quick) { set(["quick_text": $0]) }.focused($typing)
                Picker("Position", selection: Binding(get: { position.rawValue }, set: { set(["quick_position": $0]) })) {
                    ForEach(MessageTemplate.Position.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0.rawValue) }
                }
                .pickerStyle(.segmented).labelsHidden()
                HStack(spacing: 8) {
                    Button("Hide") { run("hide_message", [:]) }.buttonStyle(PhoneButton()).disabled(!anyShowing)
                    Button("Show") {
                        typing = false
                        run("show_quick_message", ["text": quick, "position": position.rawValue])
                    }
                    .buttonStyle(PhoneButton(primary: true)).disabled(quick.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .deskCard()
        }
    }

    /// A saved message, one tap from the screens once its blanks are filled in.
    @ViewBuilder private func saved(_ message: MessageTemplate) -> some View {
        if message.fields.isEmpty { simple(message) } else { withBlanks(message) }
    }

    /// A message with nothing to fill in: a tap shows it, and another hides it.
    private func simple(_ message: MessageTemplate) -> some View {
        let showing = store.outputs.contains { $0.channels?.messageID == message.id }
        return Button {
            if showing { run("hide_message", [:]) } else { run("show_message", ["message_id": message.id, "values": [String: String]()]) }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(message.name).font(Desk.font(size: 16, weight: .semibold)).foregroundStyle(Desk.primary).lineLimit(1)
                    Text(message.template).font(Desk.font(size: 13)).foregroundStyle(Desk.secondary).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
                if showing { DeskPill(text: "Showing", color: Desk.live, filled: true, label: Desk.label(on: .live)) }
            }
            .modifier(PhoneOnCard(on: showing))
        }
        .buttonStyle(PhonePressStyle()).accessibilityValue(showing ? "Showing" : "")
    }

    private func withBlanks(_ message: MessageTemplate) -> some View {
        let showing = store.outputs.contains { $0.channels?.messageID == message.id }
        let values = workspace.messageValues[message.id] ?? [:]
        let empty = message.fields.filter { (values[$0.name] ?? $0.start).trimmingCharacters(in: .whitespaces).isEmpty }
        // An empty blank reads as a line, so the operator sees what is missing.
        let shown = values.merging(empty.map { ($0.name, "_____") }) { $1 }
        return VStack(alignment: .leading, spacing: 12) {
            cardTitle(message.name, showing ? "Showing" : nil)
            Text(message.filled(shown)).font(Desk.font(size: 14)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(message.fields, id: \.name) { field in
                PhoneWords(prompt: field.name, text: values[field.name] ?? "") { words in
                    var next = workspace.messageValues[message.id] ?? [:]
                    next[field.name] = words
                    run("set_message_blanks", ["message_id": message.id, "values": next])
                }
                .focused($typing)
            }
            if showing {
                Button("Hide") { run("hide_message", [:]) }.buttonStyle(PhoneButton(tint: Desk.live))
            } else {
                Button("Show") {
                    typing = false
                    run("show_message", ["message_id": message.id, "values": values])
                }.buttonStyle(PhoneButton(primary: true)).disabled(!empty.isEmpty)
            }
        }
        .deskCard()
    }
}

// MARK: Stage

private struct PhoneStage: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    @ObservedObject private var choices = ScreenChoices.shared
    @FocusState private var typing: Bool

    private var text: String { choices.field("stage", "message_text") }
    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var flash: Bool { choices.field("stage", "flash") == "on" }
    private var screens: [StudioOutput] { store.outputs.filter(\.isStageScreen) }
    private func set(_ fields: [String: String]) { run("set_page_fields", ["page": "stage", "values": fields]) }

    var body: some View {
        if screens.isEmpty {
            DeskEmpty(icon: "person.wave.2", title: "A stage screen shows the band or speaker their own layout and your notes. Set one up in Displays.", action: "Set up…") {
                run("open_settings", ["page": "displays"])
            }
        } else {
            let showing = screens.compactMap { $0.channels?.stage }.first
            PhoneColumn {
                VStack(alignment: .leading, spacing: 12) {
                    cardTitle("Stage message", showing == nil ? nil : "On stage")
                    if let showing, !store.showSetup.stage.phrases.contains(showing) {
                        Text(showing).font(Desk.font(size: 18, weight: .bold)).foregroundStyle(Color(red: 1, green: 0.84, blue: 0.04))
                            .frame(maxWidth: .infinity, alignment: .leading).padding(13).background(.black, in: Desk.rounded(12))
                    }
                    FlowRow(spacing: 8) {
                        ForEach(store.showSetup.stage.phrases, id: \.self) { phrase in
                            let on = showing == phrase
                            Button {
                                if on { run("hide_stage_message", [:]) } else {
                                    set(["message_text": phrase])
                                    run("show_stage_message", ["text": phrase, "flash": flash])
                                }
                            } label: {
                                Text(phrase).font(Desk.font(size: 14, weight: .medium)).lineLimit(1).padding(.horizontal, 13).frame(height: 38)
                                    .foregroundStyle(on ? Desk.label(on: .live) : Desk.primary)
                                    .background(on ? AnyShapeStyle(Desk.live) : AnyShapeStyle(.white.opacity(0.08)), in: Capsule()).contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    PhoneWords(prompt: "A note only the stage sees", text: text) { set(["message_text": $0]) }.focused($typing)
                    Toggle("Flash", isOn: Binding(get: { flash }, set: { set(["flash": $0 ? "on" : "off"]) })).font(Desk.font(size: 15))
                    HStack(spacing: 8) {
                        Button("Hide") { run("hide_stage_message", [:]) }.buttonStyle(PhoneButton()).disabled(showing == nil)
                        Button("Show") {
                            typing = false
                            run("show_stage_message", ["text": words, "flash": flash])
                        }.buttonStyle(PhoneButton(primary: true)).disabled(words.isEmpty)
                    }
                }
                .deskCard()
                ForEach(screens) { output in screen(output) }
            }
        }
    }

    private func screen(_ output: StudioOutput) -> some View {
        let layouts = store.session.stageLayouts
        return HStack(spacing: 14) {
            Color.black.aspectRatio(16 / 9, contentMode: .fit).overlay { OutputSurface(output: output) }.clipped()
                .deskPreviewFrame(radius: 8).frame(width: 128)
            VStack(alignment: .leading, spacing: 4) {
                Text(output.name).font(Desk.font(size: 15, weight: .semibold)).lineLimit(1)
                Menu {
                    ForEach(layouts) { layout in
                        MenuCheckChoice(title: layout.name, checked: layout.id == output.look?.stageLayoutID) {
                            run("set_output_stage_layout", ["output_id": output.id, "layout_id": layout.id])
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(layouts.first { $0.id == output.look?.stageLayoutID }?.name ?? "Choose a layout").lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(Desk.font(size: 9, weight: .bold))
                    }
                    .font(Desk.font(size: 14, weight: .medium)).foregroundStyle(Desk.accent).frame(minHeight: 40).contentShape(Rectangle())
                }
                .accessibilityLabel("Stage layout on " + output.name)
            }
            Spacer(minLength: 0)
        }
        .deskCard(padding: 12)
    }
}

// MARK: Music

private struct PhoneMusic: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var other = OtherMac.shared
    @ObservedObject private var choices = ScreenChoices.shared
    /// Where the track or volume is being dragged to; the command runs when the drag ends.
    @State private var scrub: Double?
    @State private var volume: Double?

    private var music: MusicStatus { other.music }
    private var loaded: Bool { music.trackID != nil }
    private var shown: MusicPlaylist? {
        let id = choices.shownPlaylistID(in: store)
        return store.showSetup.musicPlaylists.first { $0.id == id }
    }

    var body: some View {
        if store.showSetup.musicPlaylists.isEmpty {
            DeskEmpty(icon: "music.note", title: "Playlists made on a Mac or iPad show here to play during the service.")
        } else {
            PhoneColumn {
                nowPlaying
                if let shown { tracks(shown) }
            }
        }
    }

    private var nowPlaying: some View {
        VStack(spacing: 14) {
            VStack(spacing: 2) {
                Text(music.trackName ?? "Nothing playing").font(Desk.font(size: 18, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(loaded ? Desk.primary : Desk.secondary)
                if let issue = music.issue { Text(issue).font(Desk.font(size: 13)).foregroundStyle(Desk.live) }
            }
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let length = loaded ? max(music.duration, 0.01) : 1
                let place = loaded ? min(scrub ?? music.elapsed, length) : 0
                VStack(spacing: 2) {
                    Slider(value: Binding(get: { place }, set: { scrub = $0 }), in: 0...length) { editing in
                        if !editing, let target = scrub { run("seek_music", ["seconds": target]); scrub = nil }
                    }
                    .disabled(!loaded).accessibilityLabel("Track position")
                    HStack {
                        Text(TimerClock.text(place, format: .automatic))
                        Spacer()
                        Text("-" + TimerClock.text(loaded ? length - place : 0, format: .automatic))
                    }
                    .font(Desk.font(size: 12)).monospacedDigit().foregroundStyle(Desk.secondary)
                }
            }
            HStack(spacing: 22) {
                Button { run("previous_music_track", [:]) } label: { PhoneRoundIcon(symbol: "backward.end.fill", size: 48) }
                    .buttonStyle(.plain).disabled(!loaded).accessibilityLabel("Previous track")
                Button { playPause() } label: { PhoneRoundIcon(symbol: music.playing ? "pause.fill" : "play.fill", tint: Desk.accent, size: 62) }
                    .buttonStyle(.plain).disabled(!loaded && shown?.trackIDs.isEmpty != false).accessibilityLabel(music.playing ? "Pause" : "Play")
                Button { run("next_music_track", [:]) } label: { PhoneRoundIcon(symbol: "forward.end.fill", size: 48) }
                    .buttonStyle(.plain).disabled(!loaded).accessibilityLabel("Next track")
            }
            HStack(spacing: 10) {
                Image(systemName: "speaker.fill")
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
                .accessibilityLabel("Music volume")
                Image(systemName: "speaker.wave.3.fill")
            }
            .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary)
            HStack(spacing: 8) {
                Button(music.fadingOut ? "Fading out…" : "Fade out") { run("fade_out_music", ["seconds": 4]) }
                    .buttonStyle(PhoneButton()).disabled(!music.playing || music.fadingOut)
                Button("Stop") { run("stop_music", [:]) }.buttonStyle(PhoneButton(tint: Desk.live)).disabled(!loaded)
            }
        }
        .deskCard()
    }

    private func playPause() {
        if music.playing { run("pause_music", [:]) }
        else if loaded { run("resume_music", [:]) }
        else if let shown { run("play_music_playlist", ["playlist_id": shown.id]) }
    }

    @ViewBuilder private func tracks(_ playlist: MusicPlaylist) -> some View {
        Menu {
            ForEach(store.showSetup.musicPlaylists) { choice in
                MenuCheckChoice(title: choice.name, checked: choice.id == playlist.id) { run("select_music_playlist", ["playlist_id": choice.id]) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(playlist.name).font(Desk.font(size: 17, weight: .semibold)).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(Desk.font(size: 10, weight: .bold)).foregroundStyle(Desk.secondary)
            }
            .foregroundStyle(Desk.primary).frame(minHeight: 40).contentShape(Rectangle())
        }
        .accessibilityLabel("Playlist: " + playlist.name)
        VStack(spacing: 0) {
            if playlist.trackIDs.isEmpty { Text("This playlist has no songs yet.").font(Desk.font(size: 14)).foregroundStyle(Desk.secondary).padding(14) }
            ForEach(Array(playlist.trackIDs.enumerated()), id: \.offset) { index, id in
                let track = store.showSetup.audio.tracks.first { $0.id == id }
                let current = music.trackID == id && music.playlistID == playlist.id
                Button { run("play_music_playlist", ["playlist_id": playlist.id, "track_id": id]) } label: {
                    HStack(spacing: 12) {
                        Group {
                            if current { Image(systemName: music.playing ? "speaker.wave.2.fill" : "pause.fill").foregroundStyle(Desk.accent) }
                            else { Text("\(index + 1)").foregroundStyle(Desk.quiet) }
                        }
                        .font(Desk.font(size: 13)).monospacedDigit().frame(width: 24)
                        Text(track?.name ?? "Missing track").font(Desk.font(size: 15, weight: current ? .semibold : .regular)).lineLimit(1)
                            .foregroundStyle(current ? Desk.accent : Desk.primary)
                        Spacer(minLength: 8)
                        Text(TimerClock.text(track?.duration ?? 0, format: .automatic)).font(Desk.font(size: 13)).monospacedDigit().foregroundStyle(Desk.secondary)
                    }
                    .padding(.horizontal, 12).frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityValue(current ? (music.playing ? "Playing" : "Paused") : "")
                if index < playlist.trackIDs.count - 1 { DeskRule().padding(.leading, 48) }
            }
        }
        .deskCard(padding: 0)
    }
}
#endif
