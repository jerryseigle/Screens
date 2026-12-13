import Foundation

/// What is live on another Mac while this one runs it. Images and videos come without their bytes and are filled in
/// from this Mac's copy of the library.
struct ElsewhereShow: Codable, Equatable {
    struct Output: Codable, Equatable {
        var id: String
        var live: LiveCue?
        var channels: OutputChannels?
        var announcementPlayback: ServicePlaybackPosition?
    }

    struct Advance: Codable, Equatable {
        var outputIDs: [String]
        var slideID: String
        var date: Date
    }

    var outputs: [Output] = []
    var servicePlayback: ServicePlaybackPosition?
    var showLive: ShowLive?
    var activeLookID: String?
    /// When timed slides there move on by themselves.
    var advances: [Advance] = []

    /// This Mac's library with the other Mac's live state in it, for the operator's views.
    func shown(in session: StudioSession) -> StudioSession {
        var copy = session.persisted()
        copy.servicePlayback = servicePlayback
        copy.showLive = showLive
        copy.activeLookPresetID = activeLookID
        for index in copy.outputs.indices {
            guard let there = outputs.first(where: { $0.id == copy.outputs[index].id }) else { continue }
            copy.outputs[index].live = there.live
            copy.outputs[index].channels = there.channels
            copy.outputs[index].announcementPlayback = there.announcementPlayback
        }
        return copy
    }

    /// Changes every image and video it carries, to leave bytes out or fill them in.
    mutating func changeMedia(_ change: (inout MediaAsset) -> Void) {
        func cue(_ cue: inout LiveCue?) {
            guard cue != nil else { return }
            if cue?.backgroundMedia != nil { change(&cue!.backgroundMedia!) }
            for index in (cue?.objectMedia ?? []).indices { change(&cue!.objectMedia![index]) }
        }
        for index in outputs.indices {
            cue(&outputs[index].live)
            guard outputs[index].channels != nil else { continue }
            cue(&outputs[index].channels!.media)
            cue(&outputs[index].channels!.announcement)
            cue(&outputs[index].channels!.video)
            if outputs[index].channels!.overlayImage != nil { change(&outputs[index].channels!.overlayImage!) }
            for overlay in (outputs[index].channels!.overlays ?? []).indices {
                for media in outputs[index].channels!.overlays![overlay].media.indices { change(&outputs[index].channels!.overlays![overlay].media[media]) }
            }
        }
    }
}

extension StudioSession {
    /// What is live here, to show on a Mac that is running this one: without the bytes of images and videos, unless it stays here.
    func elsewhereShow(advances: [ElsewhereShow.Advance], withMedia: Bool = false) -> ElsewhereShow {
        var show = ElsewhereShow(outputs: outputs.map { .init(id: $0.id, live: $0.live, channels: $0.channels, announcementPlayback: $0.announcementPlayback) },
                                 servicePlayback: servicePlayback, showLive: showLive, activeLookID: activeLookPresetID, advances: advances)
        if !withMedia { show.changeMedia { $0.data = Data(); $0.path = nil; $0.cloudMissing = nil } }
        return show
    }

    /// Keeps everything else and takes what is live from another copy.
    mutating func takeLive(from session: StudioSession) {
        servicePlayback = session.servicePlayback
        showLive = session.showLive
        for index in outputs.indices {
            let own = session.outputs.first { $0.id == outputs[index].id }
            outputs[index].live = own?.live
            outputs[index].channels = own?.channels
            outputs[index].announcementPlayback = own?.announcementPlayback
        }
    }
}

/// Runs live commands on another Mac while the operator is running it from here.
@MainActor
protocol ElsewhereRunner: AnyObject {
    /// The command belongs to the other Mac's service rather than this Mac's library or windows.
    func handles(_ name: String, _ args: JSONRecord) -> Bool
    /// Sends it without waiting. A failure that comes back later is shown to the operator.
    func send(_ name: String, _ args: JSONRecord) throws
    func run(_ name: String, _ args: JSONRecord) async throws -> JSONRecord
}

/// Work that always belongs to this Mac, whichever Mac the operator is running: its automation, timelines, band
/// following, and commands another computer sent here.
enum ThisMac {
    @TaskLocal static var only = false
}

/// The commands that run a service. They go to the Mac being run; everything else (editing, settings, windows) stays
/// on this one and syncs through the workspace. The other Mac accepts only these.
enum ElsewhereCommands {
    /// They act on the service that is open, so the other Mac opens the same one first.
    static let inService: Set<String> = [
        "take_service_slide", "step_service_playback", "next_slide", "previous_slide", "show_slide", "route_outputs", "go_to_section", "call_section",
        "step_slide_build", "show_media", "play_service_media", "show_output_text", "show_output_overlay_image", "show_output_slide_channel",
        "show_service_text", "show_service_overlay_image", "show_service_slide_channel", "play_timeline", "rewind_timeline", "set_timeline_playhead", "set_timeline_recording",
    ]

    static let names: Set<String> = inService.union([
        "clear_output", "clear_output_channel", "clear_service_layers", "clear_every_display", "clear_to_logo", "apply_look_preset",
        "start_timer", "stop_timer", "toggle_timer", "reset_timer", "adjust_timer",
        "show_message", "show_quick_message", "hide_message", "show_stage_message", "hide_stage_message", "show_text_slide",
        "show_overlay", "hide_overlay", "toggle_overlay", "run_macro", "stop_macros",
        "show_video_input", "play_live_background", "update_audio_input", "set_test_pattern",
        "play_music_playlist", "play_music_track", "pause_music", "resume_music", "stop_music", "skip_music", "seek_music",
        "next_music_track", "previous_music_track", "fade_out_music", "set_music_level", "stop_timeline",
        "start_recording", "stop_recording", "start_stream", "stop_stream",
    ])

    /// These stay on this Mac while the chosen one is off: its own music, and stopping what it does.
    static let alwaysHere: Set<String> = [
        "play_music_playlist", "play_music_track", "pause_music", "resume_music", "stop_music", "skip_music", "seek_music",
        "next_music_track", "previous_music_track", "fade_out_music", "set_music_level", "stop_macros", "stop_timeline", "stop_recording", "stop_stream",
    ]
    /// These need the equipment of the Mac they run on, so they can't be tried while it is off.
    static let needEquipment: Set<String> = ["show_video_input", "play_live_background"]

    /// Whether a command may run on the Mac being run. An audio input can be turned on, off, up or down from elsewhere;
    /// its name and sound device are set up at that Mac.
    static func allows(_ name: String, _ args: JSONRecord) -> Bool {
        if name == "update_audio_input" { return Set(args.keys).isSubset(of: ["audio_input_id", "mode", "level_db"]) }
        return names.contains(name)
    }
}
