import SwiftUI

struct BroadcastBadge: View {
    @ObservedObject private var coordinator = BroadcastCoordinator.shared
    @ObservedObject private var other = OtherMac.shared
    var body: some View {
        let state = other.broadcastState
        HStack(spacing: 6) {
            Circle().fill(state.tint).frame(width: 7, height: 7)
                .operatorFeedback(for: state)
            Text(state == .offline ? "Offline" : state.rawValue)
            if other.recording { Label("REC", systemImage: "record.circle.fill").foregroundStyle(Desk.live) }
        }
        .font(Desk.font(size: 11, weight: .semibold))
        .padding(.horizontal, 10).frame(height: 26)
        .background(.white.opacity(0.07), in: Capsule())
        .overlay { Capsule().strokeBorder(Desk.edge.opacity(0.7), lineWidth: 1) }
        .fixedSize()
    }
}

/// The Live page: the display being streamed or recorded, how it is going, and the stream's chat. What it is set to do
/// is in Settings › Streaming.
struct BroadcastDesk: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var broadcast = BroadcastCoordinator.shared
    @ObservedObject private var youTube = YouTubeLive.shared
    @ObservedObject private var account = YouTubeAccount.shared
    @ObservedObject private var other = OtherMac.shared
    @Environment(\.deskClose) private var deskClose
    private var settings: BroadcastSettings { broadcast.current }
    private var toYouTube: Bool { settings.destination == .youTube }

    var body: some View {
        VStack(spacing: 0) {
            DeskHeading(title: "Live", symbol: "antenna.radiowaves.left.and.right",
                        detail: "Stream and record one display.", done: { deskClose?() }) {
                BroadcastBadge()
            }
            DeskPageColumn(maxWidth: 760, spacing: 16) {
                if let mac = other.mac, other.isRunning {
                    program.frame(maxWidth: 520)
                    Text("Record and Start stream run on \(mac.name), with the settings made there.")
                        .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary)
                } else { studio }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { actionBar }
        }
        .sheet(isPresented: sheet(.start)) { StreamStartSheet(store: store) }
        .alert("End the stream?", isPresented: sheet(.end)) {
            Button("End Stream", role: .destructive) { action("stop_stream") }
            Button("Keep Streaming", role: .cancel) {}
        } message: {
            Text("This ends it on YouTube for everyone watching. An ended stream can't be started again.")
        }
    }

    private func sheet(_ kind: YouTubeLive.Sheet) -> Binding<Bool> {
        Binding(get: { youTube.sheet == kind }, set: { if !$0, youTube.sheet == kind { run("set_stream_sheet", ["sheet": "none"]) } })
    }

    private var actionBar: some View {
        HStack {
            Button {
                action(other.recording ? "stop_recording" : "start_recording")
            } label: {
                Label(
                    other.recording ? "Stop recording" : "Record",
                    systemImage: other.recording ? "stop.circle.fill" : "record.circle")
            }.buttonStyle(DeskControl(floating: true))
            Spacer()
            Button(action: streamPressed) {
                Label(other.streaming ? "End stream" : startTitle, systemImage: "dot.radiowaves.left.and.right")
            }.buttonStyle(DeskControl(primary: true))
        }
        .padding(.horizontal, 10).frame(height: 46)
        .deskGlass(in: Capsule())
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, Desk.panelInset)
        .disabled(broadcast.configuring || youTube.phase == .preparing || youTube.phase == .ending)
    }

    private var startTitle: String { toYouTube && !other.isRunning ? "Start stream…" : "Start stream" }

    /// YouTube asks about the stream before it starts, and ending one there can't be undone, so both open a sheet.
    private func streamPressed() {
        if other.isRunning { action(other.streaming ? "stop_stream" : "start_stream"); return }
        if broadcast.streaming {
            if youTube.phase == .idle { action("stop_stream") } else { run("set_stream_sheet", ["sheet": "end"]) }
        } else if toYouTube {
            if account.signedIn { run("set_stream_sheet", ["sheet": "start"]) } else { openSettings() }
        } else { action("start_stream") }
    }

    /// This Mac's own stream and recording: the picture, how it is going, YouTube and its chat.
    @ViewBuilder private var studio: some View {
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
        if let left = youTube.unfinished { unfinished(left.broadcast) }
        if youTube.phase != .idle { onYouTube }
        if youTube.chatID != nil { chat }
        if let file = broadcast.lastFile {
            RecordingRow(file: file, share: broadcast.recordingShare, run: run)
        }
        summary
    }

    /// What Start stream will do, with the way to change it.
    private var summary: some View {
        DeskSection(title: "This stream") {
            VStack(spacing: 4) {
                SettingRow(title: "Goes to", detail: destinationText) {
                    Button("Set up…", action: openSettings).buttonStyle(DeskControl())
                }
                DeskRule()
                SettingRow(title: "Picture and sound",
                           detail: "\(settings.resolution.rawValue), \(settings.fps) fps, \(settings.source == .none ? "no sound" : settings.source == .program ? "Screens' mix in stereo" : "the Mac's microphone")") { EmptyView() }
            }.deskCard()
        }
    }

    private var destinationText: String {
        let extra = ExtraDestinations.shared.destinations.filter(\.enabled).count
        let more = extra == 0 ? "" : extra == 1 ? ", and 1 more place" : ", and \(extra) more places"
        guard toYouTube else { return (settings.server.isEmpty ? "No server yet" : settings.server) + more }
        guard account.signedIn, let channel = account.channel else { return account.expired ? "Your YouTube sign-in has ended. Sign in again." : "YouTube. Sign in to your channel first." }
        return channel.title + " on YouTube" + more
    }

    // MARK: YouTube

    private var onYouTube: some View {
        DeskSection(title: youTube.phase == .preparing ? youTube.details.filled().title : youTube.running?.broadcast.title ?? "YouTube", detail: youTube.phase == .starting ? "It usually takes a few seconds once the picture arrives." : nil) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    DeskPill(text: youTube.phase.title, color: youTube.phase == .live ? Desk.live : Desk.secondary)
                    if let viewers = youTube.viewers {
                        Label("\(viewers) watching", systemImage: "eye").font(Desk.font(size: 12)).foregroundStyle(Desk.secondary)
                    }
                    Spacer()
                    if youTube.phase != .preparing, youTube.running != nil {
                        Button("Watch page") { run("open_youtube_page", ["page": "watch"]) }.buttonStyle(DeskControl())
                        Button("YouTube Studio") { run("open_youtube_page", ["page": "studio"]) }.buttonStyle(DeskControl())
                    }
                }
                if !youTube.note.isEmpty {
                    Label(youTube.note, systemImage: "info.circle").font(Desk.font(size: 12)).foregroundStyle(Desk.secondary)
                }
            }.deskCard(padding: 14)
        }
    }

    /// A stream that stopped without ending on YouTube, such as after the Mac lost power.
    private func unfinished(_ broadcast: YouTubeAPI.Broadcast) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle").foregroundStyle(Desk.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("“\(broadcast.title)” may still be open on YouTube").font(Desk.font(size: 12.5, weight: .semibold))
                Text(youTube.note.isEmpty ? "Go on with the same stream, or end it there." : youTube.note).font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
            }
            Spacer()
            Button("End on YouTube") { action("finish_youtube_broadcast") }.buttonStyle(DeskControl())
            Button("Continue stream") { action("start_stream", ["broadcast_id": broadcast.id]) }.buttonStyle(DeskControl())
        }.deskCard(padding: 12)
    }

    private var chat: some View {
        DeskSection(title: "Chat", detail: youTube.chatWindowOpen ? "Open in its own window." : nil) {
            if !youTube.chatWindowOpen {
                VStack(spacing: 0) {
                    StreamChatView(store: store).frame(height: 420)
                    #if os(macOS)
                    HStack {
                        Spacer()
                        Button { run("set_stream_chat_window", ["open": true]) } label: { Label("Open in a window", systemImage: "macwindow.on.rectangle") }
                            .buttonStyle(DeskControl())
                    }.padding(.top, 10)
                    #endif
                }.deskCard(padding: 12)
            }
        }
    }

    // MARK: Picture and numbers

    @ViewBuilder private var program: some View {
        if let output = store.outputs.first(where: { $0.id == (other.report?.broadcast.outputID ?? settings.outputID) }) {
            Color.black.aspectRatio(16.0 / 9, contentMode: .fit)
                .overlay { OutputSurface(output: output) }
                .deskPreviewFrame(ring: other.streaming ? Desk.live : nil, emphasized: other.streaming,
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
        VStack(spacing: 8) {
            if vertical { VStack(spacing: 8) { values } } else { HStack(spacing: 8) { values } }
            if broadcast.busy && settings.source != .none { soundLevels }
        }
    }

    /// The stream's left and right, so silence or a one-sided mix is seen before anyone writes in the chat.
    private var soundLevels: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Stream sound").font(Desk.font(size: 10.5, weight: .medium)).foregroundStyle(Desk.secondary)
            ForEach([1, 2], id: \.self) { side in
                HStack(spacing: 6) {
                    Text(side == 1 ? "L" : "R").font(Desk.font(size: 10, weight: .semibold)).foregroundStyle(Desk.quiet).frame(width: 10)
                    SoundMeter(read: { BroadcastCoordinator.shared.soundMeter(side) }, thickness: 5)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(side == 1 ? "Left" : "Right")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .deskCard(padding: 11)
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

    private func openSettings() { run("open_settings", ["page": SettingsPage.streaming.rawValue]) }
    private func run(_ name: String, _ args: JSONRecord) {
        do { try store.perform(name, args) } catch { broadcast.controlIssue = error.localizedDescription }
    }
    private func action(_ name: String, _ args: JSONRecord = [:]) {
        Task { @MainActor in
            do { _ = try await store.performAsync(name, args) }
            catch { broadcast.controlIssue = error.localizedDescription }
        }
    }
}

/// The recording that just finished, with the system's own buttons to find it and share it.
struct RecordingRow: View {
    let file: URL
    let share: RecordingSharePresenter
    let run: DeskRun

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "film").foregroundStyle(Desk.secondary)
            Text(file.lastPathComponent).font(Desk.font(size: 12, design: .monospaced)).foregroundStyle(Desk.secondary).lineLimit(1)
            Spacer()
            Group {
                #if os(macOS)
                // Each system's own name for it: on Windows this would be Show in File Explorer.
                Button { run("show_recording_in_finder", [:]) } label: { icon("folder") }.accessibilityLabel("Show in Finder")
                    .help("Show in Finder")
                #endif
                Button { run("set_recording_share_picker", ["open": true]) } label: { icon("square.and.arrow.up") }.accessibilityLabel("Share recording")
                    .help("Share recording")
                    .background { ShareAnchor(share: share) }
            }
            .buttonStyle(.bordered).controlSize(.large)
        }.deskCard(padding: 12)
    }

    /// Symbols have different sizes of their own, so both get the same space and the buttons match.
    private func icon(_ symbol: String) -> some View { Image(systemName: symbol).frame(width: 18, height: 18) }
}
