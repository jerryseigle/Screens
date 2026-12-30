import AVFoundation
import Combine
import Foundation
import Network
import Speech

/// Director: slides that keep in step with the music without anyone pressing Next:
/// - a playback app sends its song, playhead and sections (the Screens Sync messages below);
/// - MIDI section markers from MultiTracks Playback, Prime or Ableton (handled in MIDIControl);
/// - the guide track's spoken calls ("Chorus, two, three, four"), heard with on-device speech recognition;
/// The singer's and speaker's voices are heard by Director.swift.
/// Nothing leaves the Mac.
///
/// Screens Sync: newline-delimited JSON over TCP on the playback port (advertised as _screens-sync._tcp):
///   {"type": "song", "title": "Way Maker"}             the song that is cued or playing
///   {"type": "playhead", "time": 42.5, "playing": true} seconds into the song, several times a second
///   {"type": "section", "name": "Chorus"}                the band has entered a section
///   {"type": "command", "text": "next"}                  any text command
@MainActor
final class BandFollowing: ObservableObject {
    static let shared = BandFollowing()

    @Published private(set) var song: String?
    @Published private(set) var playhead: Double?
    @Published private(set) var playing = false
    @Published private(set) var lastCall: String?
    @Published private(set) var heard: [String] = []
    @Published private(set) var listening: [String: String] = [:]
    private var playheadAt = Date()
    private weak var store: StudioStore?
    private var guide: SpeechListener?
    private var engineChanges: AnyCancellable?
    private var guideHandled = 0
    private var guideWait: Task<Void, Never>?

    static func upcomingEvents() -> [ShowAutomation.Upcoming] { shared.upcoming() }

    func register(in store: StudioStore) {
        self.store = store
        let status = CommandField.structure([
            CommandField("song", "string", "Song the playback app has cued.", required: false), CommandField("playhead", "number", "Seconds into it.", required: false),
            CommandField("playing", "boolean", "The playback app is playing."), CommandField("last_call", "string", "Last section call heard or received.", required: false),
            CommandField("listening", "object", "Each way of following and its state."), CommandField("heard", "array", "Recent words heard.", items: ["type": "string"])
        ])
        store.registerNativeTool(name: "get_band_status", description: "Read what the band-following inputs are doing: the playback app's song and playhead, the last section call, and recent words heard on the guide or vocal.",
                                 inputs: CommandField.structure([]), outputSchema: status, readOnly: true) { [self] _ in statusRecord() }
        store.registerNativeTool(name: "call_section", description: "Act on a section call as if the guide track or a MIDI marker said it, such as Chorus or Verse 2: the current song's slides go to that section.",
                                 inputs: CommandField.structure([CommandField("section", "string", "Section name.")]), outputSchema: status) { [self] args in
            sectionCall(args["section"] as? String ?? "", source: "operator")
            return statusRecord()
        }
        store.registerNativeAsyncTool(name: "time_song_from_audio", description: "Time a song's slides from its recording: Screens listens to the file on this Mac, finds where each slide's words are sung, and saves the times as the Slides track of its timeline (get_timeline), replacing the slide cues there. Works with an original recording or a vocal stem.",
                                      inputs: CommandField.structure([CommandField("item_id", "string", "Song to time."), CommandField("audio_path", "string", "Full path of the recording.")]),
                                      outputSchema: CommandField.structure([CommandField("timed", "integer", "Slides timed."), CommandField("untimed", "array", "Slides whose words were not heard.", items: ["type": "string"])])) { [weak store] args in
            guard let store else { throw StudioError("Open Screens first.") }
            let index = try store.session.itemIndex(args["item_id"] as? String ?? "")
            let item = store.service.items[index]
            let words = try await Transcriber.words(in: URL(fileURLWithPath: ((args["audio_path"] as? String ?? "") as NSString).expandingTildeInPath), language: store.showSetup.band.language, hints: item.slides.map(\.text))
            let (cues, missing) = Transcriber.align(item, words: words)
            guard !cues.isEmpty else { throw StudioError("None of the song's words were heard in that recording.") }
            try store.perform("set_timeline_slide_cues", ["item_id": item.id, "cues": cues.map(\.record), "source": "audio"])
            return ["timed": cues.count, "untimed": missing]
        }
        store.registerNativeAsyncTool(name: "make_slides_from_audio", description: "Make a song's slides from its audio: the words heard in a vocal stem or recording, broken into lines where the singer breathes, two lines a slide, already timed. The words are as heard, so read them through; the church's CCLI license still covers showing the song.",
                                      inputs: CommandField.structure([CommandField("audio_path", "string", "Full path of the recording or vocal stem."),
                                                                      CommandField("title", "string", "Song title."),
                                                                      CommandField("lines_per_slide", "integer", "Lines on each slide. Defaults to 2.", required: false, min: 1, max: 6)]),
                                      outputSchema: CommandField.structure([CommandField("item_id", "string", "New presentation."), CommandField("slides", "integer", "Slides made.")])) { [weak store] args in
            guard let store else { throw StudioError("Open Screens first.") }
            let url = URL(fileURLWithPath: ((args["audio_path"] as? String ?? "") as NSString).expandingTildeInPath)
            let words = try await Transcriber.words(in: url, language: store.showSetup.band.language, hints: [])
            let lines = Transcriber.lines(words)
            guard !lines.isEmpty else { throw StudioError("No singing was heard in that recording.") }
            let perSlide = (args["lines_per_slide"] as? NSNumber)?.intValue ?? 2
            var slides: [JSONRecord] = []
            var cues: [JSONRecord] = []
            for start in stride(from: 0, to: lines.count, by: perSlide) {
                let chunk = lines[start..<min(lines.count, start + perSlide)]
                let id = UUID().uuidString
                slides.append(["id": id, "label": "Slide \(slides.count + 1)", "theme": "ink", "triggersTheme": false,
                               "objects": [["id": UUID().uuidString, "text": chunk.map(\.text).joined(separator: "\n"), "x": 0.5, "y": 0.5, "z": 0, "color": "#FFFFFF",
                                            "font_size": 72, "animation": "none", "duration": 0.5]],
                               "stageNotes": "Heard from audio. Check the words."])
                cues.append(["slide_id": id, "time": chunk.first?.start ?? 0])
            }
            let title = args["title"] as? String ?? "New song"
            let item: JSONRecord = ["id": UUID().uuidString, "title": title, "section": store.service.items.last?.section ?? "Worship", "kind": "song", "slides": slides]
            try store.perform("add_presentation", ["item": item])
            try store.perform("set_timeline_slide_cues", ["item_id": item["id"] as! String, "cues": cues, "source": "audio"])
            return ["item_id": item["id"] as! String, "slides": slides.count]
        }
        store.registerNativeAsyncTool(name: "request_speech_access", description: "Ask macOS to allow on-device speech recognition, which the guide track, vocal following and timing from audio use. The operator decides in the macOS prompt, or in System Settings, which opens once they have said no.",
                                      inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("speech", "string", "authorized, denied, restricted or not_determined.")])) { _ in
            await Permissions.shared.request(.speechRecognition)
            return ["speech": Self.describe(SFSpeechRecognizer.authorizationStatus())]
        }
    }

    static func describe(_ status: SFSpeechRecognizerAuthorizationStatus) -> String {
        switch status {
        case .authorized: "authorized"
        case .denied: "denied"
        case .restricted: "restricted"
        default: "not_determined"
        }
    }

    func statusRecord() -> JSONRecord {
        var listening = listening
        listening["vocal"] = Director.shared.listening.sorted { $0.key < $1.key }.first?.value ?? "Off"
        let heard = heard.isEmpty ? Director.shared.heard.split(separator: " ").map(String.init) : Array(heard.suffix(20))
        var result: JSONRecord = ["playing": playing, "listening": listening, "heard": heard]
        result["song"] = song
        result["playhead"] = currentPlayhead
        result["last_call"] = lastCall
        return result
    }

    /// Seconds into the playback app's song right now, counting on between its reports while it plays.
    var currentPlayhead: Double? {
        guard let playhead else { return nil }
        return playing ? playhead + Date().timeIntervalSince(playheadAt) : playhead
    }

    /// Starts listening again after the operator allows the microphone or speech recognition.
    func listenAgain(_ band: BandSyncSetup) {
        guide?.stop(); guide = nil
        apply(band)
    }

    /// Starts and stops the guide listener to match the settings. Director opens the singer's and speaker's microphones.
    func apply(_ band: BandSyncSetup) {
        if engineChanges == nil {
            engineChanges = SpeechEngines.shared.changes.sink { [weak self] _ in if let self, let store = self.store { self.apply(store.showSetup.band) } }
        }
        let engine = band.guideEnabled ? SpeechEngines.shared.pickHere : nil
        let guideKey = engine.map { "\(band.guideDeviceUID)#\(band.guideChannel)#\(band.language)#\($0.kind)#\($0.state)" }
        if guideKey != guide?.key {
            guide?.stop()
            guide = guideKey.map { SpeechListener(key: $0, engine: engine!.kind, deviceUID: band.guideDeviceUID, channels: [band.guideChannel], language: band.language, hints: Self.sectionWords) { [weak self] in self?.heardGuide($0) } }
            guideHandled = 0
            if guide == nil { listening["guide"] = "Off" }
            guide?.start { [weak self] in self?.listening["guide"] = $0 }
        }
        listening["playback"] = band.playbackEnabled ? "Waiting on port \(band.playbackPort)" : "Off"
        listening["midi_sections"] = band.midiSectionsEnabled ? "Channel \(band.midiSectionsChannel)" : "Off"
    }

    // MARK: Section calls

    static let sectionWords = ["Intro", "Verse", "Verse one", "Verse two", "Verse three", "Verse four", "Pre-chorus", "Chorus", "Bridge", "Tag", "Vamp",
                               "Instrumental", "Interlude", "Outro", "Ending", "Turnaround", "Breakdown", "Refrain", "Last time", "Build"]

    /// Goes to a section of the current song: the song open for the operator or live on the displays.
    func sectionCall(_ name: String, source: String) {
        let section = name.trimmingCharacters(in: .whitespaces)
        guard !section.isEmpty, let store else { return }
        lastCall = section + " (" + source + ")"
        Task {
            do {
                _ = try await ThisMac.$only.withValue(true) { try await store.performAsync("go_to_section", ["section": section], source: source) }
                ShowAutomation.shared.log(source, "Section call: " + section, ok: true)
            } catch {
                ShowAutomation.shared.log(source, "Section call " + section + ": " + error.localizedDescription, ok: false)
            }
        }
    }

    /// The guide track's words. A section is called once, as soon as its number would have been said.
    private func heardGuide(_ new: SpeechHeard) {
        heard = Array(new.tail.suffix(40))
        if new.count < guideHandled { guideHandled = 0 }
        let first = new.count - new.tail.count, words = new.tail
        let numbers = ["one": "1", "two": "2", "to": "2", "too": "2", "three": "3", "four": "4", "five": "5", "1": "1", "2": "2", "3": "3", "4": "4", "5": "5"]
        let names = ["prechorus": "Pre-Chorus", "chorus": "Chorus", "verse": "Verse", "bridge": "Bridge", "tag": "Tag", "vamp": "Vamp", "instrumental": "Instrumental", "interlude": "Interlude",
                     "outro": "Outro", "ending": "Ending", "intro": "Intro", "turnaround": "Turnaround", "breakdown": "Breakdown", "refrain": "Refrain"]
        guideWait?.cancel()
        guard let index = words.indices.last(where: { names[words[$0]] != nil }), first + index >= guideHandled, var name = names[words[index]] else { return }
        if name == "Chorus", index > 0, words[index - 1] == "pre" { name = "Pre-Chorus" }
        let numbered = ["Verse", "Chorus", "Bridge"].contains(name)
        if numbered, index + 1 < words.count, let number = numbers[words[index + 1]] { name += " " + number }
        let call = { [weak self] in
            self?.guideHandled = first + index + 1
            self?.sectionCall(name, source: "guide")
        }
        guard numbered, index + 1 == words.count else { return call() }
        guideWait = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { call() }
        }
    }

    nonisolated static func normalized(_ text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
    }

    // MARK: Playback apps

    func serve(_ connection: NWConnection) {
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, complete, error in
            Task { @MainActor in
                var pending = buffer + (data ?? Data())
                guard pending.count < 262_144 else { connection.cancel(); return }
                while let end = pending.firstIndex(of: 10) {
                    let line = pending[pending.startIndex..<end]
                    pending = Data(pending[pending.index(after: end)...])
                    if let message = try? JSONSerialization.jsonObject(with: line) as? JSONRecord { self?.handle(message) }
                }
                if complete || error != nil { connection.cancel(); return }
                self?.receive(connection, buffer: pending)
            }
        }
    }

    private func handle(_ message: JSONRecord) {
        guard let store else { return }
        switch message["type"] as? String {
        case "song":
            let title = message["title"] as? String
            guard title != song else { return }
            song = title
            if let title, let item = store.service.items.first(where: { $0.title.localizedCaseInsensitiveCompare(title) == .orderedSame }) {
                _ = try? store.perform("select_item", ["item_id": item.id])
            }
        case "playhead":
            playhead = (message["time"] as? NSNumber)?.doubleValue
            playing = message["playing"] as? Bool ?? true
            playheadAt = Date()
            followTiming()
        case "section":
            if let name = message["name"] as? String { sectionCall(name, source: "playback") }
        case "command":
            if let text = message["text"] as? String { Task { _ = try? await ControlInbox.shared.handleText(text, source: "playback") } }
        default: break
        }
    }

    /// Puts up the slide whose time the playhead has reached, for songs with timing.
    private func followTiming() {
        guard let store, store.showSetup.band.followTiming, let time = currentPlayhead, let song,
              let item = store.service.items.first(where: { $0.title.localizedCaseInsensitiveCompare(song) == .orderedSame }),
              let cue = item.timing?.cue(at: time) else { return }
        let position = store.session.servicePlayback
        guard position?.slideID != cue.slideID || (position?.occurrence ?? 1) != cue.occurrence else { return }
        ThisMac.$only.withValue(true) { _ = try? store.perform("take_service_slide", ["slide_id": cue.slideID]) }
        store.updateLive { $0.servicePlayback?.occurrence = cue.occurrence }
    }

    private func upcoming() -> [ShowAutomation.Upcoming] {
        guard let store, playing, let time = currentPlayhead, let song,
              let item = store.service.items.first(where: { $0.title.localizedCaseInsensitiveCompare(song) == .orderedSame }),
              let next = item.timing?.cues.first(where: { $0.time > time + 0.05 }) else { return [] }
        let label = item.slides.first { $0.id == next.slideID }?.label ?? "next slide"
        return [ShowAutomation.Upcoming(id: "band-" + next.slideID + String(next.occurrence), date: Date().addingTimeInterval(next.time - time),
                                        title: label, detail: "Following " + song, symbol: "music.quarternote.3", certainty: .following)]
    }
}

/// Words heard in a recording, with their times, for timing songs and making slides from audio.
enum Transcriber {
    struct Word { let text: String; let start: Double; let end: Double }
    struct Line { let text: String; let start: Double }

    static func words(in url: URL, language: String, hints: [String]) async throws -> [Word] {
        guard FileManager.default.fileExists(atPath: url.path) else { throw StudioError("That recording is not on this Mac.") }
        let status = await withCheckedContinuation { continuation in SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) } }
        guard status == .authorized else { throw StudioError("Allow speech recognition for Screens in Settings › General › Permissions.") }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)), recognizer.supportsOnDeviceRecognition else { throw StudioError("This \(SystemWords.device) can't recognize \(language) by itself, and Screens never sends sound anywhere.") }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.contextualStrings = Array(hints.flatMap { $0.components(separatedBy: .newlines) }.prefix(100))
        return try await withCheckedThrowingContinuation { continuation in
            let once = Once()
            recognizer.recognitionTask(with: request) { result, error in
                if let error { once.run { continuation.resume(throwing: error) }; return }
                guard let result, result.isFinal else { return }
                let words = result.bestTranscription.segments.map { Word(text: $0.substring, start: $0.timestamp, end: $0.timestamp + $0.duration) }
                once.run { continuation.resume(returning: words) }
            }
        }
    }

    /// Lines broken where the singer pauses for breath.
    static func lines(_ words: [Word]) -> [Line] {
        var lines: [Line] = []
        var current: [Word] = []
        for word in words {
            if let last = current.last, word.start - last.end > 0.6 || current.count >= 9 {
                lines.append(Line(text: current.map(\.text).joined(separator: " ").capitalizedFirst, start: current[0].start))
                current = []
            }
            current.append(word)
        }
        if !current.isEmpty { lines.append(Line(text: current.map(\.text).joined(separator: " ").capitalizedFirst, start: current[0].start)) }
        return lines
    }

    /// Finds where each slide's first words are sung, in play order, each after the one before.
    static func align(_ item: ServiceItem, words: [Word]) -> ([SongTiming.Cue], [String]) {
        let heard = words.map { BandFollowing.normalized($0.text).first ?? "" }
        var cues: [SongTiming.Cue] = []
        var missing: [String] = []
        var from = 0
        for entry in item.playOrder {
            let slide = item.slides[entry.slideIndex]
            let opening = Array(BandFollowing.normalized(slide.text).prefix(3))
            guard !opening.isEmpty else { continue }
            var found: Int?
            var index = from
            while index < heard.count, found == nil {
                let window = heard[index..<min(heard.count, index + opening.count)]
                if zip(window, opening).filter({ $0 == $1 }).count >= max(1, opening.count - 1) { found = index }
                index += 1
            }
            if let found {
                cues.append(SongTiming.Cue(slideID: slide.id, occurrence: entry.occurrence, time: max(0, words[found].start - 0.4)))
                from = found + opening.count
            } else { missing.append(slide.label) }
        }
        return (cues, missing)
    }
}
