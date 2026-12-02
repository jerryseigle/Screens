import SwiftUI

struct BroadcastBadge: View {
    @ObservedObject private var coordinator = BroadcastCoordinator.shared
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(coordinator.state.tint).frame(width: 7, height: 7)
                .operatorFeedback(for: coordinator.state)
            Text(coordinator.state == .offline ? "Offline" : coordinator.state.rawValue)
            if coordinator.recording { Label("REC", systemImage: "record.circle.fill").foregroundStyle(Desk.live) }
        }
        .font(Desk.font(size: 11, weight: .semibold))
        .padding(.horizontal, 10).frame(height: 26)
        .background(.white.opacity(0.07), in: Capsule())
        .overlay { Capsule().strokeBorder(Desk.edge.opacity(0.7), lineWidth: 1) }
        .fixedSize()
    }
}

struct BroadcastDesk: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var broadcast = BroadcastCoordinator.shared
    @Environment(\.deskClose) private var deskClose
    private var preset: BroadcastSettings { broadcast.draft }

    var body: some View {
        VStack(spacing: 0) {
            DeskHeading(title: "Broadcast Studio", symbol: "antenna.radiowaves.left.and.right",
                        detail: "Stream and record one display.", done: { deskClose?() }) {
                BroadcastBadge()
            }
            DeskPageColumn(maxWidth: 760, spacing: 16) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        program.frame(minWidth: 320)
                        metrics(vertical: true).frame(width: 170)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        program
                        metrics(vertical: false)
                    }
                }
                if let error = broadcast.displayedIssue {
                    Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(Desk.live)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .deskCard(padding: 12, highlight: Desk.live)
                }
                if let file = broadcast.lastFile {
                    HStack(spacing: 10) {
                        Image(systemName: "film").foregroundStyle(Desk.secondary)
                        Text(file.lastPathComponent).font(Desk.font(size: 12, design: .monospaced)).foregroundStyle(Desk.secondary).lineLimit(1)
                        Spacer()
                        Button {
                            do { try store.perform("set_recording_share_picker", ["open": true]) }
                            catch { broadcast.controlIssue = error.localizedDescription }
                        } label: { Label("Share recording", systemImage: "square.and.arrow.up") }.buttonStyle(DeskControl())
                    }.deskCard(padding: 12)
                }
                Group {
                    DeskSection(title: "Source & encoding") {
                        VStack(spacing: 0) {
                            row("Display") {
                                Picker("Display", selection: draftField("output_id", preset.outputID)) {
                                    ForEach(store.outputs) { Text($0.name).tag($0.id) }
                                }.labelsHidden().fixedSize()
                            }
                            rowRule
                            row("Resolution") { sizePicker.labelsHidden().fixedSize() }
                            rowRule
                            row("Frame rate") { fpsPicker.labelsHidden().fixedSize() }
                            rowRule
                            row("Bitrate") {
                                Stepper("\(preset.kbps) kb/s", value: draftField("bitrate_kbps", preset.kbps), in: 500...60000, step: 500)
                                    .monospacedDigit().fixedSize()
                                    .accessibilityLabel("Bitrate").accessibilityValue("\(preset.kbps) kb/s")
                            }
                            rowRule
                            row("Audio") {
                                Picker("Audio", selection: draftField("audio_source", preset.source.rawValue)) {
                                    ForEach(BroadcastAudioSource.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                                }.labelsHidden().fixedSize()
                            }
                            if preset.source == .microphone && BroadcastMicrophone.access == .notDetermined {
                                rowRule
                                row("Microphone access") {
                                    Button("Request access") { action("request_broadcast_microphone_access") }
                                        .buttonStyle(DeskControl())
                                }
                            }
                        }.deskCard(padding: 0)
                    }
                    DeskSection(title: "Streaming destination") {
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("RTMPS server address", text: draftField("server", preset.server)).textFieldStyle(.roundedBorder)
                                .accessibilityLabel("Streaming server").autocorrectionDisabled()
                            SecureField("Stream key", text: draftField("stream_key", broadcast.draftKey)).textFieldStyle(.roundedBorder)
                            HStack {
                                Toggle("Reconnect automatically", isOn: draftField("reconnect", preset.reconnect))
                                    .toggleStyle(.switch).controlSize(.small)
                                Spacer()
                                Button("Save settings") {
                                    do { try store.perform("save_broadcast_draft") }
                                    catch { broadcast.controlIssue = error.localizedDescription }
                                }
                                    .buttonStyle(DeskControl())
                            }
                        }.deskCard(padding: 14)
                    }
                    ExtraDestinationsSection(store: store)
                }.disabled(broadcast.busy)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack {
                    Button {
                        action(broadcast.recording ? "stop_recording" : "start_recording")
                    } label: {
                        Label(
                            broadcast.recording ? "Stop recording" : "Record",
                            systemImage: broadcast.recording ? "stop.circle.fill" : "record.circle")
                    }.buttonStyle(DeskControl(floating: true))
                    Spacer()
                    Button {
                        action(broadcast.streaming ? "stop_stream" : "start_stream")
                    } label: {
                        Label(broadcast.streaming ? "End stream" : "Start stream", systemImage: "dot.radiowaves.left.and.right")
                    }.buttonStyle(DeskControl(primary: true))
                }
                .padding(.horizontal, 10).frame(height: 46)
                .deskGlass(in: Capsule())
                .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, Desk.panelInset)
                .disabled(broadcast.configuring)
            }
        }
    }

    @ViewBuilder private var program: some View {
        if let output = store.outputs.first(where: { $0.id == preset.outputID }) {
            Color.black.aspectRatio(16.0 / 9, contentMode: .fit)
                .overlay { OutputSurface(output: output) }
                .deskPreviewFrame(ring: broadcast.streaming ? Desk.live : nil, emphasized: broadcast.streaming,
                                  radius: min(Desk.cardRadius, 12))
                .overlay(alignment: .topLeading) {
                    Label(output.name, systemImage: "display").font(Desk.font(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.black.opacity(0.66), in: Capsule()).padding(9)
                }
        }
    }

    @ViewBuilder private func metrics(vertical: Bool) -> some View {
        let values = Group {
            metric("Send rate", "\(broadcast.sentKbps)", unit: "kb/s")
            metric("Encoded", "\(broadcast.encodedFPS)", unit: "fps")
            metric("Capture drops", String(broadcast.dropped), unit: nil)
            if broadcast.attempts > 0 { metric("Retries", String(broadcast.attempts), unit: nil) }
        }
        if vertical { VStack(spacing: 8) { values } } else { HStack(spacing: 8) { values } }
    }

    private var rowRule: some View { DeskRule().padding(.leading, 14) }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title).font(Desk.font(size: 12.5, weight: .medium))
            Spacer(minLength: 12)
            content()
        }.padding(.horizontal, 14).frame(minHeight: 40)
    }

    private func draftField<Value>(_ key: String, _ current: Value) -> Binding<Value> {
        Binding(get: { current }, set: { value in
            do { try store.perform("set_broadcast_draft", [key: value]) }
            catch { broadcast.controlIssue = error.localizedDescription }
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
    private func metric(_ label: String, _ value: String, unit: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(Desk.font(size: 10.5, weight: .medium)).foregroundStyle(Desk.secondary).lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(Desk.font(size: 19, weight: .semibold)).monospacedDigit()
                if let unit { Text(unit).font(Desk.font(size: 10.5, weight: .medium)).foregroundStyle(Desk.quiet) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .deskCard(padding: 11)
        .accessibilityElement(children: .combine)
    }
    private func action(_ name: String) {
        Task { @MainActor in
            do { _ = try await store.performAsync(name) }
            catch { broadcast.controlIssue = error.localizedDescription }
        }
    }
}


/// Extra places the stream also goes to, managed beside the main destination.
struct ExtraDestinationsSection: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var extra = ExtraDestinations.shared
    @ObservedObject private var choices = ScreenChoices.shared
    private var name: String { choices.field("broadcast", "destination_name") }
    private var server: String { choices.field("broadcast", "destination_server") }
    /// The stream key is a secret, so it stays on screen only; add_stream_destination takes it directly.
    @State private var key = ""
    private var issue: String { choices.notice("broadcast") }

    private func type(_ field: String) -> Binding<String> {
        Binding(get: { choices.field("broadcast", field) }, set: { value in _ = try? store.perform("set_page_fields", ["page": "broadcast", "values": [field: value]]) })
    }

    var body: some View {
        DeskSection(title: "Also stream to", detail: "Each destination gets the same picture and sound, and reconnects on its own") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(extra.destinations) { destination in
                    HStack {
                        Toggle("", isOn: Binding(get: { destination.enabled }, set: { value in
                            _ = try? store.perform("update_stream_destination", ["destination_id": destination.id, "enabled": value])
                        })).labelsHidden().toggleStyle(.switch).controlSize(.small)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(destination.name).font(Desk.font(size: 12.5, weight: .semibold))
                            Text(destination.server).font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary).lineLimit(1)
                        }
                        Spacer()
                        DeskPill(text: extra.status[destination.id] ?? "Off", color: extra.status[destination.id] == "Live" ? Desk.live : Desk.quiet)
                        Button { _ = try? store.perform("remove_stream_destination", ["destination_id": destination.id]) } label: { Image(systemName: "trash") }
                            .buttonStyle(DeskIconButton(tint: Desk.live)).deskIcon("Remove " + destination.name)
                    }
                }
                HStack {
                    TextField("Name", text: type("destination_name")).textFieldStyle(.roundedBorder).frame(width: 110)
                    TextField("rtmps://server", text: type("destination_server")).textFieldStyle(.roundedBorder)
                    SecureField("Stream key", text: $key).textFieldStyle(.roundedBorder).frame(width: 150)
                    Button("Add") {
                        do {
                            try store.perform("add_stream_destination", ["name": name.isEmpty ? "Destination" : name, "server": server, "key": key])
                            try store.perform("set_page_fields", ["page": "broadcast", "values": ["destination_name": "", "destination_server": ""]])
                            key = ""; choices.report("broadcast", "")
                        } catch { choices.report("broadcast", error.localizedDescription) }
                    }.buttonStyle(DeskControl()).disabled(server.isEmpty || key.isEmpty)
                }
                if !issue.isEmpty { Text(issue).font(Desk.font(size: 11)).foregroundStyle(Desk.live) }
            }.deskCard(padding: 14)
        }
    }
}
