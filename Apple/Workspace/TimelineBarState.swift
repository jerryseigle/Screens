import SwiftUI

/// The Timeline's choices that are not saved: how far it is zoomed and the cue selected on it. A chatbot reads
/// everything the Timeline shows with get_timeline and changes these with set_timeline_view.
@MainActor
final class TimelineBarState: ObservableObject {
    static let shared = TimelineBarState(defaults: ScreensPreferences.current)

    /// The zoom slider's position, from 0 (the most time in view) to 1 (the closest).
    @Published private(set) var zoom: Double
    @Published private(set) var selectedCueID: String?
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        zoom = min(1, max(0, defaults.object(forKey: "screens.timelineZoom") as? Double ?? 0.45))
    }

    /// Points of width for each second: 2 when zoomed out, 80 when zoomed in.
    var pointsPerSecond: Double { 2 * pow(40, zoom) }

    func select(_ cueID: String?) { if selectedCueID != cueID { selectedCueID = cueID } }

    func register(in store: StudioStore) {
        let slideCue = CommandField.structure([
            CommandField("cue_id", "string", "The cue."), CommandField("name", "string", "Its name on the Timeline: Cue 1, Cue 2 in time order."),
            PresentationCommands.slideID,
            CommandField("occurrence", "integer", "Which time the slide comes in the song's arrangement."),
            CommandField("time", "number", "Seconds from the start."),
            CommandField("slide_number", "integer", "The slide's number as written.", required: false),
            CommandField("section", "string", "The slide's section.", required: false),
            CommandField("label", "string", "The slide's own label.", required: false),
            CommandField("missing", "boolean", "The slide is no longer in the presentation, so the cue does nothing.", required: false)
        ])
        let mediaCue = CommandField.structure([
            CommandField("cue_id", "string", "The cue."), CommandField("media_id", "string", "The photo or video it plays."),
            CommandField("time", "number", "Seconds from the start."), CommandField("name", "string", "The media's name.", required: false),
            CommandField("missing", "boolean", "The media is no longer in the service.", required: false)
        ])
        let actionCue = CommandField.structure([
            CommandField("cue_id", "string", "The cue."), CommandField("time", "number", "Seconds from the start."),
            CommandField("action", "object", "The step it runs: its command, arguments and description.")
        ])
        var audio = CommandField.structure([
            CommandField("track_id", "string", "The music library track."), CommandField("name", "string", "Its name.", required: false),
            CommandField("duration", "number", "Its length in seconds.", required: false),
            CommandField("missing", "boolean", "The track is no longer in the music library.", required: false)
        ])
        audio["description"] = "The Audio track: the recording that plays from the start."
        let schema = CommandField.structure([
            CommandField("open", "boolean", "The Timeline shows above the slides (set_slide_view timeline)."),
            CommandField("item_id", "string", "The presentation it shows.", required: false),
            CommandField("title", "string", "The presentation's title.", required: false),
            CommandField("duration", "number", "How long the timeline runs, in seconds.", required: false),
            CommandField("duration_set", "boolean", "The duration was set; otherwise it fits the audio, or five minutes.", required: false),
            CommandField("loop", "boolean", "It starts again at the end.", required: false),
            CommandField("timecode", "boolean", "It follows outside timecode (set_timeline timecode).", required: false),
            CommandField("timecode_start", "number", "The incoming time, in seconds of timecode, at which it starts.", required: false),
            CommandField("timecode_start_text", "string", "That start as hh:mm:ss:ff.", required: false),
            CommandField("following_timecode", "boolean", "Incoming timecode is playing this timeline now.", required: false),
            CommandField("source", "string", "How the slide times were found: manual, audio (heard in a recording) or playback (a playback app's song map).", required: false, choices: ["manual", "audio", "playback"]),
            CommandField("slide_cues", "array", "The Slides track: when each slide goes live.", required: false, items: slideCue),
            CommandField("media_cues", "array", "The Media track: photos and videos that play.", required: false, items: mediaCue),
            CommandField("audio", schema: audio, required: false),
            CommandField("action_cues", "array", "The Actions track: steps that run.", required: false, items: actionCue),
            CommandField("playhead", "number", "Where the playhead is on this presentation's timeline, in seconds.", required: false),
            CommandField("zoom", "number", "The zoom slider, from 0 (the most time in view) to 1 (the closest).", min: 0, max: 1),
            CommandField("points_per_second", "number", "Width shown for each second at this zoom."),
            CommandField("selected_cue_id", "string", "The cue selected on the Timeline.", required: false)
        ] + TimelinePlayer.statusFields)
        func snapshot(_ id: String?) throws -> JSONRecord {
            var result = TimelinePlayer.shared.statusRecord()
            let shown = OtherMac.shared.timeline
            if OtherMac.shared.isRunning { result["playing"] = shown.playing; result["recording"] = shown.recording }
            result["open"] = SlideViewSettings.shared.showsTimeline
            result["zoom"] = zoom
            result["points_per_second"] = pointsPerSecond
            result["selected_cue_id"] = selectedCueID
            let item: ServiceItem?
            if let id {
                guard let found = store.service.items.first(where: { $0.id == id }) else { throw StudioError("Presentation not found: \(id).") }
                item = found
            } else {
                item = store.selectedItem
            }
            if let item {
                result.merge(item.timelineRecord(musicTracks: store.showSetup.audio.tracks, media: store.service.media,
                                                  timecodeFrames: TimecodeInput.shared.frameCount)) { _, new in new }
                result["playhead"] = shown.position(in: item)
                result["following_timecode"] = TimecodeInput.shared.followingItemID == item.id
            }
            return result
        }
        let target = CommandField("item_id", "string", "Presentation ID from get_service. Defaults to the selected presentation.", required: false)
        store.registerNativeTool(name: "get_timeline", description: "Read a presentation's timeline as the Timeline shows it: its Slides, Media, Audio and Actions tracks with each cue's time, its duration and loop, whether it follows timecode and from when, the playhead, whether it is playing or recording, the zoom and the selected cue.",
                                 inputs: CommandField.structure([target]), outputSchema: schema, readOnly: true) { args in
            try snapshot(args["item_id"] as? String)
        }
        store.registerNativeTool(name: "set_timeline_view", description: "Change how the Timeline is shown, without changing the timeline: its zoom, as the zoom slider does, or the selected cue, as clicking a cue does. Only the inputs given change.",
                                 inputs: CommandField.structure([
                                    CommandField("zoom", "number", "From 0 (the most time in view) to 1 (the closest).", required: false, min: 0, max: 1),
                                    CommandField("selected_cue_id", "string", "A cue from get_timeline, or empty to select none.", required: false)
                                 ]), outputSchema: schema) { [self] args in
            if let value = (args["zoom"] as? NSNumber)?.doubleValue {
                zoom = value
                defaults.set(value, forKey: "screens.timelineZoom")
            }
            if let id = args["selected_cue_id"] as? String {
                if id.isEmpty {
                    select(nil)
                } else {
                    guard store.selectedItem?.timing?.track(of: id) != nil else { throw StudioError("Choose a cue on the selected presentation's timeline, from get_timeline.") }
                    select(id)
                }
            }
            return try snapshot(nil)
        }
    }
}
