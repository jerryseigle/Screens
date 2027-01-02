import AVFoundation
import CoreVideo
import Foundation

/// Checks for the show features: timers, macros and slide actions, messages, overlays, the logo, songs and
/// chords, builds, stage layouts and output settings, control mappings, media, music, band timing, the library
/// and the Changes list. Each goes through the same commands the native controls and the chatbot use.
@main
@MainActor
struct ShowFeatureChecks {
    static func main() async throws {
        try await checkBatchUndo()
        try checkStageMessageAndLowerThirds()
        try checkTimers()
        try checkMacrosAndActions()
        try checkMessagesOverlaysAndLogo()
        try checkSongs()
        try checkChords()
        try checkOutputsAndStage()
        try checkControl()
        try checkVideoSound()
        try checkMediaMusicAndBand()
        try checkLibraryAndChanges()
        try checkImports()
        try checkLinkedVideos()
        print("Show feature checks passed.")
    }

    static func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw StudioError(message) }
    }

    static func checkTimers() throws {
        let store = StudioStore(storageURL: nil)
        let id = try store.perform("create_timer", ["name": "Walk in", "kind": "countdown", "duration_seconds": 300])["timer_id"] as! String
        var timer = (try store.perform("get_timer", ["timer_id": id]))["timer"] as! JSONRecord
        try expect(timer["display"] as? String == "5:00" && timer["running"] as? Bool == false, "A new countdown reads its full length.")
        try store.perform("start_timer", ["timer_id": id])
        try store.perform("adjust_timer", ["timer_id": id, "seconds": 60])
        timer = (try store.perform("get_timer", ["timer_id": id]))["timer"] as! JSONRecord
        try expect(timer["running"] as? Bool == true && (timer["value_seconds"] as! Double) > 359, "Adding a minute lengthens a running countdown.")
        try store.perform("stop_timer", ["timer_id": id])
        try store.perform("reset_timer", ["timer_id": id])
        try expect(store.showLive.timers[id] == nil, "Reset clears the run.")
        try store.perform("set_service_times", ["service_times": [["name": "Sunday", "weekday": 1, "time": "10:30"]], "grace_minutes": 10])
        let next = try store.perform("list_service_times")
        try expect(next["next_service"] as? String == "Sunday", "The next service is found.")
        try expect(TimerClock.text(-15, format: .automatic) == "−0:15" && TimerClock.text(3725, format: .automatic) == "1:02:05", "Timers read as m:ss with hours and a minus past zero.")
        try expect((try? store.perform("create_timer", ["name": "Bad", "kind": "countdown_to_time", "target_time": "25:99"])) == nil, "An impossible time is refused.")
        try expect(LiveTokens.resolve("Starts in {timer:Walk in}", setup: store.showSetup, live: store.showLive) == "Starts in 5:00", "Timer tokens fill in.")
        try store.perform("undo")
        try store.perform("undo")
        try expect(store.showSetup.timers.isEmpty && store.showSetup.serviceTimes.isEmpty, "Undo takes back show settings one step at a time.")
    }

    static func checkMacrosAndActions() throws {
        let store = StudioStore(storageURL: nil)
        let macro = try store.perform("create_macro", ["name": "Worship", "is_moment": true, "key": 1, "actions": [
            ["command": "step_service_playback", "arguments": ["action": "next_slide"]], ["command": "wait", "arguments": ["seconds": 1]]
        ]])["macro_id"] as! String
        try expect(store.showSetup.macros.first?.actions.count == 2 && store.showSetup.macros.first?.isMoment == true, "A macro keeps its steps and moment setting.")
        try expect((try? store.perform("create_macro", ["name": "Bad", "actions": [["command": "wait", "arguments": ["seconds": 9999]]]])) == nil, "A wait longer than an hour is refused.")
        try expect((try? store.perform("create_macro", ["name": "Loop", "actions": [["command": "run_commands"]]])) == nil, "Steps cannot start a batch.")
        let copy = try store.perform("duplicate_macro", ["macro_id": macro])["macro_id"] as! String
        try expect(store.showSetup.macros.count == 2 && store.showSetup.macros.last?.id == copy && store.showSetup.macros.last?.key == nil, "A copy has no key.")
        try store.perform("set_macro_groups", ["groups": [["name": "Sunday", "item_ids": [macro, "missing"]]]])
        try expect(store.showSetup.macroGroups.first?.itemIDs == [macro], "Groups keep only macros that exist.")
        try store.perform("set_slide_actions", ["slide_id": "amazing-grace-1", "actions": [["command": "start_timer", "arguments": ["timer_id": "x"]]]])
        let actions = try store.perform("get_slide_actions", ["slide_id": "amazing-grace-1"])["actions"] as! [JSONRecord]
        try expect(actions.first?["command"] as? String == "start_timer", "A slide keeps its actions.")
        try store.perform("delete_macro", ["macro_id": macro])
        try expect(store.showSetup.macroGroups.first?.itemIDs.isEmpty == true, "Deleting a macro takes it out of its groups.")
    }

    static func checkMessagesOverlaysAndLogo() throws {
        let store = StudioStore(storageURL: nil)
        let message = try store.perform("create_message", ["name": "Parent", "template": "{Name}, please come to {Room=Room 4}", "position": "banner"])["message_id"] as! String
        let template = store.showSetup.messages[0]
        try expect(template.fields.map(\.name) == ["Name", "Room"] && template.fields[1].start == "Room 4", "Blanks and their starting words are found.")
        let shown = try store.perform("show_message", ["message_id": message, "values": ["Name": "Ava"]])
        try expect(shown["text"] as? String == "Ava, please come to Room 4", "Blanks fill in.")
        try expect(store.outputs.allSatisfy { $0.channels?.messageStyle?.position == .banner }, "Following displays show the styled message.")
        try store.perform("hide_message")
        try expect(store.outputs.allSatisfy { $0.channels?.message == nil }, "Hide takes the message down everywhere.")
        let overlay = try store.perform("create_overlay", ["name": "Series", "style": "corner", "text": "Hope", "auto_clear_seconds": 10, "exclusive": true])
        let overlayID = overlay["overlay_id"] as! String
        try expect(store.presentationThemes(in: ShowGalleries.overlays.id).count == 1, "A new overlay gets a design in the Overlays gallery.")
        try store.perform("toggle_overlay", ["overlay_id": overlayID])
        try expect(store.outputs.allSatisfy { $0.channels?.overlays?.first?.overlayID == overlayID && $0.isActive(.overlay) }, "Toggle shows the overlay.")
        try store.perform("clear_output_channel", ["output_id": "main", "channel": "overlay"])
        try expect(store.outputs.first { $0.id == "main" }?.channels?.overlays == nil, "Clearing the layer takes saved overlays down.")
        try store.perform("import_media", ["name": "Logo", "mime_type": "image/png", "data": png().base64EncodedString()])
        try store.perform("set_logo", ["media_id": store.service.media.last!.id])
        try store.perform("take_service_slide", ["slide_id": "amazing-grace-2"])
        try store.perform("clear_to_logo")
        try expect(store.outputs.allSatisfy { $0.live == nil && $0.visibleMedia?.backgroundMedia?.name == "Logo" }, "Clear to logo leaves only the logo.")
        try store.perform("show_stage_message", ["text": "Wrap up", "output_id": "stage", "flash": true])
        try expect(store.outputs.first { $0.id == "stage" }?.channels?.stageFlash == true, "Stage messages can flash.")
        try store.perform("clear_service_layers", ["channels": LiveChannel.allCases.map(\.rawValue)])
        try expect(store.outputs.allSatisfy { !$0.hasContent }, "Clearing every layer clears the displays.")
    }

    static func checkSongs() throws {
        let store = StudioStore(storageURL: nil)
        let sections = try store.perform("group_song_by_labels", ["item_id": "amazing-grace"])["sections"] as! [JSONRecord]
        try expect(sections.map { $0["name"] as! String } == ["Title", "Verse 1", "Verse 2", "Verse 3", "Verse 4"], "Sections come from the slide labels.")
        let id = try store.perform("save_arrangement", ["item_id": "amazing-grace", "name": "Short", "sections": ["Title", "Verse 1", "Verse 4", "Verse 1"], "choose": true])["arrangement_id"] as! String
        let item = store.service.items.first { $0.id == "amazing-grace" }!
        try expect(item.arrangementID == id && item.playOrder.count == 7 && item.playOrder.last?.occurrence == 2, "An arrangement repeats sections in play order.")
        try store.perform("take_service_slide", ["slide_id": "amazing-grace-1"])
        try store.perform("go_to_section", ["section": "Verse 4"])
        try expect(store.servicePlaybackSlideID == "amazing-grace-8", "Go to section jumps to its first slide.")
        try store.perform("step_service_playback", ["action": "next_slide"])
        try store.perform("step_service_playback", ["action": "next_slide"])
        try expect(store.servicePlaybackSlideID == "amazing-grace-2" && store.session.servicePlayback?.occurrence == 2, "Next follows the arrangement into a repeat.")
        // A section the arrangement leaves out can still be called, and Next carries on as written from there.
        try store.perform("go_to_section", ["section": "Verse 3"])
        let called = store.servicePlaybackSlideID ?? ""
        let verse3 = sections.first { $0["name"] as? String == "Verse 3" }?["id"] as? String
        try expect(item.slides.first { $0.id == called }?.groupID == verse3, "Go to section reaches a section the arrangement leaves out.")
        let written = item.slides.map(\.id)
        try store.perform("step_service_playback", ["action": "next_slide"])
        try expect(store.servicePlaybackSlideID == written[written.firstIndex(of: called)! + 1], "Next carries on as written after a called section.")
        try store.perform("build_slide_points", ["slide_id": "vision-1"])
        try store.perform("take_service_slide", ["slide_id": "vision-1"])
        try expect(store.outputs.first { $0.id == "main" }?.live?.slide.objects.isEmpty == true, "Builds hide their objects until Next.")
        try store.perform("step_service_playback", ["action": "next_slide"])
        try expect(store.servicePlaybackSlideID == "vision-1" && store.outputs.first { $0.id == "main" }?.live?.slide.objects.count == 1, "Next shows the first build before moving on.")
        try store.perform("format_text", ["object_id": "vision-2-text", "find": "light", "occurrence": 0, "bold": true, "color": "#FFD60A"])
        let object = store.service.items.first { $0.id == "vision" }!.slides[1].objects[0]
        try expect(object.spans?.count == 1 && object.spans?.first?.bold == true && object.spans?.first?.length == 5, "Words are formatted where they are found.")
        try expect(TextSpan.adjust([TextSpan(start: 6, length: 5)], from: "Hello world", to: "Hello big world").first?.start == 10, "Formatting follows inserted words.")
        // Formatting by position, as the editor's selected words do: styles combine, and taking one off leaves the rest.
        let words = object.text.count
        try store.perform("format_text", ["object_id": "vision-2-text", "start": 0, "length": 4, "italic": true])
        try store.perform("format_text", ["object_id": "vision-2-text", "start": 0, "length": 4, "bold": true, "color": "#30D158"])
        var formatted = store.service.items.first { $0.id == "vision" }!.slides[1].objects[0].spans ?? []
        let opening = TextSpan.look(of: formatted, start: 0, length: 4, count: words)
        try expect(opening.count == 1 && opening[0].bold == true && opening[0].italic == true && opening[0].color == "#30D158", "Bold, italic and a color combine on the same words.")
        try store.perform("format_text", ["object_id": "vision-2-text", "start": 0, "length": 4, "color": ""])
        formatted = store.service.items.first { $0.id == "vision" }!.slides[1].objects[0].spans ?? []
        try expect(TextSpan.look(of: formatted, start: 0, length: 4, count: words).first?.color == nil && TextSpan.look(of: formatted, start: 0, length: 4, count: words).first?.bold == true, "Removing a color keeps the other formatting.")
        try store.perform("format_text", ["object_id": "vision-2-text", "start": 0, "length": 4, "bold": true])
        try expect((store.service.items.first { $0.id == "vision" }!.slides[1].objects[0].spans ?? []).count == formatted.count, "Formatting the same words again does not pile up.")
        try store.perform("clear_text_formatting", ["object_id": "vision-2-text", "start": 0, "length": 2])
        let cleared = store.service.items.first { $0.id == "vision" }!.slides[1].objects[0].spans ?? []
        try expect(TextSpan.look(of: cleared, start: 0, length: 2, count: words).allSatisfy(\.isEmpty) && TextSpan.look(of: cleared, start: 2, length: 2, count: words).first?.italic == true, "Clearing part of the words leaves the rest formatted.")
        let placeholder = try store.perform("add_placeholder", ["title": "Sermon", "kind": "message"])["item_id"] as! String
        try expect(store.service.items.first { $0.id == placeholder }?.placeholder == true, "A placeholder holds a place.")
    }

    static func checkChords() throws {
        try expect(Chords.transpose("G/B", by: 2, toKey: "A") == "A/C#", "Chords move with their bass notes.")
        try expect(Chords.transpose("Bbmaj7", by: 2, toKey: "C") == "Cmaj7", "Qualities stay with the chord.")
        try expect(Chords.nashville("Em7", key: "G") == "6m7" && Chords.nashville("D/F#", key: "G") == "5/7", "Nashville numbers follow the key.")
        try expect(Chords.chart("[G]Amazing [C]grace") == "G       C\nAmazing grace", "Charts put chords above their syllables.")
        try expect(Chords.chart("[G]Amazing [C]grace", semitones: 2, key: "A", nashvilleKey: "A") == "1       4\nAmazing grace", "Nashville numbers count from the key the band plays in.")
        let song = SongTextImport.chordPro("{title: Grace}\n{key: G}\n{c: Verse 1}\n[G]Amazing [C]grace\nHow [G]sweet the sound\n\n{soc}\n[D]Chorus line\n{eoc}", title: "Untitled")
        try expect(song.title == "Grace" && song.key == "G" && song.sections.map(\.name) == ["Verse 1", "Chorus"] && song.slides[0].text == "Amazing grace\nHow sweet the sound", "ChordPro reads titles, keys, sections and words.")
        let store = StudioStore(storageURL: nil)
        try store.perform("set_slide_chords", ["slide_id": "vision-1", "chords": "[D]Be Thou my [G]vision"])
        try store.perform("set_song_key", ["item_id": "vision", "key": "E", "chart_key": "D"])
        let chart = try store.perform("get_song_chart", ["item_id": "vision"])
        try expect((chart["slides"] as! [JSONRecord])[0]["chart"] as! String == "E" + String(repeating: " ", count: 10) + "A\nBe Thou my vision", "Charts show in the band's key.")
        try store.perform("set_song_key", ["item_id": "vision", "key": "E", "transpose_chart": true])
        try expect(store.service.items.first { $0.id == "vision" }!.slides[0].chords == "[E]Be Thou my [A]vision", "The stored chart can be rewritten in a new key.")
    }

    static func checkOutputsAndStage() throws {
        let store = StudioStore(storageURL: nil)
        let layout = try store.perform("create_stage_layout", ["name": "Band", "design": "band"])["layout_id"] as! String
        try store.perform("set_output_stage_layout", ["output_id": "stage", "layout_id": layout])
        try expect(store.outputs.first { $0.id == "stage" }?.look?.stageLayoutID == layout, "A display shows a stage layout.")
        try expect((try? store.perform("delete_presentation_theme", ["theme_id": layout])) == nil, "A stage layout in use cannot be deleted.")
        try store.perform("set_screen_shape", ["output_id": "main", "region": [0, 0, 0.55, 1], "blend_right": 0.1, "corner_radius": 20])
        try expect(store.showSetup.outputSettings["main"]?.shape.regionWidth == 0.55, "Screen shape is saved per display.")
        try expect((try? store.perform("set_screen_shape", ["output_id": "main", "region": [0.8, 0, 0.5, 1]])) == nil, "A region outside the picture is refused.")
        try store.perform("set_output_transitions", ["output_id": "main", "slide": ["kind": "cut", "duration": 0]])
        try store.perform("take_service_slide", ["slide_id": "amazing-grace-2"])
        try expect(store.outputs.first { $0.id == "main" }?.live?.transitionOverrides?.slide?.kind == .cut, "A display's own transition wins.")
        let canvas = try store.perform("create_canvas", ["name": "Wall", "output_ids": ["main", "stage"]])["canvas_id"] as! String
        try expect(store.showSetup.canvases.first?.slices.map(\.width) == [1920, 1920] && store.showSetup.outputSettings["stage"]?.canvasID == canvas, "Canvases split side by side.")
        try store.perform("set_test_pattern", ["output_id": "main", "pattern": "grid"])
        try store.perform("clear_output", ["output_id": "main"])
        try expect(store.showLive.testPatterns["main"] == nil, "Clear All takes the test pattern down.")
        try store.perform("set_ndi_output", ["output_id": "main", "enabled": true, "alpha": true])
        try expect(store.showSetup.outputSettings["main"]?.ndi.name == "Main Auditorium", "NDI names default to the display's name.")
        try expect((try? store.perform("set_sdi_output", ["output_id": "main", "enabled": true, "keying": "fill_and_key", "device": 1, "key_device": 1])) == nil, "Fill and key need two outputs.")
        try store.perform("set_output_look", ["output_id": "stage", "words_only_for_songs": true])
        try expect(store.outputs.first { $0.id == "stage" }?.visibleMedia == nil, "Words only leaves out media during songs.")
        let third = try store.perform("create_lower_third", ["name": "Stream", "style": "card"])["layout_id"] as! String
        try expect(store.presentationThemes(in: ShowGalleries.lowerThirds.id).first?.id == third, "Lower thirds live in their gallery.")
    }

    static func checkControl() throws {
        let store = StudioStore(storageURL: nil)
        try expect(MIDINoteMap().note(.clearAll) == 100 && MIDINoteMap().note(.triggerMacro) == 127, "The note map follows the published layout.")
        try store.perform("set_midi_note_map", ["enabled": true, "notes": ["clear_all": -1]])
        try expect(store.showSetup.control.noteMap.note(.clearAll) == nil, "-1 turns a note off.")
        let mapping = try store.perform("create_control_mapping", ["name": "Next", "trigger": ["kind": "midi_cc", "number": 20, "channel": 1], "actions": [["command": "step_service_playback", "arguments": ["action": "next_slide"]]]])["mapping_id"] as! String
        let trigger = store.showSetup.control.mappings.first { $0.id == mapping }!.trigger
        try expect(trigger.matches(ControlTrigger(kind: .midiControl, channel: 1, number: 20, value: 127)) && !trigger.matches(ControlTrigger(kind: .midiControl, channel: 1, number: 20, value: 0)), "A controller mapping fires above zero only.")
        try expect((try? store.perform("set_network_control", ["tcp": ["enabled": true, "port": 9000], "udp": ["enabled": true, "port": 9000]])) == nil, "Two ports cannot share a number.")
        try store.perform("set_network_control", ["http": ["enabled": true, "port": 9100], "allow_other_computers": true, "allowed_addresses": ["192.168.1.5"]])
        try expect(store.showSetup.control.network.httpEnabled && store.showSetup.control.network.allowedAddresses == ["192.168.1.5"], "Network settings are saved.")
        try expect(OSC.parse(OSC.message("/look/Worship", arguments: [1, "x"])).first?.address == "/look/Worship", "OSC messages read back.")
        try store.perform("set_propresenter_link", ["host": "10.0.0.2", "port": 1025, "follow_enabled": false])
        try expect(store.showSetup.proPresenter.host == "10.0.0.2", "The ProPresenter address is saved.")
    }

    /// A video plays its sound by itself and keeps it off behind words, until someone chooses for that video.
    static func checkVideoSound() throws {
        let store = StudioStore(storageURL: nil)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try Data("not a real video".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        var movie = MediaAsset(id: "movie-test", name: "Testimony", mimeType: "video/mp4", data: Data())
        movie.path = file.path

        func settings(_ args: JSONRecord) throws -> MediaAdjustments {
            var next = movie.adjustments ?? MediaAdjustments()
            next.apply(CommandValues(raw: args))
            try next.validate()
            return next
        }
        try expect(MediaAdjustments().soundChoice == .automatic && MediaAdjustments().soundVolume == 1, "A video nobody has changed plays its sound by itself.")
        var saved = try JSONDecoder().decode(MediaAdjustments.self, from: JSONEncoder().encode(MediaAdjustments()))
        try expect(saved.soundChoice == .automatic, "A service saved before the choice existed is automatic.")
        saved.volume = 0.6
        try expect(saved.soundChoice == .on && saved.soundVolume == 0.6, "A volume saved before the choice existed means the sound was turned on.")
        movie.adjustments = try settings(["volume": -1])
        try expect(movie.adjustments?.soundChoice == .off && movie.adjustments?.playback.volume == nil, "A negative volume turns the sound off and keeps it off.")
        let reread = try JSONDecoder().decode(MediaAdjustments.self, from: JSONEncoder().encode(movie.adjustments!))
        try expect(reread.soundChoice == .off, "Off is saved.")
        movie.adjustments = try settings(["volume": 0.5])
        try expect(movie.adjustments?.soundChoice == .on && movie.adjustments?.soundVolume == 0.5, "Setting a volume turns a sound back on.")
        movie.adjustments = nil
        movie.adjustments = try settings(["volume": 0.5])
        try expect(movie.adjustments?.soundChoice == .automatic && movie.adjustments?.playback.volume == 0.5, "Turning a video down doesn't make it play behind words.")
        movie.adjustments = try settings(["volume": 1])
        try expect(movie.adjustments == MediaAdjustments(), "Back at full volume, nothing is left to save.")

        movie.adjustments = nil
        try expect(MediaAdjustments().endingChoice == .automatic && MediaAdjustments().playback.stopsByItself, "A video nobody has changed stops at its end by itself.")
        try expect(try settings(["ending": "loop"]).endingChoice == .loop && !settings(["ending": "loop"]).playback.stopsByItself, "A chosen loop always loops.")
        try expect(try settings(["ending": "hold"]).endingChoice == .hold && !settings(["ending": "hold"]).playback.loops, "Stop always stops.")
        try expect(try settings(["soft_loop": true]).endingChoice == .loop, "A soft loop loops.")
        movie.adjustments = try settings(["ending": "loop"])
        try expect(try settings(["ending": "automatic"]) == MediaAdjustments(), "Back to automatic, nothing is left to save.")
        let old = Data(String(decoding: try JSONEncoder().encode(MediaAdjustments()), as: UTF8.self).utf8)
        try expect(try JSONDecoder().decode(MediaAdjustments.self, from: old).endingChoice == .automatic, "The loop every older service saved isn't a choice.")
        movie.adjustments = nil

        func words(_ text: String, kind: ItemKind = .scripture) -> LiveCue {
            var cue = LiveCue(itemID: "i", itemTitle: "Item", slide: StudioSlide(label: "", theme: .ink, objects: [SlideObject(text: text)]), backgroundOnly: false)
            cue.itemKind = kind
            return cue
        }
        func playing(_ cue: LiveCue?) -> StudioOutput {
            var output = store.outputs[0]
            output.look = nil
            output.live = cue
            output.channels = OutputChannels(media: LiveCue(itemID: "m", itemTitle: "Movie", slide: StudioSlide(label: "", theme: .ink, objects: []), backgroundOnly: true, takeID: "take", backgroundMedia: movie))
            return output
        }
        var rule = VideoPlayRule()
        try expect(!rule.playsByItself("take") && !rule.playsByItself(nil), "A video that isn't on a display isn't heard.")
        rule.follow([playing(nil)])
        try expect(rule.playsByItself("take"), "A video by itself is heard.")
        rule.follow([playing(words("  "))])
        try expect(rule.playsByItself("take"), "A slide with no words leaves it on.")
        var titled = playing(nil)
        titled.channels?.message = "Parent of 42"
        rule.follow([titled])
        try expect(rule.playsByItself("take"), "A message to a parent doesn't silence a movie.")
        var stage = playing(words("Notes"))
        stage.look = OutputLook()
        stage.look?.stageLayoutID = "stage"
        rule.follow([playing(nil), stage])
        try expect(rule.playsByItself("take"), "Words on a stage screen don't count.")
        rule.follow([playing(nil), playing(words("The Lord is my shepherd"))])
        try expect(!rule.playsByItself("take"), "Words over it on any audience display turn it off, once for all of them.")
        rule.follow([playing(nil)])
        try expect(!rule.playsByItself("take"), "Clearing the words doesn't start the background's sound.")
        rule.follow([])
        try expect(!rule.playsByItself("take"), "It keeps its answer while it fades out.")
        var song = playing(nil)
        song.channels?.media?.takeID = "song"
        song.channels?.media?.itemKind = .song
        rule.follow([song])
        try expect(!rule.playsByItself("song"), "A song's own background is quiet on an instrumental slide.")
        let movieSlide = StudioSlide(label: "Movie", theme: .ink, objects: [])
        var movieItem = ServiceItem(title: "Movie", section: "", kind: .announcement, slides: [movieSlide])
        try expect(movieItem.movie(on: movieSlide, media: movie) != nil && movieItem.movie(on: words("Hi").slide, media: movie) == nil,
                   "Loop shows on a movie's slide, and not behind words.")
        movieItem.kind = .song
        try expect(movieItem.movie(on: movieSlide, media: movie) == nil, "A song's video always loops.")
        var logo = playing(nil)
        logo.channels?.media?.takeID = "logo"
        logo.channels?.media?.itemID = LiveCue.logoItemID
        rule.follow([logo])
        try expect(!rule.playsByItself("logo"), "A video logo stays up quietly.")
        var hidden = playing(words("Hidden"))
        hidden.channels?.media?.takeID = "hidden"
        hidden.look = OutputLook()
        hidden.look?.visibleLayers.remove(.slide)
        rule.follow([hidden])
        try expect(rule.playsByItself("hidden"), "Words a display leaves out don't count.")
    }

    static func checkMediaMusicAndBand() throws {
        let store = StudioStore(storageURL: nil)
        try store.perform("import_media", ["name": "Still", "mime_type": "image/png", "data": png().base64EncodedString()])
        let media = store.service.media.last!.id
        try store.perform("play_service_media", ["media_id": media])
        try store.perform("set_media_adjustments", ["media_id": media, "zoom": 1.5, "blur": 4, "ending": "clear"])
        try expect(store.outputs.allSatisfy { $0.visibleMedia?.backgroundMedia?.adjustments?.zoom == 1.5 }, "Adjustments reach what is live.")
        try expect((try? store.perform("set_media_adjustments", ["media_id": media, "trim_start": 5, "trim_end": 2])) == nil, "The out point must follow the in point.")
        try store.perform("register_music_tracks", ["tracks": [["name": "Song", "path": "/tmp/song.mp3", "duration": 180]]])
        let playlist = try store.perform("create_music_playlist", ["name": "Walk-in", "track_ids": store.showSetup.audio.tracks.map(\.id), "crossfade": 6])["playlist_id"] as! String
        try expect(store.showSetup.musicPlaylists.first { $0.id == playlist }?.trackIDs.count == 1, "Playlists keep their tracks.")
        let problems = try store.perform("check_media")["problems"] as! [JSONRecord]
        try expect(problems.contains { $0["kind"] as? String == "missing_music" }, "Missing music is found.")
        try store.perform("play_live_background", ["source_id": "ndi:STUDIO (Camera 1)"])
        try expect(store.outputs.allSatisfy { $0.visibleMedia?.liveSource?.kind == .ndi }, "A live source plays on the Media layer.")
        try store.perform("set_timeline_slide_cues", ["item_id": "amazing-grace", "cues": [["slide_id": "amazing-grace-2", "time": 12], ["slide_id": "amazing-grace-3", "time": 20]]])
        try store.perform("nudge_timeline_cues", ["item_id": "amazing-grace", "seconds": -2])
        try expect(store.service.items.first { $0.id == "amazing-grace" }?.timing?.cue(at: 15)?.slideID == "amazing-grace-2", "Timing finds the slide at a moment.")
        try store.perform("set_midi_section_map", ["map": ["40": "Tag"]])
        try expect(store.showSetup.band.midiSections["40"] == "Tag", "Section markers can be changed.")
    }

    static func checkLibraryAndChanges() throws {
        let store = StudioStore(storageURL: nil)
        try store.perform("create_timer", ["name": "One"])
        try store.perform("create_timer", ["name": "Two"])
        try expect(store.changeHistory.first?.summary == "Create timer: Two" && store.changeHistory.first?.source == "operator", "The Changes list names each edit and who made it.")
        try store.perform("set_backup_settings", ["keep": 10])
        try expect(store.showSetup.backups.keep == 10, "Backup settings are saved.")
        try store.perform("set_service_folders", ["folders": [["name": "Youth", "item_ids": [store.service.id]]]])
        try expect(store.showSetup.serviceFolders.first?.name == "Youth", "Service folders are saved.")
        let item: JSONRecord = ["id": "lib-song", "title": "Library song", "section": "Worship", "kind": "song", "slides": [["id": "lib-1", "label": "Verse", "theme": "ink", "objects": []]]]
        let saved = try store.perform("add_library_presentation", ["item": item])["presentation_id"] as! String
        try expect(store.savedPresentations.contains { $0.id == saved }, "Presentations can go straight into the library.")
        var changed = try StudioJSON.dictionary(store.service.items.first { $0.id == "vision" }!)
        changed["title"] = "Be Thou My Vision (new)"
        try store.perform("replace_presentation", ["item": changed])
        try expect(store.service.items.first { $0.id == "vision" }?.title == "Be Thou My Vision (new)", "A presentation can be replaced in place.")
    }

    static func checkImports() throws {
        let pro6 = """
        <RVPresentationDocument CCLISongTitle="Test Song" CCLIArtistCredits="Writer"><array rvXMLIvarName="groups">
        <RVSlideGrouping name="Verse 1" uuid="G1" color="0 0 1 1"><array rvXMLIvarName="slides"><RVDisplaySlide label="">
        <array rvXMLIvarName="displayElements"><RVTextElement><NSString rvXMLIvarName="PlainText">\(Data("Line one".utf8).base64EncodedString())</NSString></RVTextElement></array>
        </RVDisplaySlide></array></RVSlideGrouping></array>
        <array rvXMLIvarName="arrangements"><RVSongArrangement name="Main"><array rvXMLIvarName="groupIDs"><NSString>G1</NSString><NSString>G1</NSString></array></RVSongArrangement></array>
        </RVPresentationDocument>
        """
        let six = try SongFormats.proPresenter6(Data(pro6.utf8), title: "file")
        try expect(six.title == "Test Song" && six.slides.first?.text == "Line one" && six.arrangements.first?.sections == [0, 0] && six.sections.first?.color == "#0000FF", "ProPresenter 6 files read groups, words, colors and arrangements.")
        let lyrics = """
        <song><properties><titles><title>Open</title></titles><verseOrder>v1 c v1</verseOrder></properties>
        <lyrics><verse name="v1"><lines>First <chord name="G"/>line<br/>second line</lines></verse><verse name="c"><lines>Chorus</lines></verse></lyrics></song>
        """
        let open = try SongFormats.openLyrics(Data(lyrics.utf8), title: "file")
        try expect(open.title == "Open" && open.slides[0].text == "First line\nsecond line" && open.slides[0].chords == "First [G]line\nsecond line" && open.arrangements.first?.sections == [0, 1, 0], "OpenLyrics reads verses, chords and the verse order.")
        try expect(try FileFormats.snappy(Data([0x05, 0x10, 0x68, 0x65, 0x6C, 0x6C, 0x6F])) == Data("hello".utf8), "Snappy blocks decompress.")
    }

    /// A tiny valid PNG.
    static func png() -> Data {
        Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
    }

    /// Videos that play from their place on this Mac: linking, reuse, placing by path, a moved file, relinking and
    /// carrying a short one inside an exported service.
    static func checkLinkedVideos() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("screens-linked-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let movie = folder.appendingPathComponent("Loop.mp4")
        try writeMovie(to: movie)
        let store = StudioStore(storageURL: nil)
        let id = try store.perform("link_media", ["path": movie.path])["media_id"] as! String
        try expect(id.hasPrefix("file-") && (try store.perform("link_media", ["path": movie.path]))["media_id"] as? String == id, "The same video links once.")
        var listed = (try store.perform("list_media", ["query": "Loop"]))["media"] as! [JSONRecord]
        try expect(listed.first?["linked"] as? Bool == true && listed.first?["available"] as? Bool == true && (listed.first?["byte_count"] as? Int ?? 0) > 0, "A linked video is listed with its size.")
        let placed = try store.perform("place_media", ["target": "background", "slide_id": "welcome-1", "assets": [["path": movie.path]]])
        try expect((placed["media_ids"] as? [String]) == [id] && store.service.items[0].slides[0].backgroundMediaID == id, "Placing by path uses the linked video.")
        try expect((try? store.perform("link_media", ["path": folder.appendingPathComponent("missing.mp4").path])) == nil, "A missing file cannot be linked.")
        let exported = try store.perform("export_service")
        let media = ((exported["document"] as! JSONRecord)["media"] as! [JSONRecord]).first { $0["id"] as? String == id }
        try expect((media?["data"] as? String)?.isEmpty == false && media?["path"] == nil && store.service.portable().linked.isEmpty, "A short linked video travels inside an exported service.")
        let moved = folder.appendingPathComponent("Moved loop.mp4")
        try FileManager.default.moveItem(at: movie, to: moved)
        let problems = (try store.perform("check_media"))["problems"] as! [JSONRecord]
        try expect(problems.contains { $0["kind"] as? String == "missing_video" && $0["id"] as? String == id }, "A moved linked video is reported.")
        try store.perform("relink_media", ["media_id": id, "path": moved.path])
        listed = (try store.perform("list_media", ["query": "Loop"]))["media"] as! [JSONRecord]
        try expect(listed.first?["available"] as? Bool == true && listed.first?["path"] as? String == moved.path && store.service.items[0].slides[0].backgroundMediaID == id, "Relinking keeps the slides using it.")
        let copy = StudioStore(storageURL: nil)
        try copy.perform("import_service", ["document": exported["document"]!])
        try expect(copy.service.media.contains { $0.id == id && !$0.data.isEmpty && $0.path == nil }, "A carried video opens on another computer.")
    }

    /// A short H.264 movie, so the checks need no media files of their own.
    static func writeMovie(to url: URL) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<12 {
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.01) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard let buffer else { throw StudioError("No frame buffer.") }
            CVPixelBufferLockBaseAddress(buffer, [])
            memset(CVPixelBufferGetBaseAddress(buffer), Int32(frame * 20), CVPixelBufferGetDataSize(buffer))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 12))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else { throw StudioError("The check movie could not be written.") }
    }

    /// One undo takes back a whole batch, even when earlier edits have filled the Undo list.
    static func checkBatchUndo() async throws {
        let store = StudioStore(storageURL: nil)
        for number in 0..<70 { try store.perform("add_slide", ["item_id": "welcome", "label": "Fill \(number)"]) }
        let before = store.service.items.first { $0.id == "welcome" }!.slides.count
        _ = try await store.performBatch([("add_slide", ["item_id": "welcome", "label": "Batch 1"]), ("add_slide", ["item_id": "welcome", "label": "Batch 2"])], atomic: true)
        try store.perform("undo")
        try expect(store.service.items.first { $0.id == "welcome" }!.slides.count == before, "One undo takes back a whole batch when the Undo list is full.")
    }

    /// A stage message reaches the stage without a stage layout, and a lower third is used only for songs and Scripture.
    static func checkStageMessageAndLowerThirds() throws {
        let store = StudioStore(storageURL: nil)
        let stage = store.outputs.first { $0.name.localizedCaseInsensitiveContains("stage") }
        if let stage {
            let shown = (try store.perform("show_stage_message", ["text": "Wrap up"]))["output_ids"] as? [String] ?? []
            try expect(shown == [stage.id], "A stage message goes to the display named for the stage when none has a stage layout.")
        }
        let main = store.outputs[0].id
        let layout = try store.perform("create_lower_third", ["name": "Stream", "style": "bar", "output_id": main])["layout_id"] as! String
        let look = store.outputs[0].displayLook
        let overrides: [String: String] = look.themeOverrides
        let songsAndScripture: Bool = overrides == ["song": layout, "scripture": layout]
        let nothingElse: Bool = look.themeID == nil
        try expect(songsAndScripture && nothingElse && look.wordsOnlyForSongs, "A lower third is used for songs and Scripture only.")
    }
}
