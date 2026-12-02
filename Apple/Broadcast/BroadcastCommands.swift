import Foundation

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
                "audio_source", "string", "Send the display’s audio clips, the system input, or silence.",
                choices: BroadcastAudioSource.allCases.map(\.rawValue)),
            CommandField("reconnect", "boolean", "Retry a lost streaming connection automatically."),
            CommandField("server", "string", "RTMP or RTMPS server address without a stream key.")
        ]
        let patchFields = presetFields.map { CommandField($0.name, schema: $0.schema, required: false) } + [
            CommandField(
                "stream_key", "string", "Private stream key. Write only, retained in memory for this session.", required: false)
        ]
        let settingsResult = CommandField.structure(presetFields + [
            CommandField("has_stream_key", "boolean", "Whether a stream key is set for this session.")
        ])
        let recordingResult = CommandField.structure([
            CommandField("recording", "boolean", "Whether recording is running."),
            CommandField("file", "string", "Absolute local path to the MP4.")
        ])
        func fields(_ value: BroadcastSettings) -> JSONRecord {
            ["output_id": value.outputID, "resolution": value.resolution.rawValue, "fps": value.fps,
             "bitrate_kbps": value.kbps, "audio_source": value.source.rawValue, "reconnect": value.reconnect, "server": value.server]
        }
        // Both the native controls and chatbot commands report failures in Broadcast Studio.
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
        func draftRecord() -> JSONRecord {
            fields(draft).merging(["has_stream_key": !draftKey.isEmpty]) { _, value in value }
        }
        store.registerNativeTool(name: "get_broadcast_draft", description: "Read the encoding and destination fields visible in Broadcast Studio before Save. Stream keys are write-only.",
                                 inputs: noInput, outputSchema: settingsResult, readOnly: true) { _ in draftRecord() }
        store.registerNativeTool(name: "set_broadcast_draft", description: "Edit the visible Broadcast Studio fields without saving, recording or streaming.",
                                 inputs: CommandField.structure(patchFields), outputSchema: settingsResult) { [self] args in
            try report { try editDraft(args) }
            return draftRecord()
        }
        func saveDraft() throws {
            var args = fields(draft)
            // A key belongs to the saved destination unless the operator supplies a replacement.
            if let preparedKey { args["stream_key"] = preparedKey }
            try configure(args)
        }
        store.registerNativeTool(name: "save_broadcast_draft", description: "Validate and save the prepared Broadcast Studio settings without starting capture.",
                                 inputs: noInput, outputSchema: settingsResult) { _ in
            try report { try saveDraft() }
            return draftRecord()
        }
        store.registerNativeTool(
            name: "set_broadcast_settings",
            description: "Configure the source display, resolution, audio, retry, bitrate and ingest destination while idle.",
            inputs: CommandField.structure(patchFields), outputSchema: PresentationCommands.ack
        ) { [self] args in
            try report { try configure(args) }
            return ["ok": true]
        }
        store.registerNativeTool(
            name: "get_broadcast_settings", description: "Read the saved broadcast preset and whether a key is set.",
            inputs: noInput, outputSchema: settingsResult, readOnly: true
        ) { [self] _ in
            fields(settings).merging(["has_stream_key": !key.isEmpty]) { _, value in value }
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
                CommandField("studio_issue", "string", "The message currently shown in Broadcast Studio, including a rejected edit, or empty."),
                CommandField("recording", "boolean", "Whether local recording is running."),
                CommandField("streaming", "boolean", "Whether transmission is connecting, active or retrying."),
                CommandField("dropped_frames", "integer", "Local capture frames missed or rejected.", min: 0),
                CommandField("encoded_fps", "integer", "Current streaming encoder rate in frames per second.", min: 0),
                CommandField("send_kbps", "integer", "Current streaming send rate in kilobits per second.", min: 0),
                CommandField("reconnect_attempts", "integer", "Retry attempts in this stream session.", min: 0),
                CommandField("output_id", "string", "Source display ID, or empty while idle."),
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
        store.registerNativeAsyncTool(
            name: "start_recording",
            description: "Apply prepared settings and start recording the configured output to an H.264 MP4 in Screens Recordings.", inputs: noInput,
            outputSchema: recordingResult
        ) { [self] _ in
            try await reportCapture {
                if !busy && hasPreparedSettings { try saveDraft() }
                return try await startRecording()
            }
        }
        store.registerNativeAsyncTool(
            name: "stop_recording", description: "Finish the MP4 and return its local path.", inputs: noInput,
            outputSchema: recordingResult
        ) { [self] _ in try await reportCapture { try await stopRecording() } }
        store.registerNativeAsyncTool(
            name: "start_stream",
            description:
                "Apply prepared settings and publish the configured output to its streaming destination. Poll get_broadcast_status to see when video is live.",
            inputs: noInput, outputSchema: CommandField.structure([
                CommandField("streaming", "boolean", "Whether the network session was started."),
                CommandField("status", "string", "Initial stream state.", choices: [BroadcastState.connecting.rawValue])
            ])
        ) { [self] _ in
            try await reportCapture {
                if !busy && hasPreparedSettings { try saveDraft() }
                return try await startStream()
            }
        }
        store.registerNativeTool(
            name: "stop_stream", description: "End streaming and cancel pending reconnects. Local recording continues.",
            inputs: noInput, outputSchema: PresentationCommands.ack
        ) { [self] _ in
            stopStream()
            controlIssue = nil
            return ["ok": true]
        }
    }
}
