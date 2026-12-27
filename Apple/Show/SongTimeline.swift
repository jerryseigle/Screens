import Foundation

/// A presentation's timeline: cues that play in time with the music, as the Timeline above the slides shows them.
/// The Slides track is when each slide comes, which Director also takes from a playback app's playhead. The Media track
/// plays a photo or video from the service, the Audio track is one recording from the music library that plays from
/// the start, and the Actions track runs a step such as a Look, a timer or a macro. Playing it is TimelinePlayer's job.
struct SongTiming: Codable, Equatable {
    /// A slide going live at a moment of the song. Occurrence says which time a repeated section comes.
    struct Cue: Codable, Equatable, Identifiable {
        var id = UUID().uuidString
        var slideID: String
        var occurrence: Int
        var time: Double
        var record: JSONRecord { ["cue_id": id, "slide_id": slideID, "occurrence": occurrence, "time": time] }
    }

    /// A photo or video from the service that plays on the Media layer at a moment of the song.
    struct MediaCue: Codable, Equatable, Identifiable {
        var id = UUID().uuidString
        var mediaID: String
        var time: Double
    }

    /// A step, such as a Look or a macro, that runs at a moment of the song.
    struct ActionCue: Codable, Equatable, Identifiable {
        var id = UUID().uuidString
        var action: ShowAction
        var time: Double
    }

    /// The recording that plays from the start of the timeline: a track of the music library.
    struct AudioTrack: Codable, Equatable {
        var trackID: String
    }

    /// The tracks of the timeline, as the Timeline shows them from top to bottom.
    enum Track: String, CaseIterable {
        case slides, media, audio, actions
    }

    static let standardDuration = 300.0
    static let longest = 36_000.0

    var cues: [Cue] = []
    /// manual, audio (heard from the recording) or playback (from a playback app's song map).
    var source = "manual"
    /// How long the timeline runs. Nil fits the audio, or five minutes, and always reaches past the last cue.
    var duration: Double?
    var media: [MediaCue]?
    var actions: [ActionCue]?
    var audio: AudioTrack?
    /// Start again from the beginning at the end.
    var loops: Bool?
    /// Plays in step with outside timecode (Settings › Inputs › Timecode) while the incoming time is inside it.
    var timecode: Bool?
    /// The incoming time, in seconds of timecode, at which this timeline starts. Kept while timecode is off.
    var timecodeStart: Double?

    var isEmpty: Bool {
        cues.isEmpty && (media ?? []).isEmpty && (actions ?? []).isEmpty && audio == nil && duration == nil && loops != true
            && timecode != true && timecodeStart == nil
    }

    var record: JSONRecord {
        var result: JSONRecord = ["source": source, "cues": cues.map(\.record)]
        result["duration"] = duration
        if let media, !media.isEmpty { result["media"] = media.map { ["cue_id": $0.id, "media_id": $0.mediaID, "time": $0.time] } }
        if let actions, !actions.isEmpty { result["actions"] = actions.map { ["cue_id": $0.id, "action": $0.action.record, "time": $0.time] } }
        if let audio { result["audio_track_id"] = audio.trackID }
        if loops == true { result["loop"] = true }
        if timecode == true { result["timecode"] = true }
        result["timecode_start"] = timecodeStart
        return result
    }

    /// The slide that should be up at a moment of the song.
    func cue(at time: Double) -> Cue? { cues.last { $0.time <= time + 0.05 } }

    /// The latest moment anything happens.
    var lastCueTime: Double {
        (cues.map(\.time) + (media ?? []).map(\.time) + (actions ?? []).map(\.time)).max() ?? 0
    }

    /// How long the timeline runs: the duration set for it, or the audio's length (five minutes without audio),
    /// reaching a little past the last cue.
    func length(audioDuration: Double?) -> Double {
        if let duration { return duration }
        return max(audioDuration.flatMap { $0 > 0 ? $0 : nil } ?? Self.standardDuration, lastCueTime + 5)
    }

    /// Which track a cue is on.
    func track(of cueID: String) -> Track? {
        if cues.contains(where: { $0.id == cueID }) { return .slides }
        if (media ?? []).contains(where: { $0.id == cueID }) { return .media }
        if (actions ?? []).contains(where: { $0.id == cueID }) { return .actions }
        return nil
    }

    /// Keeps each track in time order, so Cue 1 is always the first slide cue.
    mutating func sortCues() {
        cues.sort { $0.time < $1.time }
        media?.sort { $0.time < $1.time }
        actions?.sort { $0.time < $1.time }
    }
}

extension SongTiming.Cue {
    /// Timing saved before cues had IDs gets one made from what it is, so reading the same file twice agrees.
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        slideID = try fields.decode(String.self, forKey: .slideID)
        occurrence = try fields.decodeIfPresent(Int.self, forKey: .occurrence) ?? 1
        time = try fields.decode(Double.self, forKey: .time)
        id = try fields.decodeIfPresent(String.self, forKey: .id) ?? "\(slideID)-\(occurrence)-\(time)"
    }
}

extension ServiceItem {
    /// Everything the Timeline shows for this presentation, as get_timeline returns it. Cue names follow ProPresenter's
    /// Cue 1, Cue 2 in the order the slide cues come.
    func timelineRecord(musicTracks: [MusicTrack], media assets: [MediaAsset], timecodeFrames: Int = 30) -> JSONRecord {
        let timing = timing ?? SongTiming()
        let audioTrack = timing.audio.flatMap { audio in musicTracks.first { $0.id == audio.trackID } }
        var result: JSONRecord = ["item_id": id, "title": title, "duration": timing.length(audioDuration: audioTrack?.duration),
                                  "duration_set": timing.duration != nil, "loop": timing.loops == true, "source": timing.source,
                                  "timecode": timing.timecode == true, "timecode_start": timing.timecodeStart ?? 0,
                                  "timecode_start_text": Timecode.text(seconds: timing.timecodeStart ?? 0, frames: timecodeFrames)]
        result["slide_cues"] = timing.cues.enumerated().map { index, cue -> JSONRecord in
            var record = cue.record
            record["name"] = "Cue \(index + 1)"
            if let slide = slides.first(where: { $0.id == cue.slideID }) {
                record["slide_number"] = (slides.firstIndex { $0.id == slide.id } ?? 0) + 1
                record["section"] = section(of: slide)?.name
                record["label"] = ownLabel(of: slide)
            } else {
                record["missing"] = true
            }
            return record
        }
        result["media_cues"] = (timing.media ?? []).map { cue -> JSONRecord in
            var record: JSONRecord = ["cue_id": cue.id, "media_id": cue.mediaID, "time": cue.time]
            if let asset = assets.first(where: { $0.id == cue.mediaID }) { record["name"] = asset.name } else { record["missing"] = true }
            return record
        }
        result["action_cues"] = (timing.actions ?? []).map { cue -> JSONRecord in
            ["cue_id": cue.id, "time": cue.time, "action": cue.action.record]
        }
        if let audio = timing.audio {
            var record: JSONRecord = ["track_id": audio.trackID]
            if let audioTrack {
                record["name"] = audioTrack.name
                record["duration"] = audioTrack.duration
            } else {
                record["missing"] = true
            }
            result["audio"] = record
        }
        return result
    }
}

extension ShowCommands {
    static let timelineItem = CommandField("item_id", "string", "Presentation ID from get_service. Defaults to the selected presentation.", required: false)
    private static let cueTime = CommandField("time", "number", "Seconds from the start of the timeline.", min: 0, max: SongTiming.longest)

    static let timelineCommands: [CommandDefinition] = [
        CommandDefinition("set_timeline", "Change a presentation's timeline, as the controls under the Timeline do: how long it runs (Duration), whether it starts again at the end (Loop), and whether it follows outside timecode (Timecode) from which incoming time (Start). Only the inputs given change.",
                          [timelineItem,
                           CommandField("duration", "number", "Seconds the timeline runs. 0 fits the audio track, or five minutes without one.", required: false, min: 0, max: SongTiming.longest),
                           CommandField("loop", "boolean", "Start again from the beginning at the end.", required: false),
                           CommandField("timecode", "boolean", "Play in step with outside timecode (set_timecode_settings) while the incoming time is between timecode_start and timecode_start plus the timeline's duration.", required: false),
                           CommandField("timecode_start", "number", "The incoming time, in seconds of timecode, at which the timeline starts. 3600 is 01:00:00:00.", required: false, min: 0, max: 86_400)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            try editTimeline(&state, args) { timing, _, _ in
                if let seconds = args.optionalNumber("duration") {
                    if seconds > 0 {
                        guard seconds >= 1 else { throw StudioError("A timeline runs at least one second.") }
                        timing.duration = seconds
                    } else {
                        timing.duration = nil
                    }
                }
                if let loop = args.optionalFlag("loop") { timing.loops = loop ? true : nil }
                if let follows = args.optionalFlag("timecode") { timing.timecode = follows ? true : nil }
                if let start = args.optionalNumber("timecode_start") {
                    guard start >= 0, start < 86_400 else { throw StudioError("Timecode runs from 00:00:00:00 to 23:59:59.") }
                    timing.timecodeStart = start > 0 ? start : nil
                }
                return ["ok": true]
            }
        },
        CommandDefinition("add_timeline_cue", "Add a cue to a presentation's timeline, as the Timeline's add menus do: a slide that goes live (track slides), an image or video from the service that plays on the Media layer (track media), or a step such as a Look or a macro (track actions). The audio track is set with set_timeline_audio. Recording with set_timeline_recording writes slide cues as slides are taken.",
                          [timelineItem,
                           CommandField("track", "string", "The track to add to.", choices: ["slides", "media", "actions"]),
                           cueTime,
                           CommandField("slide_id", "string", "For slides: the slide that goes live.", required: false),
                           CommandField("occurrence", "integer", "For slides: which time the slide comes in the song's arrangement, for a repeated section. Defaults to 1.", required: false, min: 1),
                           CommandField("media_id", "string", "For media: an image or video from list_media.", required: false),
                           CommandField("action", "object", "For actions: the step, as {command, arguments}. list_action_types lists the common ones.", required: false)],
                          result: CommandField.structure([CommandField("cue_id", "string", "The new cue.")]), draftEdit: true) { state, args in
            let session = state.session
            return try editTimeline(&state, args) { timing, item, length in
                let time = args.number("time", default: 0)
                try checkTime(time, length: timing.duration)
                switch args.string("track") {
                case "slides":
                    guard let slideID = args.optionalString("slide_id") else { throw StudioError("Choose the slide this cue takes.") }
                    let occurrence = try checkSlide(slideID, occurrence: args.integer("occurrence", default: 1), in: item)
                    let cue = SongTiming.Cue(slideID: slideID, occurrence: occurrence, time: time)
                    timing.cues.append(cue)
                    return ["cue_id": cue.id]
                case "media":
                    guard let mediaID = args.optionalString("media_id") else { throw StudioError("Choose the image or video this cue plays.") }
                    try checkMedia(mediaID, in: session)
                    let cue = SongTiming.MediaCue(mediaID: mediaID, time: time)
                    timing.media = (timing.media ?? []) + [cue]
                    return ["cue_id": cue.id]
                default:
                    guard let record = args.raw["action"] as? JSONRecord else { throw StudioError("Choose the step this cue runs.") }
                    let cue = SongTiming.ActionCue(action: try ShowAction.parse(record), time: time)
                    timing.actions = (timing.actions ?? []) + [cue]
                    return ["cue_id": cue.id]
                }
            }
        },
        CommandDefinition("update_timeline_cue", "Change a cue on a presentation's timeline, as dragging it, its Time field, Move to playhead or Replace with selected slide do. Only the inputs given change; slide_id and occurrence suit slide cues, media_id media cues and action action cues.",
                          [timelineItem,
                           CommandField("cue_id", "string", "The cue, from get_timeline."),
                           CommandField("time", "number", "Seconds from the start of the timeline.", required: false, min: 0, max: SongTiming.longest),
                           CommandField("slide_id", "string", "For a slide cue: the slide it takes instead.", required: false),
                           CommandField("occurrence", "integer", "For a slide cue: which time the slide comes in the arrangement.", required: false, min: 1),
                           CommandField("media_id", "string", "For a media cue: the image or video it plays instead.", required: false),
                           CommandField("action", "object", "For an action cue: the step it runs instead, as {command, arguments}.", required: false)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let session = state.session
            return try editTimeline(&state, args) { timing, item, _ in
                let id = args.string("cue_id")
                guard let track = timing.track(of: id) else { throw StudioError("That cue is not on this timeline. get_timeline lists its cues.") }
                let time = args.optionalNumber("time")
                if let time { try checkTime(time, length: timing.duration) }
                let kind = [SongTiming.Track.slides: "slide", .media: "media", .actions: "action"][track] ?? "timeline"
                let wrongTrack = StudioError("Those inputs are for a different kind of cue. This is a \(kind) cue.")
                switch track {
                case .slides:
                    guard args.raw["media_id"] == nil, args.raw["action"] == nil else { throw wrongTrack }
                    let index = timing.cues.firstIndex { $0.id == id }!
                    if let time { timing.cues[index].time = time }
                    if args.raw["slide_id"] != nil || args.raw["occurrence"] != nil {
                        let slideID = args.optionalString("slide_id") ?? timing.cues[index].slideID
                        let fallback = args.raw["slide_id"] != nil ? 1 : timing.cues[index].occurrence
                        timing.cues[index].occurrence = try checkSlide(slideID, occurrence: args.integer("occurrence", default: fallback), in: item)
                        timing.cues[index].slideID = slideID
                    }
                case .media:
                    guard args.raw["slide_id"] == nil, args.raw["occurrence"] == nil, args.raw["action"] == nil else { throw wrongTrack }
                    let index = timing.media!.firstIndex { $0.id == id }!
                    if let time { timing.media![index].time = time }
                    if let mediaID = args.optionalString("media_id") {
                        try checkMedia(mediaID, in: session)
                        timing.media![index].mediaID = mediaID
                    }
                default:
                    guard args.raw["slide_id"] == nil, args.raw["occurrence"] == nil, args.raw["media_id"] == nil else { throw wrongTrack }
                    let index = timing.actions!.firstIndex { $0.id == id }!
                    if let time { timing.actions![index].time = time }
                    if let record = args.raw["action"] as? JSONRecord {
                        var action = try ShowAction.parse(record)
                        action.id = timing.actions![index].action.id
                        timing.actions![index].action = action
                    }
                }
                if timing.track(of: id) == .slides { timing.source = "manual" }
                return ["ok": true]
            }
        },
        CommandDefinition("remove_timeline_cues", "Take cues off a presentation's timeline, as a cue's Remove does. The slides, media and steps themselves stay.",
                          [timelineItem, CommandField("cue_ids", "array", "The cues, from get_timeline.", items: ["type": "string"])],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            try editTimeline(&state, args) { timing, _, _ in
                let ids = Set(args.strings("cue_ids") ?? [])
                guard !ids.isEmpty, ids.allSatisfy({ timing.track(of: $0) != nil }) else { throw StudioError("Choose cues on this timeline. get_timeline lists them.") }
                timing.cues.removeAll { ids.contains($0.id) }
                timing.media?.removeAll { ids.contains($0.id) }
                timing.actions?.removeAll { ids.contains($0.id) }
                if timing.media?.isEmpty == true { timing.media = nil }
                if timing.actions?.isEmpty == true { timing.actions = nil }
                return ["ok": true]
            }
        },
        CommandDefinition("set_timeline_audio", "Choose the recording a presentation's timeline plays from its start, as the Audio track's menu does: a track from the music library (list_music). An empty track_id takes the audio off. It plays on the Audio layer of the displays following the service, so clearing Audio stops the timeline.",
                          [timelineItem, CommandField("track_id", "string", "A music library track, or empty for no audio.")],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let tracks = state.session.showSetup.audio.tracks
            return try editTimeline(&state, args) { timing, _, _ in
                let id = args.string("track_id")
                if id.isEmpty {
                    timing.audio = nil
                } else {
                    guard tracks.contains(where: { $0.id == id }) else { throw StudioError("Choose a track from the music library (list_music).") }
                    timing.audio = SongTiming.AudioTrack(trackID: id)
                }
                return ["ok": true]
            }
        },
        CommandDefinition("set_timeline_slide_cues", "Replace the whole Slides track of a presentation's timeline at once: when each slide goes live, in seconds from the start. Recording with set_timeline_recording and time_song_from_audio write it this way; add_timeline_cue, update_timeline_cue and remove_timeline_cues change one cue. Director uses these times from a playback app's playhead. The Media, Audio and Actions tracks stay as they are, and an empty list clears the Slides track.",
                          [timelineItem,
                           CommandField("cues", "array", "Every slide cue.", items: CommandField.structure([
                            CommandField("cue_id", "string", "Keeps a cue's ID from get_timeline. Omit for a new cue.", required: false),
                            PresentationCommands.slideID,
                            CommandField("occurrence", "integer", "Which time the slide comes in the song's arrangement, for a repeated section. Defaults to 1.", required: false, min: 1),
                            cueTime])),
                           CommandField("source", "string", "How the times were found: manual (recorded or set by hand), audio (heard in a recording) or playback (a playback app's song map). Defaults to manual.", required: false, choices: ["manual", "audio", "playback"])],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            try editTimeline(&state, args) { timing, item, length in
                timing.cues = try (args.raw["cues"] as? [JSONRecord] ?? []).map { record in
                    let slideID = record["slide_id"] as? String ?? ""
                    let time = (record["time"] as? NSNumber)?.doubleValue ?? 0
                    try checkTime(time, length: length)
                    let occurrence = try checkSlide(slideID, occurrence: (record["occurrence"] as? NSNumber)?.intValue ?? 1, in: item)
                    return SongTiming.Cue(id: record["cue_id"] as? String ?? UUID().uuidString, slideID: slideID, occurrence: occurrence, time: time)
                }
                timing.source = args.string("source", default: "manual")
                return ["ok": true]
            }
        },
        CommandDefinition("nudge_timeline_cues", "Move some or all cues of a presentation's timeline earlier or later by the same amount, such as when every slide comes half a second late against the recording. Cues stop at the start of the timeline.",
                          [timelineItem,
                           CommandField("seconds", "number", "Seconds later (positive) or earlier (negative).", min: -600, max: 600),
                           CommandField("cue_ids", "array", "Only these cues, from get_timeline. Omit for every cue on every track.", required: false, items: ["type": "string"])],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            try editTimeline(&state, args) { timing, _, length in
                let only = args.strings("cue_ids").map(Set.init)
                if let only { guard only.allSatisfy({ timing.track(of: $0) != nil }) else { throw StudioError("Choose cues on this timeline. get_timeline lists them.") } }
                let shift = args.number("seconds", default: 0)
                func moved(_ time: Double) throws -> Double {
                    let next = max(0, time + shift)
                    try checkTime(next, length: length)
                    return next
                }
                for index in timing.cues.indices where only?.contains(timing.cues[index].id) ?? true { timing.cues[index].time = try moved(timing.cues[index].time) }
                for index in (timing.media ?? []).indices where only?.contains(timing.media![index].id) ?? true { timing.media![index].time = try moved(timing.media![index].time) }
                for index in (timing.actions ?? []).indices where only?.contains(timing.actions![index].id) ?? true { timing.actions![index].time = try moved(timing.actions![index].time) }
                if only.map({ $0.contains { timing.track(of: $0) == .slides } }) ?? true { timing.source = "manual" }
                return ["ok": true]
            }
        }
    ]

    /// Changes the timeline of the presentation the command names, or the selected one, and keeps its cues in order.
    /// A timeline with nothing left on it is removed.
    private static func editTimeline(_ state: inout CommandState, _ args: CommandValues,
                                     _ change: (inout SongTiming, ServiceItem, Double?) throws -> JSONRecord) throws -> JSONRecord {
        guard let id = args.optionalString("item_id") ?? state.session.selectedItemID else { throw StudioError("Choose a presentation first.") }
        let index = try state.session.itemIndex(id)
        let item = state.session.service.items[index]
        var timing = item.timing ?? SongTiming()
        let result = try change(&timing, item, timing.duration)
        timing.sortCues()
        state.session.service.items[index].timing = timing.isEmpty ? nil : timing
        return result
    }

    private static func checkTime(_ time: Double, length: Double?) throws {
        if let length, time > length {
            throw StudioError("That is after the end of the timeline at \(Int(length)) seconds. Make it longer with set_timeline duration first.")
        }
    }

    /// The occurrence, checked against how many times the slide comes in the presentation's arrangement.
    private static func checkSlide(_ slideID: String, occurrence: Int, in item: ServiceItem) throws -> Int {
        guard let index = item.slides.firstIndex(where: { $0.id == slideID }) else { throw StudioError("Choose a slide of \(item.title).") }
        let times = max(1, item.playOrder.filter { $0.slideIndex == index }.count)
        guard occurrence <= times else { throw StudioError("That slide comes \(times == 1 ? "once" : "\(times) times") in this arrangement.") }
        return occurrence
    }

    private static func checkMedia(_ id: String, in session: StudioSession) throws {
        guard session.service.media.contains(where: { $0.id == id }) else { throw StudioError("Choose an image or video from list_media.") }
    }
}
