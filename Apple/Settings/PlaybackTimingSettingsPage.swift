import SwiftUI

/// Settings › Director › Playback Apps & Timing: what a playback app, MIDI and the guide track tell Screens, and
/// timing a song from a recording.
struct PlaybackTimingSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    @ObservedObject private var band = BandFollowing.shared
    @ObservedObject private var choices = ScreenChoices.shared
    private var message: String { choices.notice("band") }
    private var setup: BandSyncSetup { store.showSetup.band }
    private var inputs: [AudioDevices.Device] { AudioDevices.all().filter { $0.inputChannels > 0 } }

    var body: some View {
        ShowPage(title: "Playback Apps & Timing", symbol: "metronome", detail: "Slides that follow tracks instead of a voice", done: {}) {
            DeskSection(title: "Playback app", detail: "Apps send the song, playhead and sections to Screens, which they find on the network by themselves") {
                VStack(alignment: .leading, spacing: 4) {
                    SettingRow(title: "Listen for a playback app", detail: band.song.map { "Playing " + $0 + (band.playhead.map { " at " + TimerClock.text($0, format: .automatic) } ?? "") } ?? "Nothing received yet.") { Toggle("", isOn: bind(\.playbackEnabled, "playback_enabled")).labelsHidden() }
                    SettingRow(title: "Move slides along a timed song") { Toggle("", isOn: bind(\.followTiming, "follow_timing")).labelsHidden() }
                }.deskCard()
            }
            DeskSection(title: "MIDI section markers", detail: "MultiTracks Playback, Prime and Ableton can send a note or program change at each section") {
                VStack(alignment: .leading, spacing: 4) {
                    SettingRow(title: "Go to sections from MIDI") { Toggle("", isOn: bind(\.midiSectionsEnabled, "midi_sections_enabled")).labelsHidden() }
                    SettingRow(title: "Channel") { NumberField(value: Double(setup.midiSectionsChannel), width: 44) { run("set_band_sync", ["midi_sections_channel": max(1, min(16, Int($0)))]) } }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: PhoneLayout.isPhone ? 2 : 3), alignment: .leading, spacing: 4) {
                        ForEach(setup.midiSections.keys.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }, id: \.self) { key in
                            HStack { Text(key).font(Desk.font(size: 11, weight: .semibold)).frame(width: 24, alignment: .trailing)
                                CommitField(prompt: "Section", value: setup.midiSections[key] ?? "", width: PhoneLayout.isPhone ? 108 : 120) { run("set_midi_section_map", ["map": [key: $0]]) } }
                        }
                    }
                }.deskCard()
            }
            DeskSection(title: "Guide track", detail: "Screens hears the spoken calls (\u{201C}Chorus, two, three, four\u{201D}) on the Mac, and goes to that section") {
                VStack(alignment: .leading, spacing: 4) {
                    SettingRow(title: "Follow the guide track", detail: band.lastCall.map { "Last section call: " + $0 }) { Toggle("", isOn: bind(\.guideEnabled, "guide_enabled")).labelsHidden() }
                    SettingRow(title: "Input") {
                        Picker("", selection: Binding(get: { setup.guideDeviceUID }, set: { run("set_band_sync", ["guide_device_uid": $0]) })) {
                            Text("\(SystemWords.device)'s default input").tag("")
                            ForEach(inputs) { Text("\($0.name) (\($0.inputChannels) ch)").tag($0.id) }
                        }.choiceWidth(240)
                    }
                    SettingRow(title: "Channel") { NumberField(value: Double(setup.guideChannel), width: 44) { run("set_band_sync", ["guide_channel": max(1, min(64, Int($0)))]) } }
                    if setup.guideEnabled { DirectorPermissionRows(run: run) }
                }.deskCard()
            }
            DeskSection(title: "Timing for " + (store.selectedItem?.title ?? "the selected song"), detail: message.isEmpty ? "Timed songs follow a playback app's playhead exactly." : message) {
                HStack {
                    // Slides are timed by recording on the Timeline above the slides, its one home.
                    Button("Timeline…") {
                        run("set_slide_view", ["timeline": true])
                        run("open_workspace_view", ["view": DeskDestination.run.rawValue])
                    }.buttonStyle(DeskControl()).disabled(store.selectedItem == nil)
                        .help("Record and adjust when each slide comes on the Timeline above the slides")
                    Button("Time from a recording…") { run("open_file_chooser", ["purpose": "time_song_from_recording"]) }
                        .buttonStyle(DeskControl()).disabled(store.selectedItem == nil)
                    Button("Make slides from a recording…") { run("open_file_chooser", ["purpose": "slides_from_recording"]) }
                        .buttonStyle(DeskControl())
                    Spacer()
                }.deskCard()
            }
        }
    }

    private func bind(_ path: KeyPath<BandSyncSetup, Bool>, _ key: String) -> Binding<Bool> {
        Binding(get: { setup[keyPath: path] }, set: { run("set_band_sync", [key: $0]) })
    }
}
