import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Everything that lets other equipment drive Screens, or that Screens follows: MIDI and the MIDI note map,
/// network ports and who may connect, mappings, Lightkey and ProPresenter.
struct ControlDesk: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var midi = MIDIControl.shared
    @ObservedObject private var network = NetworkControl.shared
    @ObservedObject private var inbox = ControlInbox.shared
    @ObservedObject private var proPresenter = ProPresenterLinkService.shared
    let run: DeskRun
    let done: () -> Void
    /// The sections to show: all of them on the Control page, a few on each Settings page.
    var parts: Set<ControlPart> = Set(ControlPart.allCases)

    enum ControlPart: CaseIterable { case midi, noteMap, network, mappings, lightkey, propresenter }
    @ObservedObject private var choices = ScreenChoices.shared
    private var testCommand: String { choices.field("control", "test_command") }
    private var testResult: String { choices.notice("control") }
    private var learning: Bool { choices.learningMapping != nil }

    private var control: ControlSetup { store.showSetup.control }

    var body: some View {
        ShowPage(title: "Control", symbol: "dial.medium", detail: "MIDI, the network, Stream Deck and Companion, lighting and ProPresenter", done: done) {
            if parts.contains(.midi) {
                DeskSection(title: "MIDI", detail: "Notes, controllers and program changes from a keyboard, controller or playback rig") {
                VStack(alignment: .leading, spacing: 4) {
                    SettingRow(title: "Listen to MIDI") { Toggle("", isOn: Binding(get: { control.midiEnabled }, set: { run("set_midi_settings", ["enabled": $0]) })).labelsHidden() }
                    SettingRow(title: "Sources", detail: midi.sources.isEmpty ? "No MIDI devices are connected." : "None checked listens to every source.") {
                        Menu(control.midiSources.isEmpty ? "All sources" : control.midiSources.joined(separator: ", ")) {
                            ForEach(midi.sources) { source in
                                MenuCheckChoice(title: source.name, checked: control.midiSources.contains(source.name)) {
                                    let next = control.midiSources.contains(source.name) ? control.midiSources.filter { $0 != source.name } : control.midiSources + [source.name]
                                    run("set_midi_settings", ["sources": next])
                                }
                            }
                        }.menuStyle(.borderlessButton).fixedSize()
                    }
                    SettingRow(title: "MIDI output", detail: "Where Send MIDI steps go.") {
                        Picker("", selection: Binding(get: { control.midiOutput }, set: { run("set_midi_settings", ["output": $0]) })) {
                            Text("First available").tag("")
                            ForEach(midi.destinations) { Text($0.name).tag($0.name) }
                        }.frame(width: 220)
                    }
                    if let tempo = midi.tempo { SettingRow(title: "Tempo from MIDI clock") { Text("\(tempo.formatted()) BPM").monospacedDigit() } }
                }.deskCard()
            }
            }
            if parts.contains(.noteMap) {
                DeskSection(title: "MIDI note map", detail: "One note per function, with the velocity choosing which one. The numbers follow ProPresenter's published layout.") {
                VStack(alignment: .leading, spacing: 4) {
                    SettingRow(title: "Use the note map") { Toggle("", isOn: Binding(get: { control.noteMap.enabled }, set: { run("set_midi_note_map", ["enabled": $0]) })).labelsHidden() }
                    SettingRow(title: "Channel") { NumberField(value: Double(control.noteMap.channel), width: 44) { run("set_midi_note_map", ["channel": max(1, min(16, Int($0)))]) } }
                    SettingRow(title: "Starting note", detail: "100 is the published layout.") { NumberField(value: Double(control.noteMap.base), width: 50) { run("set_midi_note_map", ["base": max(0, min(127, Int($0)))]) } }
                    if control.noteMap.enabled {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 4) {
                            ForEach(MIDINoteMap.Function.allCases, id: \.self) { function in
                                HStack {
                                    Text(function.title).font(Desk.font(size: 11.5))
                                    Spacer()
                                    Text(control.noteMap.note(function).map(MIDINoteMap.noteName) ?? "off").font(Desk.font(size: 11, weight: .semibold)).foregroundStyle(Desk.secondary)
                                    NumberField(value: Double(control.noteMap.note(function) ?? -1), width: 44) { run("set_midi_note_map", ["notes": [function.rawValue: Int($0)]]) }
                                }
                            }
                        }
                        Button("Reset to the published layout") { run("set_midi_note_map", ["reset_notes": true]) }.buttonStyle(DeskControl())
                    }
                }.deskCard()
            }
            }
            if parts.contains(.network) {
                DeskSection(title: "Network", detail: "Text commands, OSC, HTTP and RossTalk, used by Companion, Stream Deck and switchers") {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(control.network.ports, id: \.name) { port in
                        SettingRow(title: portTitle(port.name), detail: network.status[serviceName(port.name)]) {
                            HStack {
                                NumberField(value: Double(port.port), width: 64) { run("set_network_control", [port.name: ["port": Int($0)]]) }
                                Toggle("", isOn: Binding(get: { port.enabled }, set: { run("set_network_control", [port.name: ["enabled": $0]]) })).labelsHidden()
                            }
                        }
                    }
                    DeskRule()
                    SettingRow(title: "Accept control from other computers", detail: "Off, only this Mac can connect. This Mac's addresses: " + NetworkControl.localAddresses().joined(separator: ", ")) {
                        Toggle("", isOn: Binding(get: { control.network.allowOtherComputers }, set: { run("set_network_control", ["allow_other_computers": $0]) })).labelsHidden()
                    }
                    if control.network.allowOtherComputers {
                        SettingRow(title: "Only these addresses", detail: "Separate with commas. Empty allows any computer on the network.") {
                            CommitField(prompt: "192.168.1.20", value: control.network.allowedAddresses.joined(separator: ", "), width: 260) { text in
                                run("set_network_control", ["allowed_addresses": text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }])
                            }
                        }
                    }
                    SettingRow(title: "Try a command", detail: testResult.isEmpty ? TextCommands.help : testResult) {
                        HStack {
                            CommitField(prompt: "next", value: testCommand, width: 160) { run("set_page_fields", ["page": "control", "values": ["test_command": $0]]) }
                            Button("Run") { Task { do { report("Done: " + ((try await store.performAsync("run_text_command", ["text": testCommand]))["result"] as? String ?? "")) } catch { report(error.localizedDescription) } } }
                                .buttonStyle(DeskControl())
                        }
                    }
                }.deskCard()
            }
            }
            if parts.contains(.mappings) {
                DeskSection(title: "Mappings", detail: "Turn a MIDI message, OSC address, text line or RossTalk signal into steps") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(control.mappings) { mapping in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Toggle("", isOn: Binding(get: { mapping.enabled }, set: { run("update_control_mapping", ["mapping_id": mapping.id, "enabled": $0]) })).labelsHidden()
                                CommitField(prompt: "Name", value: mapping.name, width: 180) { run("update_control_mapping", ["mapping_id": mapping.id, "name": $0]) }
                                Text(mapping.trigger.title).font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary)
                                Spacer()
                                Button("Learn") { learn(mapping.id) }.buttonStyle(DeskControl()).disabled(learning)
                                Button { run("delete_control_mapping", ["mapping_id": mapping.id]) } label: { Image(systemName: "trash") }.buttonStyle(DeskIconButton(tint: Desk.live)).deskIcon("Delete mapping")
                            }
                            StepListEditor(store: store, list: "mapping:" + mapping.id, steps: mapping.actions) { run("update_control_mapping", ["mapping_id": mapping.id, "actions": stepRecords($0)]) }
                        }.padding(10).background(.white.opacity(0.04), in: Desk.rounded(10))
                    }
                    HStack {
                        Button { learn(nil) } label: { Label(learning ? "Press a button on the controller…" : "Learn a new mapping", systemImage: "dot.radiowaves.left.and.right") }
                            .buttonStyle(DeskControl(primary: true)).disabled(learning)
                        Spacer()
                    }
                    if !inbox.recent.isEmpty {
                        SectionCaption(label: "Recent messages")
                        ForEach(inbox.recent.prefix(5)) { message in
                            Text("\(message.trigger.title) from \(message.source)" + (message.handled.map { " → " + $0 } ?? ""))
                                .font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
                        }
                    }
                }.deskCard()
            }
            }
            if parts.contains(.lightkey) {
                DeskSection(title: "Lightkey", detail: "Lighting cues sent from slides and macros") {
                VStack(alignment: .leading, spacing: 4) {
                    SettingRow(title: "Lightkey's address", detail: "Turn on OSC in Lightkey. It listens on UDP port 21600.") {
                        HStack {
                            CommitField(prompt: "127.0.0.1", value: control.lightkeyHost, width: 140) { run("set_lightkey", ["host": $0]) }
                            NumberField(value: Double(control.lightkeyPort), width: 64) { run("set_lightkey", ["port": Int($0)]) }
                        }
                    }
                }.deskCard()
            }
            }
            if parts.contains(.propresenter) {
                DeskSection(title: "ProPresenter", detail: "Follow its live slide for a stream or stage display, or bring a church over from it") {
                VStack(alignment: .leading, spacing: 4) {
                    let link = store.showSetup.proPresenter
                    SettingRow(title: "Address and port", detail: "Turn on Network in ProPresenter's settings to see its port.") {
                        HStack {
                            CommitField(prompt: "127.0.0.1", value: link.host, width: 140) { run("set_propresenter_link", ["host": $0]) }
                            NumberField(value: Double(link.port), width: 64) { run("set_propresenter_link", ["port": Int($0)]) }
                            Button("Test") { Task { do { let result = try await store.performAsync("test_propresenter_connection"); report("ProPresenter answered: " + (result["version"] as? String ?? "")) } catch { report(error.localizedDescription) } } }.buttonStyle(DeskControl())
                        }
                    }
                    SettingRow(title: "Follow ProPresenter's live slide", detail: proPresenter.connected ? "Following: " + (proPresenter.presentation ?? "nothing live") : proPresenter.issue) {
                        Toggle("", isOn: Binding(get: { link.followEnabled }, set: { run("set_propresenter_link", ["follow_enabled": $0]) })).labelsHidden()
                    }
                    SettingRow(title: "On these displays", detail: "None checked uses every display following the service.") {
                        Menu(link.outputIDs.isEmpty ? "Following displays" : store.ownOutputs.filter { link.outputIDs.contains($0.id) }.map(\.name).joined(separator: ", ")) {
                            ForEach(store.ownOutputs) { output in
                                MenuCheckChoice(title: output.name, checked: link.outputIDs.contains(output.id)) {
                                    run("set_propresenter_link", ["output_ids": link.outputIDs.contains(output.id) ? link.outputIDs.filter { $0 != output.id } : link.outputIDs + [output.id]])
                                }
                            }
                        }.menuStyle(.borderlessButton).fixedSize()
                    }
                    SettingRow(title: "Bring a church over", detail: "Playlists become services with their songs and groups; timers and messages are recreated. ProPresenter is only read.") {
                        Button("Import from ProPresenter") { Task { do { let r = try await store.performAsync("import_from_propresenter"); report("Brought over \(r["services"] ?? 0) services and \(r["presentations"] ?? 0) presentations.") } catch { report(error.localizedDescription) } } }
                            .buttonStyle(DeskControl())
                    }
                }.deskCard()
            }
            }
        }
    }

    private func portTitle(_ name: String) -> String {
        ["tcp": "TCP text commands", "udp": "UDP text commands", "osc": "OSC", "http": "HTTP", "rosstalk": "RossTalk", "presentation_api": "ProPresenter-compatible API"][name] ?? name
    }
    private func serviceName(_ name: String) -> String {
        ["tcp": "TCP", "udp": "UDP", "osc": "OSC", "http": "HTTP", "rosstalk": "RossTalk", "presentation_api": "Presentation API"][name] ?? name
    }

    private func learn(_ mappingID: String?) {
        var args: JSONRecord = ["seconds": 15]
        args["mapping_id"] = mappingID
        Task {
            do { _ = try await store.performAsync("learn_control_mapping", args) } catch { report(error.localizedDescription) }
        }
    }

    private func report(_ text: String) { ScreenChoices.shared.report("control", text) }
}

/// Sync: slides that keep in step with a playback app, MIDI section markers, the guide track and the singer.
struct BandDesk: View {
    @ObservedObject var store: StudioStore
    #if os(macOS)
    @ObservedObject private var permissions = Permissions.shared
    #endif
    @ObservedObject private var band = BandFollowing.shared
    let run: DeskRun
    let done: () -> Void
    @ObservedObject private var choices = ScreenChoices.shared
    private var message: String { choices.notice("band") }

    private var setup: BandSyncSetup { store.showSetup.band }
    private var inputs: [AudioDevices.Device] { AudioDevices.all().filter { $0.inputChannels > 0 } }

    var body: some View {
        ShowPage(title: "Sync", symbol: "music.quarternote.3", detail: "Slides that keep in step with the music, the guide track and the singer, with nobody pressing Next", done: done) {
            DeskSection(title: "Now", detail: band.lastCall.map { "Last section call: " + $0 }) {
                VStack(alignment: .leading, spacing: 4) {
                    SettingRow(title: "Playback app", detail: band.song.map { "Playing " + $0 + (band.playhead.map { " at " + TimerClock.text($0, format: .automatic) } ?? "") } ?? "Nothing received yet.") { EmptyView() }
                    if !band.heard.isEmpty { SettingRow(title: "Heard", detail: band.heard.suffix(12).joined(separator: " ")) { EmptyView() } }
                    HStack {
                        ForEach(["Verse 1", "Chorus", "Bridge"], id: \.self) { section in
                            Button("Go to " + section) { run("call_section", ["section": section]) }.buttonStyle(DeskControl())
                        }
                    }
                }.deskCard()
            }
            DeskSection(title: "Playback app", detail: "Apps send the song, playhead and sections to Screens (Screens Sync, advertised on the network)") {
                VStack(alignment: .leading, spacing: 4) {
                    SettingRow(title: "Listen for a playback app", detail: "Port \(setup.playbackPort)") { Toggle("", isOn: bind(\.playbackEnabled, "playback_enabled")).labelsHidden() }
                    SettingRow(title: "Move slides along a timed song") { Toggle("", isOn: bind(\.followTiming, "follow_timing")).labelsHidden() }
                }.deskCard()
            }
            DeskSection(title: "MIDI section markers", detail: "MultiTracks Playback, Prime and Ableton can send a note or program change at each section") {
                VStack(alignment: .leading, spacing: 4) {
                    SettingRow(title: "Go to sections from MIDI") { Toggle("", isOn: bind(\.midiSectionsEnabled, "midi_sections_enabled")).labelsHidden() }
                    SettingRow(title: "Channel") { NumberField(value: Double(setup.midiSectionsChannel), width: 44) { run("set_band_sync", ["midi_sections_channel": max(1, min(16, Int($0)))]) } }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 4) {
                        ForEach(setup.midiSections.keys.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }, id: \.self) { key in
                            HStack { Text(key).font(Desk.font(size: 11, weight: .semibold)).frame(width: 24, alignment: .trailing)
                                CommitField(prompt: "Section", value: setup.midiSections[key] ?? "", width: 120) { run("set_midi_section_map", ["map": [key: $0]]) } }
                        }
                    }
                }.deskCard()
            }
            DeskSection(title: "Guide track", detail: "Screens hears the spoken calls (\u{201C}Chorus, two, three, four\u{201D}) on the Mac, and goes to that section") {
                listener(enabled: \.guideEnabled, enabledKey: "guide_enabled", device: setup.guideDeviceUID, deviceKey: "guide_device_uid", channel: setup.guideChannel, channelKey: "guide_channel")
            }
            DeskSection(title: "Follow the singer", detail: "Screens hears an isolated vocal mic and puts the next slide up as the last words of this one are sung") {
                VStack(alignment: .leading, spacing: 4) {
                    listener(enabled: \.vocalEnabled, enabledKey: "vocal_enabled", device: setup.vocalDeviceUID, deviceKey: "vocal_device_uid", channel: setup.vocalChannel, channelKey: "vocal_channel")
                    SettingRow(title: "Next slide this many words early") { NumberField(value: Double(setup.vocalLeadWords), width: 44) { run("set_band_sync", ["vocal_lead_words": max(1, min(6, Int($0)))]) } }.padding(.horizontal, 16)
                }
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

    private func listener(enabled: KeyPath<BandSyncSetup, Bool>, enabledKey: String, device: String, deviceKey: String, channel: Int, channelKey: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SettingRow(title: "Listen") { Toggle("", isOn: bind(enabled, enabledKey)).labelsHidden() }
            SettingRow(title: "Input") {
                Picker("", selection: Binding(get: { device }, set: { run("set_band_sync", [deviceKey: $0]) })) {
                    Text("Mac's default input").tag("")
                    ForEach(inputs) { Text("\($0.name) (\($0.inputChannels) ch)").tag($0.id) }
                }.frame(width: 240)
            }
            SettingRow(title: "Channel") { NumberField(value: Double(channel), width: 44) { run("set_band_sync", [channelKey: max(1, Int($0))]) } }
            #if os(macOS)
            ForEach([SystemPermission.microphone, .speechRecognition].filter { permissions.status($0) != .authorized }) { permission in
                SettingRow(title: permission.title, detail: permission == .microphone ? "macOS calls every sound input a microphone." : "Runs on this Mac.") {
                    Button(permissions.status(permission) == .notDetermined ? "Allow…" : "Open Privacy Settings") { run("request_permission", ["kind": permission.rawValue]) }
                        .buttonStyle(DeskControl()).disabled(permissions.asking != nil)
                }
            }
            #endif
        }.deskCard()
    }

    /// Runs a job on a recording and says on the page how it went, for the file chooser.
    static func work(_ name: String, _ args: JSONRecord, in store: StudioStore) async throws {
        let choices = ScreenChoices.shared
        choices.report("band", "Listening to the recording…")
        do {
            let result = try await store.performAsync(name, args)
            choices.report("band", name == "time_song_from_audio" ? "Timed \(result["timed"] ?? 0) slides." : "Made \(result["slides"] ?? 0) slides. Read the words through.")
        } catch {
            choices.report("band", error.localizedDescription)
            throw error
        }
    }
}
