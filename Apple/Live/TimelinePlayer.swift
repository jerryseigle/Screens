import AVFoundation
import Combine
import Foundation

/// Plays a presentation's timeline during a service: the playhead runs from where it is, each cue it passes fires
/// (a slide goes live on the displays following the service, media plays, a step runs) and the audio track plays
/// on its own bus of Screens' sound engine. With Record armed, the slides the operator takes from that presentation
/// while it plays are written as slide cues at those moments, as ProPresenter's timeline records them. Nothing here
/// is saved except recorded cues, which go through set_timeline_slide_cues so they are one step on the Undo list.
@MainActor
final class TimelinePlayer: ObservableObject {
    static let shared = TimelinePlayer()
    /// The mark the timeline's audio leaves on the Audio layer, so its button turns red and clearing it stops the timeline.
    static let layerMark = "timeline"

    /// The presentation whose timeline the playhead belongs to.
    @Published private(set) var itemID: String?
    @Published private(set) var playing = false
    /// Seconds from the start of the timeline.
    @Published private(set) var position = 0.0
    /// Record is armed: slides taken while the timeline plays become its slide cues.
    @Published private(set) var recording = false
    @Published private(set) var issue: String?

    private weak var store: StudioStore?
    private var observations: [AnyCancellable] = []
    private var ticker: Timer?
    private var startedAt = Date()
    private var startOffset = 0.0
    /// Cues up to this time have fired in the current pass.
    private var firedThrough = 0.0
    /// Slide cues taken during this pass of recording, and where the pass began.
    private var recorded: [SongTiming.Cue] = []
    private var recordedFrom = 0.0

    private var engine: AVAudioEngine { ScreensAudio.shared.engine }
    private let audioPlayer = AVAudioPlayerNode()
    private let audioBus = AVAudioMixerNode()
    private var audioFile: (trackID: String, file: AVAudioFile)?
    /// The displays whose Audio layer holds the timeline's sound.
    private var markedIDs = Set<String>()

    init() {
        engine.attach(audioPlayer)
        engine.attach(audioBus)
        engine.connect(audioPlayer, to: audioBus, format: nil)
        engine.connect(audioBus, to: engine.mainMixerNode, format: nil)
    }

    private var item: ServiceItem? { store?.service.items.first { $0.id == itemID } }
    private var routing: AudioRouting { store?.showSetup.audio ?? AudioRouting() }

    private func audioTrack(for item: ServiceItem?) -> MusicTrack? {
        guard let id = item?.timing?.audio?.trackID else { return nil }
        return routing.tracks.first { $0.id == id }
    }

    /// How long the timeline of a presentation runs.
    func length(of item: ServiceItem) -> Double {
        (item.timing ?? SongTiming()).length(audioDuration: audioTrack(for: item)?.duration)
    }

    /// Where the playhead is on a presentation's timeline: its place on the timeline it belongs to, or the start.
    func position(in item: ServiceItem) -> Double { item.id == itemID ? position : 0 }

    // MARK: Commands

    func register(in store: StudioStore) {
        self.store = store
        observations = [
            store.sessionChanges.sink { [weak self] in self?.observe($0) },
            store.rawOutputChanges.sink { [weak self] in self?.layerChanged($0) }
        ]
        let status = Self.statusSchema
        let target = CommandField("item_id", "string", "Presentation ID from get_service. Defaults to the selected presentation.", required: false)
        store.registerNativeTool(name: "play_timeline", description: "Play a presentation's timeline from the playhead, as the Timeline's Play button does: each cue it passes fires (a slide goes live on the displays following the service, media plays, a step runs) and its audio plays. With Record armed, slides taken from that presentation while it plays are written as slide cues.",
                                 inputs: CommandField.structure([target, CommandField("from", "number", "Seconds to start from. Defaults to the playhead.", required: false, min: 0, max: SongTiming.longest)]),
                                 outputSchema: status) { [self] args in
            try play(itemID: args["item_id"] as? String, from: (args["from"] as? NSNumber)?.doubleValue)
            TimecodeInput.shared.resume()
            return statusRecord()
        }
        store.registerNativeTool(name: "stop_timeline", description: "Stop the timeline where it is, as the Timeline's Stop button does. What is on the displays stays; the timeline's audio stops. Slides recorded in this pass are saved. A timeline that outside timecode is playing stays stopped until timecode stops or leaves it.",
                                 inputs: CommandField.structure([]), outputSchema: status) { [self] _ in
            // A timeline timecode is playing stays stopped until timecode moves on.
            TimecodeInput.shared.hold()
            stop()
            return statusRecord()
        }
        store.registerNativeTool(name: "rewind_timeline", description: "Move the playhead to the beginning, as the Timeline's Go to beginning button does. A playing timeline carries on from there.",
                                 inputs: CommandField.structure([target]), outputSchema: status) { [self] args in
            try seek(itemID: args["item_id"] as? String, to: 0)
            return statusRecord()
        }
        store.registerNativeTool(name: "set_timeline_playhead", description: "Move the playhead to a time, as clicking or dragging along the Timeline's ruler does. A playing timeline carries on from there without firing the cues it skipped.",
                                 inputs: CommandField.structure([target, CommandField("time", "number", "Seconds from the start.", min: 0, max: SongTiming.longest)]),
                                 outputSchema: status) { [self] args in
            try seek(itemID: args["item_id"] as? String, to: (args["time"] as? NSNumber)?.doubleValue ?? 0)
            return statusRecord()
        }
        store.registerNativeTool(name: "set_timeline_recording", description: "Arm or disarm Record, as the Timeline's Record button does; this is how a song's slide timing is recorded. While armed and playing (play_timeline), each slide of the presentation taken live is written as a slide cue at that moment, replacing the slide cues from where recording began; the slide cues already on the timeline are not fired meanwhile. Stopping, reaching the end or disarming saves what was recorded as one step on the Undo list, unless save is false.",
                                 inputs: CommandField.structure([
                                    CommandField("recording", "boolean", "Arm Record."),
                                    target,
                                    CommandField("save", "boolean", "When disarming: false throws away what this pass recorded instead of saving it. Defaults to true.", required: false)
                                 ]), outputSchema: status) { [self] args in
            try setRecording(args["recording"] as? Bool ?? false, itemID: args["item_id"] as? String, save: args["save"] as? Bool ?? true)
            return statusRecord()
        }
    }

    static let statusSchema = CommandField.structure(statusFields)

    static let statusFields = [
        CommandField("playing_item_id", "string", "The presentation whose timeline the playhead belongs to.", required: false),
        CommandField("playing", "boolean", "The timeline is playing."),
        CommandField("position", "number", "Where the playhead is, in seconds from the start."),
        CommandField("recording", "boolean", "Record is armed."),
        CommandField("recorded_cues", "integer", "Slide cues recorded in this pass, not yet saved."),
        CommandField("issue", "string", "Why the timeline's audio could not play.", required: false)
    ]

    func statusRecord() -> JSONRecord {
        var result: JSONRecord = ["playing": playing, "position": position, "recording": recording, "recorded_cues": recorded.count]
        result["playing_item_id"] = itemID
        result["issue"] = issue
        return result
    }

    // MARK: Transport

    private func target(_ id: String?) throws -> ServiceItem {
        guard let store else { throw StudioError("Open Screens first.") }
        guard let id = id ?? store.selectedItem?.id else { throw StudioError("Choose a presentation first.") }
        guard let item = store.service.items.first(where: { $0.id == id }) else { throw StudioError("Presentation not found: \(id).") }
        return item
    }

    func play(itemID id: String?, from time: Double?) throws {
        let item = try target(id)
        if item.id != itemID {
            if playing { stop() }
            itemID = item.id
            position = 0
        }
        let start = min(time ?? position, length(of: item))
        if playing { try seek(itemID: item.id, to: start); return }
        position = start >= length(of: item) ? 0 : start
        startOffset = position
        startedAt = Date()
        firedThrough = position - 0.001
        playing = true
        if recording { beginRecordingPass() }
        startAudio()
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        // Keep running while a slider or the ruler is being dragged.
        if let ticker { RunLoop.main.add(ticker, forMode: .common) }
        ShowAutomation.shared.log("timeline", "Playing the timeline of " + item.title, ok: true)
    }

    func stop() {
        guard playing else { return }
        position = currentTime
        playing = false
        ticker?.invalidate()
        ticker = nil
        stopAudio()
        if recording {
            saveRecordingPass()
            recording = false
        }
    }

    func seek(itemID id: String?, to time: Double) throws {
        let item = try target(id)
        if item.id != itemID {
            if playing { stop() }
            itemID = item.id
        }
        position = max(0, min(time, length(of: item)))
        guard playing else { return }
        startOffset = position
        startedAt = Date()
        firedThrough = position - 0.001
        if recording {
            saveRecordingPass()
            beginRecordingPass()
        }
        startAudio()
    }

    func setRecording(_ armed: Bool, itemID id: String? = nil, save: Bool = true) throws {
        if armed {
            let item = try target(id ?? (playing ? itemID : nil))
            if item.id != itemID {
                if playing { stop() }
                itemID = item.id
                position = 0
            }
            guard !recording else { return }
            recording = true
            if playing { beginRecordingPass() }
        } else {
            guard recording else { return }
            if playing { if save { saveRecordingPass() } else { recorded = [] } }
            recording = false
        }
    }

    /// Keeps the playhead in step with outside timecode: plays from that moment, or jumps when it has drifted more
    /// than a few frames, and puts up the slide that belongs there.
    func chase(itemID id: String, to time: Double) {
        guard let store, let item = store.service.items.first(where: { $0.id == id }) else { return }
        let time = max(0, min(time, length(of: item)))
        if playing, itemID == id {
            guard abs(currentTime - time) > 0.15 else { return }
            try? seek(itemID: id, to: time)
        } else {
            do { try play(itemID: id, from: time) } catch { return }
        }
        catchUp(item)
    }

    /// After starting partway through or jumping, the slide cue before the playhead goes live, unless it already is.
    private func catchUp(_ item: ServiceItem) {
        guard !recording, let store, let cue = item.timing?.cues.last(where: { $0.time < position - 0.001 }),
              let slide = item.slides.first(where: { $0.id == cue.slideID }), !slide.isDisabled else { return }
        if let live = store.session.servicePlayback, live.slideID == cue.slideID, (live.occurrence ?? 1) == cue.occurrence { return }
        attempt("Take \(slide.label)") { _ = try store.perform("take_service_slide", ["slide_id": cue.slideID, "occurrence": cue.occurrence]) }
    }

    private var currentTime: Double { playing ? startOffset + Date().timeIntervalSince(startedAt) : position }

    private func tick() {
        guard playing, let item else { stop(); return }
        let timing = item.timing ?? SongTiming()
        let length = length(of: item)
        let now = currentTime
        let through = min(now, length)
        fire(timing, in: item, after: firedThrough, through: through)
        firedThrough = through
        position = through
        guard now >= length else { return }
        if timing.loops == true {
            if recording { saveRecordingPass(); recording = false }
            try? seek(itemID: item.id, to: 0)
        } else {
            stop()
        }
    }

    /// Fires every cue whose time the playhead has passed since the last tick, in time order.
    private func fire(_ timing: SongTiming, in item: ServiceItem, after start: Double, through end: Double) {
        guard let store, end > start else { return }
        var due: [(time: Double, run: () -> Void)] = []
        // While recording, the operator takes the slides and they are written down instead.
        if !recording {
            for cue in timing.cues where cue.time > start && cue.time <= end {
                guard let slide = item.slides.first(where: { $0.id == cue.slideID }), !slide.isDisabled else { continue }
                due.append((cue.time, { [weak self] in
                    self?.attempt("Take \(slide.label)") { _ = try store.perform("take_service_slide", ["slide_id": cue.slideID, "occurrence": cue.occurrence]) }
                }))
            }
        }
        for cue in timing.media ?? [] where cue.time > start && cue.time <= end {
            due.append((cue.time, { [weak self] in
                self?.attempt("Play media") { _ = try store.perform("play_service_media", ["media_id": cue.mediaID]) }
            }))
        }
        for cue in timing.actions ?? [] where cue.time > start && cue.time <= end {
            due.append((cue.time, { Task { await ShowAutomation.shared.run([cue.action], source: "timeline") } }))
        }
        for cue in due.sorted(by: { $0.time < $1.time }) { cue.run() }
    }

    private func attempt(_ words: String, _ body: () throws -> Void) {
        do { try body() } catch { ShowAutomation.shared.log("timeline", words + " failed: " + error.localizedDescription, ok: false) }
    }

    // MARK: Recording

    private func beginRecordingPass() {
        recorded = []
        recordedFrom = currentTime
    }

    /// Notes each slide of the timeline's presentation that goes live while recording.
    private func observe(_ session: StudioSession) {
        guard recording, playing, let position = session.servicePlayback,
              let item = session.service.items.first(where: { $0.id == itemID }),
              item.slides.contains(where: { $0.id == position.slideID }) else { return }
        let occurrence = position.occurrence ?? 1
        guard recorded.last.map({ $0.slideID != position.slideID || $0.occurrence != occurrence }) ?? true else { return }
        recorded.append(SongTiming.Cue(slideID: position.slideID, occurrence: occurrence, time: currentTime))
    }

    /// Saves this pass: the slide cues before it began stay, and the ones after are replaced by what was recorded.
    private func saveRecordingPass() {
        defer { recorded = [] }
        guard let store, let item, !recorded.isEmpty else { return }
        let kept = (item.timing?.cues ?? []).filter { $0.time < recordedFrom }
        let cues = (kept + recorded).sorted { $0.time < $1.time }.map(\.record)
        do {
            _ = try store.perform("set_timeline_slide_cues", ["item_id": item.id, "cues": cues, "source": "manual"])
            ShowAutomation.shared.log("timeline", "Recorded \(recorded.count) slide cues for " + item.title, ok: true)
        } catch {
            ShowAutomation.shared.log("timeline", "Saving the recorded cues failed: " + error.localizedDescription, ok: false)
        }
    }

    // MARK: Audio

    private func startAudio() {
        audioPlayer.stop()
        guard let track = audioTrack(for: item) else { unmarkLayer(); return }
        do {
            guard FileManager.default.fileExists(atPath: track.path) else {
                throw StudioError("\(track.name) cannot be found. Use relink_music_track to point it at its file.")
            }
            if audioFile?.trackID != track.id {
                audioFile = (track.id, try AVAudioFile(forReading: URL(fileURLWithPath: track.path)))
            }
            guard let file = audioFile?.file else { return }
            try ScreensAudio.shared.start()
            let rate = file.processingFormat.sampleRate
            let first = AVAudioFramePosition(position * rate)
            audioBus.outputVolume = Float(AudioRouting.loudness(routing.musicLevel))
            if first < file.length {
                audioPlayer.scheduleSegment(file, startingFrame: first, frameCount: AVAudioFrameCount(file.length - first), at: nil)
                audioPlayer.play()
            }
            issue = nil
            markLayer()
        } catch {
            issue = error.localizedDescription
            ShowAutomation.shared.log("timeline", "Audio: " + error.localizedDescription, ok: false)
        }
    }

    private func stopAudio() {
        audioPlayer.stop()
        unmarkLayer()
    }

    /// The timeline's sound sits on the Audio layer of the displays following the service, as music does.
    private func markLayer() {
        guard let store else { return }
        let ids = store.outputs.filter { $0.displayLook.followsService && $0.channels?.audio != Self.layerMark }.map(\.id)
        if !ids.isEmpty { try? store.markPlayingAudio(Self.layerMark, outputIDs: ids) }
        markedIDs = Set(store.outputs.filter { $0.channels?.audio == Self.layerMark }.map(\.id))
    }

    private func unmarkLayer() {
        markedIDs = []
        guard let store else { return }
        let ids = store.outputs.filter { $0.channels?.audio == Self.layerMark }.map(\.id)
        if !ids.isEmpty { try? store.markPlayingAudio(nil, outputIDs: ids) }
    }

    /// Clearing the Audio layer where the timeline's sound is stops the timeline. Another sound taking the layer,
    /// such as music, leaves it playing.
    private func layerChanged(_ outputs: [StudioOutput]) {
        guard playing, !markedIDs.isEmpty else { return }
        let cleared = outputs.contains { markedIDs.contains($0.id) && $0.channels?.audio == nil }
        guard cleared else { return }
        markedIDs = []
        // Stop once this update has finished, so the change is not overwritten.
        Task { @MainActor [weak self] in self?.stop() }
    }
}
