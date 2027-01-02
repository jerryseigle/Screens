import SwiftUI

/// A slide's menu, the same in the slide grid's right-click menu and beside each slide in the Flow Editor. It reaches
/// what Screens already does to a slide: editing, themes, transitions, auto-advance, the steps it runs when it goes
/// live, its hot key, its media, its section and label, its text style, and copying, pasting and removing it. Every item runs an
/// existing command, so a chatbot does the same with the commands named beside each one.
struct SlideMenuItems: View {
    @ObservedObject var store: StudioStore
    let item: ServiceItem
    let slide: StudioSlide
    /// In an arrangement the grid shows the play order, so slides move in the arrangement bar instead.
    var arranged = false
    let run: DeskRun
    let show: ShowDeskSheet
    let enterCustomTiming: (SlideTimingTarget, Double?) -> Void

    /// The slide's main text box, whose style Copy and Paste text style use.
    private var textBox: SlideObject? { slide.flowTextIndex.map { slide.objects[$0] } }

    var body: some View {
        Button("Edit slide") { show(.editSlide(slide)) }
        Button(slide.isDisabled ? "Enable slide" : "Disable slide") {
            run("edit_slide", ["slide_id": slide.id, "disabled": !slide.isDisabled])
        }
        Divider()
        ApplyThemeMenu(store: store, target: ["slide_id": slide.id], run: run)
        Button("Transitions…") { TransitionEditTarget.slide(item.id, slide.id).open(in: store) }
        Menu("Auto-advance") {
            SlideTimingOptions(target: .slide(slide.id), seconds: slide.autoAdvanceSeconds ?? 0, run: run, enterCustom: enterCustomTiming)
        }
        Button(slide.hotKey.map { "Hot key: \($0)…" } ?? "Hot key…") { run("set_slide_hot_key_editor", ["slide_id": slide.id]) }
        Divider()
        SlideActionMenu(store: store, slide: slide, run: run)
        mediaMenu
        if let movie = item.movie(on: slide, media: store.media(for: slide)) { VideoLoopControl(asset: movie, place: .slideMenu, run: { run($0, $1) }) }
        destinationMenu
        Divider()
        SlideSectionMenu(store: store, item: item, slide: slide, run: run)
        SlideLabelMenu(store: store, item: item, slide: slide, run: run)
        Toggle("Play as announcement", isOn: Binding(get: { item.playsAsAnnouncement(slide) }, set: { enabled in
            let mode = AnnouncementMode(included: enabled, inheriting: item.playsAsAnnouncement)
            run("edit_slide", ["slide_id": slide.id, "announcement_mode": mode.rawValue])
        }))
        Divider()
        Button("Copy text style") { if let box = textBox { run("copy_object_style", ["object_id": box.id]) } }
            .disabled(textBox == nil)
        Button("Paste text style") { if let box = textBox { run("paste_object_style", ["object_id": box.id]) } }
            .disabled(textBox == nil || store.session.copiedObjectStyle == nil)
        Divider()
        Button("Cut") { cut() }
        Button("Copy") { run("copy_slide_to_clipboard", ["slide_id": slide.id]) }
        Button("Paste") { run("paste_slide_from_clipboard", ["item_id": item.id, "after_slide_id": slide.id]) }
        Button("Duplicate") { run("duplicate_slide", ["slide_id": slide.id]) }
        Button("Delete") { run("delete_slide", ["slide_id": slide.id]) }
        if !arranged, let index = item.slides.firstIndex(where: { $0.id == slide.id }) {
            Divider()
            Button("Move earlier") { run("move_slide", ["slide_id": slide.id, "to_index": index - 1]) }
                .disabled(index == 0)
            Button("Move later") { run("move_slide", ["slide_id": slide.id, "to_index": index + 1]) }
                .disabled(index + 1 == item.slides.count)
        }
    }

    /// The photo or video that starts when the slide is taken (set_slide_media, clear_slide_media).
    private var mediaMenu: some View {
        Menu {
            MenuCheckChoice(title: "None", checked: slide.backgroundMediaID == nil) { run("clear_slide_media", ["slide_id": slide.id]) }
            if !store.service.media.isEmpty { Divider() }
            ForEach(store.service.media) { asset in
                MenuCheckChoice(title: asset.name, picture: MenuPicture.media(asset), checked: slide.backgroundMediaID == asset.id) {
                    run("set_slide_media", ["slide_id": slide.id, "media_id": asset.id])
                }
            }
            Divider()
            Button("Media bin…") { run("show_media_browser", ["visible": true]) }
        } label: { MenuPictureLabel("Media", systemImage: "photo") }
    }

    /// Every following display, or only stage screens while the audience keeps its slide (edit_slide destination).
    private var destinationMenu: some View {
        Menu {
            ForEach(SlideDestination.allCases, id: \.self) { choice in
                MenuCheckChoice(title: choice.title, checked: (slide.destination ?? .all) == choice) {
                    run("edit_slide", ["slide_id": slide.id, "destination": choice.rawValue])
                }
            }
        } label: { MenuPictureLabel("Slide destination", systemImage: "person.wave.2") }
    }

    /// Cut copies the slide first and removes it only once the copy is on the clipboard.
    private func cut() {
        do {
            try store.perform("copy_slide_to_clipboard", ["slide_id": slide.id])
            run("delete_slide", ["slide_id": slide.id])
        } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}

/// Add action: a step the slide runs each time it goes live, chosen from what Screens already has, such as a Look,
/// a timer, a macro, a message, an overlay, music, an input or recording. Each choice adds one step with
/// set_slide_actions, and Edit actions… opens the slide's full list of steps.
struct SlideActionMenu: View {
    @ObservedObject var store: StudioStore
    let slide: StudioSlide
    let run: DeskRun

    var body: some View {
        Menu {
            ActionChoiceItems(store: store, run: run, add: add)
            Divider()
            // MIDI, lighting, OSC, web requests and waits need words and numbers, so they are made in the step editor.
            Button("Edit actions…") { editActions() }
        } label: {
            MenuPictureLabel(slide.actions.map { "Add action (\($0.count) on this slide)" } ?? "Add action", systemImage: "bolt.horizontal")
        }
    }

    /// Adds one step after the slide's other steps.
    private func add(_ command: String, _ arguments: JSONRecord) {
        let steps = (slide.actions ?? []).map(\.record) + [["command": command, "arguments": arguments]]
        run("set_slide_actions", ["slide_id": slide.id, "actions": steps])
    }

    /// The slide's full list of steps, in the song and slide tools.
    private func editActions() {
        run("set_song_tools", ["slide_id": slide.id])
        run("open_workspace_view", ["view": DeskDestination.song.rawValue])
    }
}

/// The steps Add action offers, grouped as ProPresenter's are: clearing layers, a Look, a stage layout, a timer, an
/// overlay, a message, music, an audio or video input, a macro, and recording or streaming. A slide's Add action
/// menu and the Timeline's Actions track both use it; `add` receives the chosen command and its inputs.
struct ActionChoiceItems: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    let add: (String, JSONRecord) -> Void

    var body: some View {
        let setup = store.showSetup
        Group {
            Menu {
                Button("All layers") { add("clear_service_layers", ["channels": LiveChannel.allCases.map(\.rawValue)]) }
                Button("Clear to logo") { add("clear_to_logo", [:]) }
                Divider()
                ForEach(LiveChannel.allCases) { channel in
                    Button(channel.title) { add("clear_service_layers", ["channels": [channel.rawValue]]) }
                }
            } label: { MenuPictureLabel("Clear", systemImage: "xmark.circle") }
            Menu {
                ForEach(store.session.savedLooks ?? []) { look in
                    Button(look.name) { add("apply_look_preset", ["preset_id": look.id]) }
                }
                if !(store.session.savedLooks ?? []).isEmpty { Divider() }
                Button("Edit Looks…") { run("open_workspace_view", ["view": DeskDestination.looks.rawValue]) }
            } label: { MenuPictureLabel("Look", systemImage: "rectangle.3.group") }
            stageMenu
            Menu {
                ForEach(setup.timers) { timer in
                    Menu(timer.name) {
                        Button("Start") { add("start_timer", ["timer_id": timer.id]) }
                        Button("Start over") { add("start_timer", ["timer_id": timer.id, "restart": true]) }
                        Button("Stop") { add("stop_timer", ["timer_id": timer.id]) }
                        Button("Reset") { add("reset_timer", ["timer_id": timer.id]) }
                    }
                }
                if !setup.timers.isEmpty { Divider() }
                Button("Timers…") { drawer("timers") }
            } label: { MenuPictureLabel("Timer", systemImage: "timer") }
            Menu {
                ForEach(setup.overlays) { overlay in
                    Menu(overlay.name) {
                        Button("Show") { add("show_overlay", ["overlay_id": overlay.id]) }
                        Button("Hide") { add("hide_overlay", ["overlay_id": overlay.id]) }
                        Button("Show or hide") { add("toggle_overlay", ["overlay_id": overlay.id]) }
                    }
                }
                if !setup.overlays.isEmpty { Divider() }
                Button("Overlays…") { drawer("overlays") }
            } label: { MenuPictureLabel("Overlay", systemImage: "square.2.layers.3d") }
            Menu {
                ForEach(setup.messages) { message in
                    Button(message.name) { add("show_message", ["message_id": message.id]) }
                }
                Button("Hide message") { add("hide_message", [:]) }
                Divider()
                Button("Messages…") { drawer("messages") }
            } label: { MenuPictureLabel("Message", systemImage: "text.bubble") }
            Menu {
                ForEach(setup.musicPlaylists) { playlist in
                    Button(playlist.name) { add("play_music_playlist", ["playlist_id": playlist.id]) }
                }
                if !setup.musicPlaylists.isEmpty { Divider() }
                Button("Fade out music") { add("fade_out_music", [:]) }
                Button("Next track") { add("next_music_track", [:]) }
                Divider()
                Button("Music…") { drawer("music") }
            } label: { MenuPictureLabel("Music", systemImage: "music.note") }
            Menu {
                ForEach(setup.inputs.audioInputs) { input in
                    Menu(input.name) {
                        ForEach(AudioInput.Mode.allCases, id: \.self) { mode in
                            Button(mode.title) { add("update_audio_input", ["audio_input_id": input.id, "mode": mode.rawValue]) }
                        }
                    }
                }
                if !setup.inputs.audioInputs.isEmpty { Divider() }
                Button("Audio inputs…") { run("open_settings", ["page": "inputs"]) }
            } label: { MenuPictureLabel("Audio input", systemImage: "slider.vertical.3") }
            Menu {
                ForEach(setup.inputs.videoInputs) { input in
                    Button(input.name) { add("show_video_input", ["video_input_id": input.id]) }
                }
                if !setup.inputs.videoInputs.isEmpty { Divider() }
                Button("Video inputs…") { run("open_settings", ["page": "inputs"]) }
            } label: { MenuPictureLabel("Video input", systemImage: "video") }
            Menu {
                ForEach(setup.macros) { macro in
                    Button(macro.name) { add("run_macro", ["macro_id": macro.id]) }
                }
                if !setup.macros.isEmpty { Divider() }
                Button("Macros…") { drawer("macros") }
            } label: { MenuPictureLabel("Macro", systemImage: "bolt") }
            Menu {
                Button("Start recording") { add("start_recording", [:]) }
                Button("Stop recording") { add("stop_recording", [:]) }
                Button("Start streaming") { add("start_stream", [:]) }
                Button("Stop streaming") { add("stop_stream", [:]) }
                Divider()
                Button("Live…") { run("open_workspace_view", ["view": DeskDestination.broadcast.rawValue]) }
            } label: { MenuPictureLabel("Recording and streaming", systemImage: "record.circle") }
        }
    }

    /// Stage screens and their layouts: one list for a single stage screen, a menu for each when there are several.
    @ViewBuilder
    private var stageMenu: some View {
        let screens = store.outputs.filter(\.isStageScreen)
        let layouts = store.session.stageLayouts
        Menu {
            if screens.count == 1, let screen = screens.first {
                ForEach(layouts) { layout in
                    Button(layout.name) { add("set_output_stage_layout", ["output_id": screen.id, "layout_id": layout.id]) }
                }
            } else {
                ForEach(screens) { screen in
                    Menu(screen.name) {
                        ForEach(layouts) { layout in
                            Button(layout.name) { add("set_output_stage_layout", ["output_id": screen.id, "layout_id": layout.id]) }
                        }
                    }
                }
            }
            if !screens.isEmpty && !layouts.isEmpty { Divider() }
            Button("Stage layouts…") { run("open_stage_designer", [:]) }
        } label: { MenuPictureLabel("Stage layout", systemImage: "person.wave.2") }
    }

    private func drawer(_ tab: String) { run("show_controls_drawer", ["visible": true, "tab": tab]) }
}

/// Marks beside a slide's caption, in the slide grid and the Flow Editor: disabled, and stage only.
struct SlideStateMarks: View {
    let slide: StudioSlide
    var size: CGFloat = 10
    /// The slide grid's tiles draw the hot key on the picture instead.
    var showsHotKey = true

    var body: some View {
        if showsHotKey, let key = slide.hotKey { HotKeyCap(letter: key, size: size) }
        if slide.isDisabled {
            Image(systemName: "eye.slash").font(Desk.font(size: size)).foregroundStyle(Desk.quiet)
                .help("Disabled: this slide never goes live, and Next passes over it.").accessibilityLabel("Disabled")
        }
        if slide.isStageOnly {
            Image(systemName: "person.wave.2").font(Desk.font(size: size)).foregroundStyle(Desk.secondary)
                .help("Stage only: only stage screens show this slide.").accessibilityLabel("Stage only")
        }
    }
}
