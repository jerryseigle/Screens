import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The library's care and feeding: the Changes list, backups, where the library lives, bringing songs and slides
/// in, graphics, sound, and keeping the screens up if Screens quits unexpectedly.
struct LibraryDesk: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var library = LibraryManager.shared
    let run: DeskRun
    let done: () -> Void
    /// The sections to show: all of them on the Library page, a few on each Settings page.
    var parts: Set<LibraryPart> = Set(LibraryPart.allCases)

    enum LibraryPart: CaseIterable { case changes, imports, graphics, mediaFolders, sound, backups, safety }
    @ObservedObject private var choices = ScreenChoices.shared
    private var message: String { choices.notice("library") }
    private var problems: [JSONRecord] { choices.list("library.media_problems") }
    private var prompt: String { choices.field("library", "graphic_prompt") }
    private var praiseQuery: String { choices.field("library", "praise_query") }
    private var praiseResults: [JSONRecord] { choices.list("library.praisecharts") }
    private var designTitle: String { choices.field("library", "design_title") }
    private var palette: String { choices.field("library", "palette").ifEmpty("midnight") }

    private func type(_ name: String, _ value: String) { run("set_page_fields", ["page": "library", "values": [name: value]]) }

    var body: some View {
        ShowPage(title: "Library", symbol: "books.vertical", detail: message.isEmpty ? "Changes, backups, imports, graphics and sound" : message, done: done) {
            if parts.contains(.changes) { changes }
            if parts.contains(.imports) { imports }
            if parts.contains(.graphics) { graphics }
            if parts.contains(.mediaFolders) { MediaFoldersSection(store: store, run: run) }
            if parts.contains(.sound) { sound }
            if parts.contains(.backups) { backups }
            if parts.contains(.safety) { safety }
        }
    }

    // MARK: Changes

    private var changes: some View {
        DeskSection(title: "Changes", detail: "Every edit, who made it, and a way to take it back") {
            VStack(alignment: .leading, spacing: 4) {
                if store.changeHistory.isEmpty { Text("No edits yet in this session.").font(Desk.font(size: 12)).foregroundStyle(Desk.secondary) }
                ForEach(Array(store.changeHistory.prefix(15).enumerated()), id: \.offset) { index, change in
                    HStack(spacing: 8) {
                        Image(systemName: change.source == "assistant" ? "sparkles" : change.source == "operator" || change.source == nil ? "person" : "gearshape")
                            .foregroundStyle(change.source == "assistant" ? Desk.accent : Desk.secondary).frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(change.summary ?? "Edit").font(Desk.font(size: 12)).lineLimit(1)
                            Text((change.source == "assistant" ? "Chatbot" : (change.source ?? "operator").capitalizedFirst) + (change.date.map { " · " + $0.formatted(date: .omitted, time: .shortened) } ?? ""))
                                .font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary)
                        }
                        Spacer()
                        Button(index == 0 ? "Take back" : "Take back to here") { run("take_back_change", ["change_id": String(index + 1)]) }.buttonStyle(DeskControl())
                    }
                }
            }.deskCard()
        }
    }

    // MARK: Imports

    private var imports: some View {
        DeskSection(title: "Bring songs and slides in", detail: "ProPresenter, Keynote, OpenLyrics, ChordPro, SongSelect, pictures, PDFs and sermon notes") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button("Import files…") { choose(folders: true) { paths in Task { await perform("import_files", ["paths": paths]) } } }.buttonStyle(DeskControl(primary: true))
                    Button("Import to library…") { choose(folders: true) { paths in Task { await perform("import_files", ["paths": paths, "destination": "library"]) } } }.buttonStyle(DeskControl())
                    Button("ProPresenter library") { Task { await perform("import_propresenter_library", [:]) } }.buttonStyle(DeskControl())
                }
                HStack {
                    Button("Pictures or PDF as slides…") { choose(folders: true) { paths in Task { await perform("import_pictures_as_slides", ["paths": paths]) } } }.buttonStyle(DeskControl())
                    Button("Sermon notes as slides…") { choose(folders: false) { paths in Task { await perform("import_document_as_slides", ["source": paths.first ?? ""]) } } }.buttonStyle(DeskControl())
                    Button("Fill Planning Center songs") { Task { await perform("fill_planning_songs", [:]) } }.buttonStyle(DeskControl()).disabled(!store.service.id.hasPrefix("planning-center/"))
                    Button("Arrange Planning Center songs") { Task { await perform("arrange_planning_songs", [:]) } }.buttonStyle(DeskControl()).disabled(!store.service.id.hasPrefix("planning-center/"))
                        .help("Give songs already in this service Planning Center's song order, without changing their slides.")
                }
                DeskRule()
                SettingRow(title: "PraiseCharts", detail: PraiseChartsConnection.shared.signedIn ? "Signed in." : "Sign in to search your PraiseCharts library and bring songs in with their chords.") {
                    if PraiseChartsConnection.shared.signedIn {
                        Button("Sign out") { run("sign_out_of_praisecharts", [:]) }.buttonStyle(DeskControl())
                    } else {
                        Button("Sign in…") { Task { await perform("sign_in_to_praisecharts", [:]) } }.buttonStyle(DeskControl())
                    }
                }
                HStack {
                    CommitField(prompt: "Search PraiseCharts", value: praiseQuery, width: 260) { type("praise_query", $0); Task { await search() } }
                    Button("Search") { Task { await search() } }.buttonStyle(DeskControl())
                }
                ForEach(Array(praiseResults.prefix(8).enumerated()), id: \.offset) { _, song in
                    HStack {
                        Text(song["title"] as? String ?? "").font(Desk.font(size: 12, weight: .semibold))
                        Text(song["artists"] as? String ?? "").font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
                        if song["owned"] as? Bool == true { DeskPill(text: "In your library", color: Desk.next) }
                        Spacer()
                        Button("Add") { Task { await perform("import_praisecharts_song", ["song_id": song["song_id"] ?? 0]) } }.buttonStyle(DeskControl())
                    }
                }
            }.deskCard()
        }
    }

    private func search() async {
        do { choices.show("library.praisecharts", (try await store.performAsync("search_praisecharts", ["query": praiseQuery]))["songs"] as? [JSONRecord] ?? []) }
        catch { choices.report("library", error.localizedDescription) }
    }

    // MARK: Graphics

    private var graphics: some View {
        DeskSection(title: "Graphics", detail: "Title cards and moving backgrounds made on this Mac, or pictures from an image service with your own key") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    CommitField(prompt: "Title, such as Hope Rising", value: designTitle, width: 240) { type("design_title", $0) }
                    Picker("", selection: Binding(get: { palette }, set: { type("palette", $0) })) { ForEach(GraphicDesign.Palette.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0.rawValue) } }.frame(width: 120)
                    Button("Title card") { Task { await perform("design_graphic", ["kind": "title", "title": designTitle.ifEmpty("Welcome"), "palette": palette]) } }.buttonStyle(DeskControl())
                    Menu("Moving background") {
                        ForEach(MotionLoop.Style.allCases, id: \.self) { style in
                            Button(style.rawValue.capitalized) { Task { await perform("make_motion_background", ["style": style.rawValue, "palette": palette]) } }
                        }
                    }.menuStyle(.borderlessButton).fixedSize()
                }
                DeskRule()
                ForEach(Graphics.Provider.allCases, id: \.self) { provider in
                    SettingRow(title: provider.title, detail: provider.hasKey ? "Key saved · " + provider.model : "Get a key at " + provider.signUp) {
                        SecureCommitField(prompt: provider.hasKey ? "Replace key" : "Paste API key") { run("set_image_provider", ["provider": provider.rawValue, "key": $0]) }
                    }
                }
                HStack {
                    CommitField(prompt: "Describe a picture to make", value: prompt) { type("graphic_prompt", $0) }
                    Button("Make picture") { Task { await perform("generate_image", ["prompt": prompt]) } }.buttonStyle(DeskControl(primary: true)).disabled(prompt.isEmpty || Graphics.defaultProvider == nil)
                }
            }.deskCard()
        }
    }

    // MARK: Sound

    private var sound: some View {
        let routing = store.showSetup.audio
        return DeskSection(title: "Sound", detail: "Where music, video sound and clips play, and how loud") {
            VStack(alignment: .leading, spacing: 4) {
                SettingRow(title: "Output") {
                    Picker("", selection: Binding(get: { routing.outputDeviceUID }, set: { run("set_audio_routing", ["output_device_uid": $0]) })) {
                        Text("Mac's default output").tag("")
                        ForEach(AudioDevices.all().filter { $0.outputChannels > 0 }) { Text($0.name).tag($0.id) }
                    }.frame(width: 260)
                }
                ForEach([("Music", "music_level", routing.musicLevel), ("Video sound", "video_level", routing.videoLevel), ("Clips", "clip_level", routing.clipLevel), ("Main", "master_level", routing.masterLevel)], id: \.1) { title, key, value in
                    SettingRow(title: title) { Slider(value: Binding(get: { value }, set: { run("set_audio_routing", [key: $0]) }), in: 0...1).frame(width: 220) }
                }
                SettingRow(title: "Lower the music while a video speaks") {
                    Toggle("", isOn: Binding(get: { routing.duckMusicForVideo }, set: { run("set_audio_routing", ["duck_music_for_video": $0]) })).labelsHidden()
                }
            }.deskCard()
        }
    }

    // MARK: Backups and location

    private var backups: some View {
        let settings = store.showSetup.backups
        return DeskSection(title: "Backups", detail: "Every service, presentation, theme and setting. Restoring backs up the current library first.") {
            VStack(alignment: .leading, spacing: 4) {
                SettingRow(title: "Back up automatically", detail: "Every \(Int(settings.intervalHours)) hours, keeping \(settings.keep).") {
                    Toggle("", isOn: Binding(get: { settings.enabled }, set: { run("set_backup_settings", ["enabled": $0]) })).labelsHidden()
                }
                SettingRow(title: "Keep") { NumberField(value: Double(settings.keep), width: 50) { run("set_backup_settings", ["keep": max(1, min(365, Int($0)))]) } }
                HStack {
                    Button("Back up now") { run("back_up_now", [:]) }.buttonStyle(DeskControl())
                    Menu("Restore…") {
                        ForEach(library.backups.prefix(20), id: \.self) { backup in
                            Button(backup.lastPathComponent) { run("restore_backup", ["backup_id": backup.lastPathComponent]) }
                        }
                    }.menuStyle(.borderlessButton).fixedSize().disabled(library.backups.isEmpty)
                    Spacer()
                }
                DeskRule()
                SettingRow(title: "Library folder", detail: LibraryPaths.root.path) {
                    HStack {
                        Button("Move…") { chooseFolder { run("move_library", ["folder": $0]) } }.buttonStyle(DeskControl())
                        Button("Open another…") { choose(folders: false) { paths in run("open_library", ["path": paths.first ?? ""]) } }.buttonStyle(DeskControl())
                    }
                }
            }.deskCard()
        }
    }

    private var safety: some View {
        DeskSection(title: "Safety", detail: "Hold the screens if Screens quits unexpectedly, and find media problems before a service") {
            VStack(alignment: .leading, spacing: 6) {
                SettingRow(title: "Crash protection", detail: "The displays keep their last picture and Screens reopens with every display as it was.") {
                    Toggle("", isOn: Binding(get: { OutputGuardian.enabled }, set: { run("set_crash_protection", ["enabled": $0]) })).labelsHidden()
                }
                SettingRow(title: "Check media", detail: problems.isEmpty ? "Folders and music that moved, music kept somewhere temporary, and very large videos." : "\(problems.count) problems found.") {
                    Button("Check now") {
                        do {
                            let found = try store.perform("check_media")["problems"] as? [JSONRecord] ?? []
                            choices.show("library.media_problems", found)
                            choices.report("library", found.isEmpty ? "No media problems." : "")
                        } catch { choices.report("library", error.localizedDescription) }
                    }.buttonStyle(DeskControl())
                }
                ForEach(Array(problems.enumerated()), id: \.offset) { _, problem in
                    Text("\(problem["name"] as? String ?? ""): \(problem["fix"] as? String ?? "")").font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
                }
                SettingRow(title: "Copy music into the library", detail: "So music on Downloads, the desktop or a drive cannot go missing.") {
                    Button("Collect music") { Task { await perform("collect_music", [:]) } }.buttonStyle(DeskControl())
                }
                SettingRow(title: "Copy linked videos into the library", detail: "Long videos play from where they are on this Mac. Copy the ones on Downloads, the desktop or a drive, or all of them before moving to another Mac.") {
                    HStack {
                        Button("Collect videos") { Task { await perform("collect_media", [:]) } }.buttonStyle(DeskControl())
                        Button("Copy all") { Task { await perform("collect_media", ["all": true]) } }.buttonStyle(DeskControl())
                    }
                }
            }.deskCard()
        }
    }

    // MARK: Helpers

    /// Names sections of Planning Center's song order that match no section of the song, so the operator can check them.
    private static func unmatchedNote(_ result: JSONRecord) -> String {
        let songs = (result["unmatched"] as? [JSONRecord] ?? []).compactMap { song -> String? in
            guard let title = song["title"] as? String, let labels = song["labels"] as? [String] else { return nil }
            return "\(title) (\(labels.joined(separator: ", ")))"
        }
        return songs.isEmpty ? "" : " Not found in the song: \(songs.joined(separator: "; "))."
    }

    private func perform(_ name: String, _ args: JSONRecord) async {
        choices.report("library", "Working…")
        do {
            let result = try await store.performAsync(name, args)
            let message: String
            if let imported = result["imported"] as? [JSONRecord] { message = "Imported \(imported.count)" + ((result["skipped"] as? [Any]).map { $0.isEmpty ? "." : ", skipped \($0.count)." } ?? ".") }
            else if let slides = result["slides"] { message = "Made \(slides) slides." }
            else if result["media_id"] != nil { message = "Added to the media bin." }
            else if let copied = result["copied"] { message = "Copied \(copied) files." }
            else if let filled = result["filled"] as? [String] { message = "Filled \(filled.count) songs." }
            else if let arranged = result["arranged"] as? [String] { message = "Gave \(arranged.count) songs Planning Center's order." }
            else { message = "Done." }
            choices.report("library", message + Self.unmatchedNote(result))
        } catch { choices.report("library", error.localizedDescription) }
    }

    private func choose(folders: Bool, _ chosen: @escaping ([String]) -> Void) {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = folders
        if panel.runModal() == .OK { chosen(panel.urls.map(\.path)) }
        #endif
    }

    private func chooseFolder(_ chosen: @escaping (String) -> Void) {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { chosen(url.path) }
        #endif
    }
}

/// A key entry that never shows the key, saving when the operator presses Return.
struct SecureCommitField: View {
    let prompt: String
    let commit: (String) -> Void
    @State private var text = ""

    var body: some View {
        SecureField(prompt, text: $text).textFieldStyle(.plain).font(Desk.font(size: 12)).deskField().frame(width: 220)
            .onSubmit { if !text.isEmpty { commit(text); text = "" } }
    }
}
