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
    @Environment(\.hidesDeskHeading) private var inPhoneTab
    private var settings: BroadcastSettings { broadcast.current }
    @ObservedObject private var destinations = StreamDestinations.shared

    var body: some View {
        VStack(spacing: 0) {
            DeskHeading(title: "Live", symbol: "antenna.radiowaves.left.and.right",
                        detail: "Stream and record one display.", done: { deskClose?() }) {
                BroadcastBadge()
            }
            if inPhoneTab { phoneActions }
            DeskPageColumn(maxWidth: 760, spacing: 16) {
                if let mac = other.mac, other.isRunning {
                    program.frame(maxWidth: 520)
                    Text("Record and Start stream run on \(mac.name), with the settings made there.")
                        .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary)
                } else { studio }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { if !inPhoneTab { actionBar } }
        }
        .sheet(isPresented: Binding(get: { youTube.sheet == .start || youTube.sheet == .edit }, set: { if !$0, youTube.sheet == .start || youTube.sheet == .edit { closeSheet() } })) { StreamSheet(store: store) }
        .alert("End the stream?", isPresented: sheet(.end)) {
            Button("End Stream", role: .destructive) { action("stop_stream") }
            Button("Keep Streaming", role: .cancel) {}
        } message: {
            Text("This ends it on YouTube for everyone watching. An ended stream can't be started again.")
        }
        // macOS closes an alert before it runs the button pressed, so the buttons answer it and closing does nothing.
        .alert("Delete this broadcast?", isPresented: Binding(get: { youTube.sheet == .delete }, set: { _ in })) {
            Button("Delete Broadcast", role: .destructive) { action("delete_youtube_broadcast", ["broadcast_id": youTube.chosenBroadcastID ?? ""]) }
            Button("Cancel", role: .cancel) { closeSheet() }
        } message: {
            Text("“\(youTube.waiting.first { $0.id == youTube.chosenBroadcastID }?.title ?? "It")” comes off your channel, and people who set a reminder lose it. This can't be undone.")
        }
        .task(id: account.channel?.id) { if account.signedIn, !broadcast.streaming { action("list_youtube_broadcasts", quiet: true) } }
    }

    private func sheet(_ kind: YouTubeLive.Sheet) -> Binding<Bool> {
        Binding(get: { youTube.sheet == kind }, set: { if !$0, youTube.sheet == kind { run("set_stream_sheet", ["sheet": "none"]) } })
    }

    private func closeSheet() { run("set_stream_sheet", ["sheet": "none"]) }

    private var actionBar: some View {
        HStack {
            recordButton.buttonStyle(DeskControl(floating: true))
            Spacer()
            streamButton.buttonStyle(DeskControl(primary: true))
        }
        .padding(.horizontal, 10).frame(height: 46)
        .deskGlass(in: Capsule())
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, Desk.panelInset)
        .disabled(changing)
    }

    /// On iPhone they are two large buttons under the display, apart from the Clear button and the tabs at the bottom.
    private var phoneActions: some View {
        HStack(spacing: 10) {
            #if os(iOS)
            recordButton.buttonStyle(PhoneButton())
            streamButton.buttonStyle(PhoneButton(primary: true))
            #endif
        }
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 10)
        .disabled(changing)
    }

    private var changing: Bool { broadcast.configuring || youTube.phase == .preparing || youTube.phase == .ending }

    private var recordButton: some View {
        Button {
            action(other.recording ? "stop_recording" : "start_recording")
        } label: {
            Label(
                other.recording ? "Stop recording" : "Record",
                systemImage: other.recording ? "stop.circle.fill" : "record.circle")
        }
    }

    private var streamButton: some View {
        Button(action: streamPressed) {
            Label(other.streaming ? "End stream" : startTitle, systemImage: "dot.radiowaves.left.and.right")
        }
    }

    private var startTitle: String { !other.isRunning && StreamStart.needsSheet ? "Start stream…" : "Start stream" }

    /// The sheet opens when a service will be told a title or a key is missing. Ending on YouTube can't be undone, so it asks.
    private func streamPressed() {
        if other.isRunning { action(other.streaming ? "stop_stream" : "start_stream"); return }
        if broadcast.streaming {
            if youTube.phase == .idle { action("stop_stream") } else { run("set_stream_sheet", ["sheet": "end"]) }
        } else if destinations.all.isEmpty { openSettings() }
        else if StreamStart.needsSheet || destinations.chosen.isEmpty { run("set_stream_sheet", ["sheet": "start"]) }
        else { action("start_stream") }
    }

    /// This Mac's own stream and recording: the picture, how it is going, YouTube and its chat.
    @ViewBuilder private var studio: some View {
        if inPhoneTab {
            // The live view is already at the top of an iPhone, so the picture being streamed is small here.
            HStack(alignment: .top, spacing: 12) {
                program.frame(width: 196)
                metrics(vertical: true)
            }
        } else {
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
        }
        if let error = broadcast.displayedIssue {
            Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(Desk.live)
                .frame(maxWidth: .infinity, alignment: .leading)
                .deskCard(padding: 12, highlight: Desk.live)
        }
        if let left = youTube.unfinished { unfinished(left.broadcast) }
        if youTube.phase != .idle { onYouTube }
        goingTo
        if youTube.chatID != nil { chat }
        if account.signedIn, !broadcast.streaming { upcoming }
        if let file = broadcast.lastFile {
            RecordingRow(file: file, share: broadcast.recordingShare, run: run)
        }
        summary
    }

    private var summary: some View {
        DeskSection(title: "Picture and sound") {
            SettingRow(title: "\(settings.resolution.rawValue), \(settings.fps) fps",
                       detail: settings.source == .none ? "No sound" : settings.source == .program ? "Screens' mix in stereo" : "The Mac's microphone") {
                Button("Set up…", action: openSettings).buttonStyle(DeskControl())
            }.deskCard()
        }
    }

    // MARK: Where it goes

    private var goingTo: some View {
        DeskSection(title: "Stream to") {
            VStack(spacing: 6) {
                ForEach(Array(destinations.all.enumerated()), id: \.element.id) { index, destination in
                    if index > 0 { DeskRule() }
                    StreamDestinationRow(store: store, destination: destination)
                }
                if destinations.all.isEmpty {
                    DeskEmpty(icon: "dot.radiowaves.left.and.right", title: "Add YouTube, Facebook or another service once, then start from here every week.")
                }
                HStack {
                    Spacer()
                    Button(destinations.all.isEmpty ? "Add a destination…" : "Set up…", action: openSettings).buttonStyle(DeskControl())
                }
            }.deskCard(padding: 12)
        }
    }

    /// Broadcasts already on the channel for a day to come.
    private var upcoming: some View {
        DeskSection(title: "Coming up on YouTube", detail: youTube.waiting.isEmpty ? "Schedule a service and people can find it and set a reminder." : "Start stream picks the one for now by itself.") {
            VStack(spacing: 6) {
                ForEach(youTube.waiting) { broadcast in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(broadcast.title).font(Desk.font(size: 12.5, weight: .medium)).lineLimit(1)
                            Text([broadcast.isLive ? "Live now" : broadcast.starts?.formatted(date: .complete, time: .shortened) ?? "No time set",
                                  StreamDetails.Privacy(rawValue: broadcast.privacy)?.title ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
                        }
                        Spacer()
                        if broadcast.id == youTube.due?.id { DeskPill(text: "NEXT", color: Desk.next) }
                        Button("Use…") { run("set_stream_sheet", ["sheet": "start", "broadcast_id": broadcast.id]) }.buttonStyle(DeskControl())
                        Menu {
                            if !broadcast.isLive {
                                Button { run("set_stream_sheet", ["sheet": "edit", "broadcast_id": broadcast.id]) } label: { MenuPictureLabel("Edit…", systemImage: "pencil") }
                            }
                            Button { run("open_youtube_page", ["page": "studio", "broadcast_id": broadcast.id]) } label: { MenuPictureLabel("Open in YouTube Studio", systemImage: "arrow.up.right.square") }
                            Divider()
                            Button { run("set_stream_sheet", ["sheet": "delete", "broadcast_id": broadcast.id]) } label: { MenuPictureLabel("Delete…", systemImage: "trash") }
                        } label: { Image(systemName: "ellipsis.circle") }
                            .macMenuStyle().menuIndicator(.hidden).fixedSize().help("More for \(broadcast.title)").accessibilityLabel("More for \(broadcast.title)")
                    }.frame(minHeight: 34)
                    DeskRule()
                }
                if youTube.phase == .idle, !youTube.note.isEmpty {
                    Text(youTube.note).font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack {
                    if youTube.loadingWaiting { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Refresh") { action("list_youtube_broadcasts") }.buttonStyle(DeskControl()).disabled(youTube.loadingWaiting)
                    Button("Schedule a broadcast…", action: schedule).buttonStyle(DeskControl())
                }
            }.deskCard(padding: 12)
        }
    }

    private func schedule() {
        run("set_stream_sheet", ["sheet": "start", "starts": ISO8601DateFormatter().string(from: YouTubeLive.nextHour)])
    }

    // MARK: YouTube

    private var onYouTube: some View {
        DeskSection(title: youTube.phase == .preparing ? youTube.details.filled().title : youTube.running?.broadcast.title ?? "YouTube", detail: youTube.phase == .starting ? "It usually takes a few seconds once the picture arrives." : youTube.phase == .ready ? "The picture is at YouTube, and nobody sees it until you go live." : nil) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    DeskPill(text: youTube.phase.title, color: youTube.phase == .live ? Desk.live : Desk.secondary)
                    if let viewers = youTube.viewers {
                        Label("\(viewers) watching", systemImage: "eye").font(Desk.font(size: 12)).foregroundStyle(Desk.secondary)
                    }
                    Spacer()
                    if youTube.phase == .ready {
                        Button("Go Live on YouTube") { action("go_live_on_youtube") }.buttonStyle(DeskControl(primary: true))
                    }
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
                    HStack {
                        Spacer()
                        Button { run("set_stream_chat_window", ["open": true]) } label: { Label("Open in a window", systemImage: "macwindow.on.rectangle") }
                            .buttonStyle(DeskControl())
                    }.padding(.top, 10)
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
    private func action(_ name: String, _ args: JSONRecord = [:], quiet: Bool = false) {
        Task { @MainActor in
            do { _ = try await store.performAsync(name, args) }
            catch { if !quiet { broadcast.controlIssue = error.localizedDescription } }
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
                // Each system's own name for it: on Windows this would be Show in File Explorer.
                Button { run("show_recording_in_finder", [:]) } label: { icon("folder") }.accessibilityLabel("Show in \(FilesApp.name)")
                    .help("Show in \(FilesApp.name)")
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
