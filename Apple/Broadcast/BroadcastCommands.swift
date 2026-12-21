import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension BroadcastCoordinator {
    func registerBroadcastCommands(in store: StudioStore) {
        let noInput = CommandField.structure([])
        let microphoneAccess = CommandField("microphone_access", "string", "System permission to use a microphone or mixer input for broadcast audio.", choices: BroadcastMicrophone.Access.allCases.map(\.rawValue))
        let presetFields = [
            CommandField("output_id", "string", "Configured display ID. An empty saved ID follows the operator's selection at start."),
            CommandField("resolution", "string", "Video dimensions.", choices: FeedSize.allCases.map(\.rawValue)),
            CommandField("fps", schema: [
                "type": "integer", "description": "Frames per second.", "enum": BroadcastSettings.frameRates,
                "minimum": 24, "maximum": 60
            ]),
            CommandField("bitrate_kbps", "integer", "Target video bitrate in kilobits per second.", min: 500, max: 60000),
            CommandField(
                "audio_source", "string", "The stream's sound. program is Screens' mix in stereo: its music, videos and clips with every audio and video input that is on. microphone is only the Mac's own default sound input. none is silence.",
                choices: BroadcastAudioSource.allCases.map(\.rawValue)),
            CommandField("audio_level", "number", "How loud the stream and recording are, apart from the room. 1 is full.", min: 0, max: 1),
            CommandField("audio_delay_ms", "number", "Milliseconds the stream's sound waits, to line it up with the picture.", min: StreamSound.delayRange.lowerBound, max: StreamSound.delayRange.upperBound),
            CommandField("audio_left_channel", "integer", "The channel on the stream's left, from 1, or 0 for silence. With Screens' mix these are Screens channels.", min: 0, max: 16),
            CommandField("audio_right_channel", "integer", "The channel on the stream's right, from 1, or 0 for silence.", min: 0, max: 16),
            CommandField("reconnect", "boolean", "Retry a lost streaming connection automatically."),
            CommandField("ask_details", "boolean", "Start stream opens a sheet for the title and the other details each time. Off, it starts at once with the usual ones.")
        ]
        let patchFields = presetFields.map { CommandField($0.name, schema: $0.schema, required: false) }
        let settingsResult = CommandField.structure(presetFields)
        let recordingResult = CommandField.structure([
            CommandField("recording", "boolean", "Whether recording is running."),
            CommandField("file", "string", "Absolute local path to the MP4.")
        ])
        func fields(_ value: BroadcastSettings) -> JSONRecord {
            ["output_id": value.outputID, "resolution": value.resolution.rawValue, "fps": value.fps,
             "bitrate_kbps": value.kbps, "audio_source": value.source.rawValue, "reconnect": value.reconnect,
             "audio_level": value.audioLevel ?? 1, "audio_delay_ms": value.audioDelayMS ?? 0, "audio_left_channel": value.audioLeft ?? 1,
             "audio_right_channel": value.audioRight ?? 2, "ask_details": value.asksForDetails]
        }
        // Both the native controls and chatbot commands report failures on the Live page.
        func report<T>(_ action: () throws -> T) rethrows -> T {
            do {
                let result = try action()
                controlIssue = nil
                return result
            } catch {
                controlIssue = error.localizedDescription
                throw error
            }
        }
        func reportCapture(_ action: () async throws -> JSONRecord) async rethrows -> JSONRecord {
            do {
                let result = try await action()
                controlIssue = nil
                return result
            } catch {
                controlIssue = error.localizedDescription
                throw error
            }
        }
        store.registerNativeTool(
            name: "set_broadcast_settings",
            description: "Change Settings › Streaming: the display streamed and recorded, its picture, its sound, whether it reconnects and whether Start stream asks for the details. add_stream_destination and update_stream_destination set where it goes. While a stream or recording runs, only the sound level and delay can change.",
            inputs: CommandField.structure(patchFields), outputSchema: PresentationCommands.ack
        ) { [self] args in
            try report { try configure(args) }
            return ["ok": true]
        }
        store.registerNativeTool(
            name: "get_broadcast_settings", description: "Read Settings › Streaming: the display, picture and sound. list_stream_destinations reads where it goes, and get_youtube_status the usual title and details.",
            inputs: noInput, outputSchema: settingsResult, readOnly: true
        ) { [self] _ in
            fields(settings)
        }
        store.registerNativeTool(
            name: "get_broadcast_status",
            description:
                "Read stream health, local capture drops, send rate, encoder frame rate, retry count and recording status.",
            inputs: noInput, outputSchema: CommandField.structure([
                CommandField("state", "string", "Encoder and network health.", choices: BroadcastState.allCases.map(\.rawValue)),
                CommandField("configuring", "boolean", "Capture is changing state and the Record and Stream buttons are temporarily disabled."),
                CommandField("settings_editable", "boolean", "The source, encoding and destination controls are enabled."),
                microphoneAccess,
                CommandField("studio_issue", "string", "The message currently shown on the Live page, including a rejected edit, or empty."),
                CommandField("recording", "boolean", "Whether local recording is running."),
                CommandField("streaming", "boolean", "Whether transmission is connecting, active or retrying."),
                CommandField("dropped_frames", "integer", "Local capture frames missed or rejected.", min: 0),
                CommandField("encoded_fps", "integer", "Current streaming encoder rate in frames per second.", min: 0),
                CommandField("send_kbps", "integer", "Current streaming send rate in kilobits per second.", min: 0),
                CommandField("reconnect_attempts", "integer", "Retry attempts in this stream session.", min: 0),
                CommandField("output_id", "string", "Source display ID, or empty while idle."),
                CommandField("destinations", "array", "Each place the stream goes, with how its connection is.", items: CommandField.structure(StreamDestinations.recordFields)),
                CommandField("sound_levels", "array", "The left and right meters of the stream or recording, in dBFS.", items: ["type": "number"]),
                CommandField("share_picker_open", "boolean", "The native recording share picker is open."),
                CommandField("last_recording", "string", "Last finished MP4 path, or empty when unavailable."),
                CommandField("issue", "string", "Most recent capture or network problem, or empty.")
            ]), readOnly: true
        ) { [self] _ in statusRecord }
        store.registerNativeAsyncTool(
            name: "request_broadcast_microphone_access",
            description: "Ask the operator for system microphone permission before recording or streaming. This only requests permission. The operator makes the choice, and no capture starts.",
            inputs: noInput, outputSchema: CommandField.structure([microphoneAccess])
        ) { [self] _ in
            let access = await BroadcastMicrophone.requestAccess()
            objectWillChange.send()
            return ["microphone_access": access.rawValue]
        }
        store.registerNativeTool(name: "set_recording_share_picker", description: "Open the system share picker for the last completed recording or dismiss it. The operator chooses its recipient in the system sheet.",
                                 inputs: CommandField.structure([CommandField("open", "boolean", "Open or dismiss the system share picker.")]), outputSchema: PresentationCommands.ack) { [self] args in
            try report {
                if args["open"] as? Bool == true {
                    guard let url = lastFile else { throw StudioError("Finish a recording before sharing it.") }
                    try recordingShare.open(url)
                } else { recordingShare.close() }
            }
            return ["ok": true]
        }
        store.registerNativeTool(name: "show_recording_in_finder", description: "Show the last completed recording in the Mac's Finder or the iPad's Files app, as Show in Finder or Show in Files does on the Live page.",
                                 inputs: noInput, outputSchema: PresentationCommands.ack) { [self] _ in
            try report {
                guard let url = lastFile else { throw StudioError("Finish a recording before showing it in \(FilesApp.name).") }
                guard FileManager.default.fileExists(atPath: url.path) else { throw StudioError("That recording has moved or been deleted, so \(FilesApp.name) can't show it.") }
                #if os(macOS)
                NSWorkspace.shared.activateFileViewerSelecting([url])
                #else
                FilesApp.show(url)
                #endif
            }
            return ["ok": true]
        }
        store.registerNativeAsyncTool(
            name: "start_recording",
            description: "Start recording the display chosen in Settings › Streaming to an H.264 MP4 with stereo sound in Screens Recordings.", inputs: noInput,
            outputSchema: recordingResult
        ) { [self] _ in
            try await reportCapture {
                try await startRecording()
            }
        }
        store.registerNativeAsyncTool(
            name: "stop_recording", description: "Finish the MP4 and return its local path.", inputs: noInput,
            outputSchema: recordingResult
        ) { [self] _ in try await reportCapture { try await stopRecording() } }
        store.registerNativeAsyncTool(
            name: "start_stream",
            description:
                "Start streaming to every destination that is on (list_stream_destinations), without opening a sheet. On YouTube it uses the broadcast scheduled for about now, or makes one from the usual details, a saved stream setup or the broadcast given. Poll get_broadcast_status to see when video is live.",
            inputs: CommandField.structure([
                CommandField("setup_id", "string", "A saved stream setup from list_stream_setups to use for YouTube.", required: false),
                CommandField("broadcast_id", "string", "A broadcast already on YouTube, from list_youtube_broadcasts, to stream to instead of making one.", required: false)
            ]), outputSchema: CommandField.structure([
                CommandField("streaming", "boolean", "Whether the network session was started."),
                CommandField("status", "string", "Initial stream state.", choices: [BroadcastState.connecting.rawValue])
            ])
        ) { [self] args in
            try await reportCapture {
                try await StreamStart.start(setupID: args["setup_id"] as? String, broadcastID: args["broadcast_id"] as? String, in: store)
            }
        }
        store.registerNativeTool(
            name: "stop_stream", description: "End streaming and cancel pending reconnects, and end the broadcast on YouTube when that is where it went. Local recording continues.",
            inputs: noInput, outputSchema: PresentationCommands.ack
        ) { [self] _ in
            stopStream()
            controlIssue = nil
            return ["ok": true]
        }
    }
}
