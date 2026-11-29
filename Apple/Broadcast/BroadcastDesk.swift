import SwiftUI

struct BroadcastBadge: View {
    @ObservedObject private var coordinator = BroadcastCoordinator.shared
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(coordinator.state.tint).frame(width: 7, height: 7)
                .operatorFeedback(for: coordinator.state)
            Text(coordinator.state == .offline ? "Broadcast" : coordinator.state.rawValue)
            if coordinator.recording { Label("REC", systemImage: "record.circle.fill").foregroundStyle(Desk.live) }
        }.font(.system(size: 11, weight: .semibold)).fixedSize()
    }
}

struct BroadcastDesk: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var broadcast = BroadcastCoordinator.shared
    private var preset: BroadcastSettings { broadcast.draft }
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    Image(systemName: "antenna.radiowaves.left.and.right").font(.title).foregroundStyle(Desk.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Broadcast Studio").font(.title2.bold())
                        Text("Stream and record one display.").font(.subheadline).foregroundStyle(Desk.secondary)
                    }
                    Spacer()
                    BroadcastBadge()
                }
                if let output = store.outputs.first(where: { $0.id == preset.outputID }) {
                    LiveProgramView(output: output)
                        .frame(maxWidth: 520)
                        .overlay(alignment: .topLeading) {
                            Label(output.name, systemImage: "display").font(.caption.bold()).padding(6).background(
                                .black.opacity(0.65))
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                }
                HStack(spacing: 16) {
                    metric("Send rate", "\(broadcast.sentKbps) kb/s")
                    metric("Encoded", "\(broadcast.encodedFPS) fps")
                    metric("Capture drops", String(broadcast.dropped))
                    if broadcast.attempts > 0 { metric("Retries", String(broadcast.attempts)) }
                }
                DeskRule()
                VStack(alignment: .leading, spacing: 12) {
                    Text("Source & encoding").font(.headline)
                    Picker("Display", selection: draftField("output_id", preset.outputID)) {
                        ForEach(store.outputs) { Text($0.name).tag($0.id) }
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 18) {
                            sizePicker
                            fpsPicker
                        }
                        VStack(alignment: .leading) {
                            sizePicker
                            fpsPicker
                        }
                    }
                    Stepper("Bitrate   \(preset.kbps) kb/s", value: draftField("bitrate_kbps", preset.kbps), in: 500...60000, step: 500)
                    Picker("Audio", selection: draftField("audio_source", preset.source.rawValue)) {
                        ForEach(BroadcastAudioSource.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                    }
                    DeskRule().padding(.vertical, 4)
                    Text("Streaming destination").font(.headline)
                    TextField("RTMPS server address", text: draftField("server", preset.server)).textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Streaming server").autocorrectionDisabled()
                    SecureField("Stream key", text: draftField("stream_key", broadcast.draftKey)).textFieldStyle(.roundedBorder)
                    Toggle("Reconnect automatically", isOn: draftField("reconnect", preset.reconnect))
                    Button("Save settings") { do { try save() } catch { problem = error.localizedDescription } }
                        .buttonStyle(DeskControl())
                }.disabled(broadcast.busy)
                if let error = problem ?? broadcast.issue {
                    Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(Desk.live)
                }
                if let file = broadcast.lastFile {
                    Button {
                        do { try store.perform("set_recording_share_picker", ["open": true]); problem = nil }
                        catch { problem = error.localizedDescription }
                    } label: { Label("Share recording", systemImage: "square.and.arrow.up") }.buttonStyle(DeskControl())
                    Text(file.lastPathComponent).font(.caption.monospaced()).foregroundStyle(Desk.secondary)
                }
            }.padding(22).frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button {
                    action(broadcast.recording ? "stop_recording" : "start_recording")
                } label: {
                    Label(
                        broadcast.recording ? "Stop recording" : "Record",
                        systemImage: broadcast.recording ? "stop.circle.fill" : "record.circle")
                }.buttonStyle(DeskControl())
                Spacer()
                Button {
                    action(broadcast.streaming ? "stop_stream" : "start_stream")
                } label: {
                    Label(broadcast.streaming ? "End stream" : "Start stream", systemImage: "dot.radiowaves.left.and.right")
                }.buttonStyle(DeskControl(primary: true))
            }.padding(12).background(Desk.panel).disabled(broadcast.configuring)
        }
    }

    private func draftField<Value>(_ key: String, _ current: Value) -> Binding<Value> {
        Binding(get: { current }, set: { value in
            do { try store.perform("set_broadcast_draft", [key: value]); problem = nil }
            catch { problem = error.localizedDescription }
        })
    }
    private var sizePicker: some View {
        Picker("Resolution", selection: draftField("resolution", preset.resolution.rawValue)) {
            ForEach(FeedSize.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
        }
    }
    private var fpsPicker: some View {
        Picker("Frame rate", selection: draftField("fps", preset.fps)) { ForEach(BroadcastSettings.frameRates, id: \.self) { Text("\($0) fps").tag($0) } }
    }
    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(Desk.secondary)
            Text(value).font(.system(.body, design: .monospaced).weight(.semibold))
        }
    }
    private func save() throws {
        try store.perform("save_broadcast_draft")
        problem = nil
    }
    private func action(_ name: String) {
        Task { @MainActor in
            do {
                _ = try await store.performAsync(name)
                problem = nil
            } catch { problem = error.localizedDescription }
        }
    }
}
