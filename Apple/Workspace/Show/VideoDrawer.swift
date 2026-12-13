import SwiftUI

/// The Controls drawer's Video tab: a tile for each video input set up in Settings › Inputs, which puts it on the
/// Video layer of the target display in one click, and the audio inputs with their mode and level. Tiles show the
/// input's name until the operator turns on Live Preview, so the drawer never opens a camera by itself.
struct VideoTab: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    @ObservedObject private var workspace = ShowWorkspace.shared
    @ObservedObject private var audio = InputAudio.shared
    @ObservedObject private var other = OtherMac.shared
    @ObservedObject private var otherVideo = OtherMacVideo.shared

    /// The inputs of the Mac being run.
    private var setup: (videoInputs: [VideoInput], audioInputs: [AudioInput]) { other.inputs(in: store) }
    private func live(_ input: VideoInput) -> [String] { (other.report?.inputsShowing ?? audio.showing)[input.id] ?? [] }
    private var enlarged: VideoInput? { setup.videoInputs.first { $0.id == workspace.enlargedVideoInput } }

    var body: some View {
        if let mac = other.mac, !other.isRunning {
            DeskEmpty(icon: "video", title: "The cameras and mixers of \(mac.name) show here while you run it.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if setup.videoInputs.isEmpty && setup.audioInputs.isEmpty, other.isRunning {
            DeskEmpty(icon: "video", title: "\(other.mac?.name ?? "The other Mac") has no cameras or mixers. Add them there, in Settings › Inputs.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if setup.videoInputs.isEmpty && setup.audioInputs.isEmpty {
            DeskEmpty(icon: "video", title: "Add cameras, capture cards, NDI sources and mixers in Settings › Inputs to run them from here.",
                      action: "Set up inputs…") { run("open_settings", ["page": "inputs"]) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    notice
                    if let enlarged {
                        VideoInputTile(input: enlarged, live: live(enlarged), preview: workspace.videoLivePreview, large: true, run: run)
                            .frame(maxWidth: 640).frame(maxWidth: .infinity)
                    }
                    if setup.videoInputs.isEmpty {
                        Text("No video inputs yet. Add a camera in Settings › Inputs.")
                            .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 176), spacing: 10)], spacing: 10) {
                            ForEach(setup.videoInputs.filter { $0.id != enlarged?.id }) { input in
                                VideoInputTile(input: input, live: live(input), preview: workspace.videoLivePreview, run: run)
                            }
                        }
                    }
                    if !setup.audioInputs.isEmpty {
                        SectionCaption(label: "Audio inputs").padding(.top, 4)
                        VStack(spacing: 6) {
                            ForEach(setup.audioInputs) { input in AudioInputStrip(input: input, run: run) }
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
            }
            .onAppear { InputAudio.shared.watchMeters(true) }
            .onDisappear { InputAudio.shared.watchMeters(false) }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            SectionCaption(label: "Video inputs")
            Spacer(minLength: 8)
            Toggle(isOn: Binding(get: { workspace.videoLivePreview }, set: { run("set_video_live_preview", ["enabled": $0]) })) {
                Text("Live Preview").font(Desk.font(size: 11.5, weight: .medium)).foregroundStyle(Desk.secondary)
            }
            .toggleStyle(.switch).controlSize(.mini)
            .help("Show each camera's moving picture. Off, tiles show names and no camera opens for the drawer.")
            if !other.isRunning {
                Button("Set up inputs…") { run("open_settings", ["page": "inputs"]) }.buttonStyle(DeskControl())
            }
        }
    }

    /// Why there are no live pictures from the Mac being run.
    @ViewBuilder private var notice: some View {
        if let report = other.report, workspace.videoLivePreview, !report.videoInputs.isEmpty {
            if !report.sharesVideo {
                note("\(other.mac?.name ?? "The other Mac") isn't showing live video. Someone there can turn it on in Settings › Remote Control.")
            } else if let text = otherVideo.notice {
                HStack(spacing: 10) {
                    note(text)
                    if otherVideo.offersAddOn { Button("See the add-on…") { run("open_cloud_website", ["page": "billing"]) }.buttonStyle(DeskControl()) }
                }
            } else if otherVideo.state == .connecting {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.mini)
                    note("Connecting live video")
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// One video input as a tile: its name, or its moving picture with Live Preview on. A click puts it on the Video
/// layer of the target display; a red ring and LIVE mark it while it is on an audience screen.
private struct VideoInputTile: View {
    let input: VideoInput
    let live: [String]
    let preview: Bool
    /// Shown large at the top of the tab.
    var large = false
    let run: DeskRun
    @ObservedObject private var cameras = VideoInputs.shared
    @ObservedObject private var sources = LiveSources.shared
    @ObservedObject private var other = OtherMac.shared
    @ObservedObject private var otherVideo = OtherMacVideo.shared

    private var isLive: Bool { !live.isEmpty }
    private var connected: Bool { other.report.map { $0.connectedInputIDs.contains(input.id) } ?? sources.isConnected(input.source.fillID) }

    /// A picture shows only with Live Preview on and once macOS allows it, so a tile never sets off a permission prompt.
    private var showsPicture: Bool {
        guard preview else { return false }
        if other.isRunning { return otherVideo.state == .on }
        switch input.source.kind {
        case .camera: return cameras.access == "authorized"
        case .ndi: return NDIRuntime.shared.available
        case .window: return sources.screenAccess == "granted"
        }
    }

    private var symbol: String {
        switch input.source.kind {
        case .camera: "video.fill"
        case .ndi: "antenna.radiowaves.left.and.right"
        case .window: "macwindow"
        }
    }

    var body: some View {
        Button { run("show_video_input", ["video_input_id": input.id]) } label: {
            VStack(alignment: .leading, spacing: 7) {
                ZStack {
                    if showsPicture {
                        LiveSourcePicture(source: input.source)
                    } else {
                        nameCard
                    }
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(Desk.slideShape)
                .deskPreviewFrame(ring: isLive ? Desk.live : nil, emphasized: isLive)
                .overlay(alignment: .topLeading) {
                    if isLive { DeskPill(text: "Live", color: Desk.live, filled: true).padding(6) }
                }
                .overlay(alignment: .topTrailing) {
                    Button { resize() } label: { Image(systemName: large ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") }
                        .buttonStyle(DeskIconButton(size: 24)).deskIcon(large ? "Make \(input.name) small again" : "Show \(input.name) large here")
                        .background(.black.opacity(0.45), in: Desk.controlShape).padding(6)
                }
                HStack(spacing: 6) {
                    Text(input.name).font(Desk.font(size: 12, weight: .semibold)).foregroundStyle(Desk.primary).lineLimit(1)
                    Spacer(minLength: 4)
                    if !connected { DeskPill(text: "Not connected", color: Desk.quiet) }
                    else if isLive { Text(live.joined(separator: ", ")).font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary).lineLimit(1) }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show " + input.name + " on the Video layer")
        .accessibilityValue(isLive ? "Live on " + live.joined(separator: ", ") : connected ? "" : "Not connected")
        .contextMenu {
            Button("Show on Video Layer") { run("show_video_input", ["video_input_id": input.id]) }
            Button(large ? "Make Small Again" : "Show Large Here") { resize() }
            if !other.isRunning { Button("Set Up…") { run("open_settings", ["page": "inputs"]) } }
        }
    }

    private func resize() { run("enlarge_video_input", large ? [:] : ["video_input_id": input.id]) }

    /// What a tile shows with Live Preview off: the input's kind and name, large enough to read across the desk.
    private var nameCard: some View {
        ZStack {
            LinearGradient(colors: [Desk.inset, Desk.panel], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(Desk.font(size: 20, weight: .light))
                    .foregroundStyle(isLive ? Desk.live : Desk.secondary)
                Text(input.name)
                    .font(Desk.font(size: 15, weight: .semibold)).foregroundStyle(Desk.primary)
                    .lineLimit(2).multilineTextAlignment(.center)
                Text(input.sourceName)
                    .font(Desk.font(size: 10.5)).foregroundStyle(Desk.quiet).lineLimit(1)
            }
            .padding(.horizontal, 10)
        }
    }
}

/// One audio input in the Video tab: whether it is playing and why, its meter, its mode and its level. Its mode, not
/// Clear All, turns it on and off.
private struct AudioInputStrip: View {
    let input: AudioInput
    let run: DeskRun
    @ObservedObject private var audio = InputAudio.shared
    @ObservedObject private var other = OtherMac.shared

    private var playing: Bool { other.report.map { $0.inputStates[input.id]?.on == true } ?? (audio.states[input.id]?.on == true) }
    private var reason: String? { other.report.map { $0.inputStates[input.id]?.reason } ?? audio.states[input.id]?.reason }
    private func update(_ fields: JSONRecord) { run("update_audio_input", fields.merging(["audio_input_id": input.id]) { $1 }) }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "slider.vertical.3")
                .font(Desk.font(size: 14, weight: .medium))
                .foregroundStyle(playing ? Desk.next : Desk.secondary)
                .frame(width: 30, height: 30)
                .background(.white.opacity(0.06), in: Desk.controlShape)
            VStack(alignment: .leading, spacing: 2) {
                Text(input.name).font(Desk.font(size: 12.5, weight: .semibold)).foregroundStyle(Desk.primary).lineLimit(1)
                Text(reason ?? input.mode.title).font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary).lineLimit(1)
            }
            .frame(minWidth: 120, maxWidth: 220, alignment: .leading)
            Spacer(minLength: 8)
            HStack(spacing: 0) {
                ForEach(AudioInput.Mode.allCases, id: \.self) { mode in
                    DeskTab(title: mode.title, active: input.mode == mode, identifier: "audio-input-mode-" + mode.rawValue) { update(["mode": mode.rawValue]) }
                        .help(mode.detail)
                }
            }
            .deskTabTrack()
            CommitSlider(value: input.sound.levelDB, range: InputSound.levelRange, step: 0.5, width: 110,
                         font: Desk.font(size: 11).monospacedDigit(), meter: other.isRunning ? nil : { [id = input.id] in InputAudio.shared.meter(id) }, format: { SoundText.decibels($0) }) { update(["level_db": $0]) }
                .disabled(input.sound.deviceUID.isEmpty)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(.white.opacity(0.04), in: Desk.cardShape)
        .overlay { Desk.cardShape.strokeBorder(Desk.edge, lineWidth: 1).allowsHitTesting(false) }
    }
}
