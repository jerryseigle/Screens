import SwiftUI

/// The Timeline above a presentation's slides: a ruler and four tracks (Slides, Media, Audio and Actions) with the
/// cues that play in time with the music, and under them Go to beginning, Play, Record, Loop, the time, Duration,
/// the selected cue's time and the zoom. Every change runs a command (add_timeline_cue, update_timeline_cue,
/// remove_timeline_cues, set_timeline_audio, set_timeline, play_timeline and the rest), so a chatbot can do the same.
struct TimelineBar: View {
    @ObservedObject var store: StudioStore
    let item: ServiceItem
    let run: DeskRun
    @ObservedObject private var view = TimelineBarState.shared
    /// The cue being dragged along its track, and how far.
    @State private var dragging: (id: String, offset: CGFloat)?

    static let labelWidth: CGFloat = 104
    static let rulerHeight: CGFloat = 20
    static let laneHeight: CGFloat = 24
    static let laneGap: CGFloat = 4

    private var timing: SongTiming { item.timing ?? SongTiming() }
    private var player: TimelinePlayer { .shared }
    private var pointsPerSecond: Double { view.pointsPerSecond }

    var body: some View {
        let length = player.length(of: item)
        let width = CGFloat(length * pointsPerSecond)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: Self.laneGap) {
                    Color.clear.frame(height: Self.rulerHeight)
                    ForEach(SongTiming.Track.allCases, id: \.self) { track in trackLabel(track) }
                }.frame(width: Self.labelWidth)
                ScrollView(.horizontal, showsIndicators: true) {
                    ZStack(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: Self.laneGap) {
                            TimelineRuler(item: item, length: length, pointsPerSecond: pointsPerSecond, run: run)
                            lane(.slides) { slideCues(length: length) }
                            lane(.media) { mediaCues }
                            lane(.audio) { audioBar }
                            lane(.actions) { actionCues }
                        }
                        TimelinePlayhead(item: item, pointsPerSecond: pointsPerSecond)
                    }
                    .frame(width: width + 24, alignment: .leading)
                    .padding(.bottom, 6)
                }
            }
            TimelineTransport(store: store, item: item, length: length, run: run)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Desk.inset.opacity(0.55), in: Desk.cardShape)
        .overlay { Desk.cardShape.strokeBorder(Desk.edge).allowsHitTesting(false) }
        .padding(.horizontal, 16).padding(.bottom, 6)
        .onChange(of: item.id) { _, _ in view.select(nil) }
    }

    // MARK: Tracks

    private static func title(_ track: SongTiming.Track) -> String {
        switch track {
        case .slides: "Slides"
        case .media: "Media"
        case .audio: "Audio"
        case .actions: "Actions"
        }
    }

    private static func symbol(_ track: SongTiming.Track) -> String {
        switch track {
        case .slides: "rectangle.on.rectangle"
        case .media: "photo.on.rectangle"
        case .audio: "waveform"
        case .actions: "bolt.horizontal"
        }
    }

    /// A track's name with its add menu, the button alternative to right-clicking its lane.
    private func trackLabel(_ track: SongTiming.Track) -> some View {
        HStack(spacing: 6) {
            Image(systemName: Self.symbol(track)).frame(width: 16).foregroundStyle(Desk.secondary)
            Text(Self.title(track)).font(Desk.font(size: 11.5, weight: .medium)).foregroundStyle(Desk.primary)
            Spacer(minLength: 0)
            Menu { addItems(track) } label: {
#if os(macOS)
                Image(systemName: track == .audio ? "ellipsis.circle" : "plus.circle").foregroundStyle(Desk.secondary)
#else
                MacMenuTitle(nil, systemImage: track == .audio ? "ellipsis.circle" : "plus.circle")
#endif
            }
            .macMenuStyle().menuIndicator(.hidden).fixedSize()
            .help(track == .audio ? "Choose the audio" : "Add to \(Self.title(track)) at the playhead")
            .accessibilityLabel(track == .audio ? "Audio track" : "Add to \(Self.title(track))")
        }
        .frame(height: Self.laneHeight)
    }

    private func lane(_ track: SongTiming.Track, @ViewBuilder content: () -> some View) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(.white.opacity(0.045)).clipShape(Desk.controlShape)
                .contentShape(Rectangle())
                .onTapGesture { run("set_timeline_view", ["selected_cue_id": ""]) }
                .contextMenu { addItems(track) }
            content()
        }
        .frame(height: Self.laneHeight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Self.title(track) + " track")
    }

    private func x(_ time: Double) -> CGFloat { CGFloat(time * pointsPerSecond) }

    /// Where the next cue goes: the playhead on this presentation's timeline.
    private var playhead: Double { OtherMac.shared.timeline.position(in: item) }

    // MARK: Adding

    @ViewBuilder
    private func addItems(_ track: SongTiming.Track) -> some View {
        switch track {
        case .slides:
            if let slide = store.selectedSlide, item.slides.contains(where: { $0.id == slide.id }) {
                Button("Add selected slide at playhead") { addSlide(slide.id, occurrence: 1) }
                Divider()
            }
            Menu {
                ForEach(item.arrangedSlides) { entry in
                    let slide = item.slides[entry.slideIndex]
                    Button(slideChoice(slide, entry: entry)) { addSlide(slide.id, occurrence: entry.leftOut ? 1 : entry.occurrence) }
                }
            } label: { MenuPictureLabel("Slide at playhead", systemImage: "rectangle.on.rectangle") }
            Divider()
            Button("Record slides") { run("set_timeline_recording", ["recording": true, "item_id": item.id]) }
        case .media:
            if store.service.media.isEmpty {
                Text("Add images or videos to the service first")
            }
            ForEach(store.service.media) { asset in
                Button { add(["track": "media", "media_id": asset.id]) } label: {
                    MenuPictureLabel(asset.name, picture: MenuPicture.media(asset))
                }
            }
            Divider()
            Button("Media bin…") { run("show_media_browser", ["visible": true]) }
        case .audio:
            let tracks = store.showSetup.audio.tracks
            ForEach(tracks) { track in
                MenuCheckChoice(title: track.name, picture: Image(systemName: "waveform"), checked: timing.audio?.trackID == track.id) {
                    run("set_timeline_audio", ["item_id": item.id, "track_id": track.id])
                }
            }
            if tracks.isEmpty { Text("Add songs to the music library first") }
            if timing.audio != nil {
                Divider()
                Button("Remove audio") { run("set_timeline_audio", ["item_id": item.id, "track_id": ""]) }
            }
            Divider()
            Button("Music…") { run("show_controls_drawer", ["visible": true, "tab": "music"]) }
        case .actions:
            ActionChoiceItems(store: store, run: run) { command, arguments in
                add(["track": "actions", "action": ["command": command, "arguments": arguments] as JSONRecord])
            }
        }
    }

    private func slideChoice(_ slide: StudioSlide, entry: ArrangedSlide) -> String {
        var words = "\(entry.slideIndex + 1)"
        if let section = item.section(of: slide)?.name {
            words += " · " + section
            if entry.occurrence > 1 { words += " (\(entry.occurrence))" }
        }
        let text = slide.text.split(separator: "\n").first.map(String.init) ?? slide.label
        return words + " — " + text
    }

    private func addSlide(_ slideID: String, occurrence: Int) {
        add(["track": "slides", "slide_id": slideID, "occurrence": occurrence])
    }

    private func add(_ fields: JSONRecord) {
        var arguments = fields
        arguments["item_id"] = item.id
        arguments["time"] = playhead
        run("add_timeline_cue", arguments)
    }

    // MARK: Cues

    private func slideCues(length: Double) -> some View {
        let cues = timing.cues
        return ForEach(Array(cues.enumerated()), id: \.element.id) { index, cue in
            let end = index + 1 < cues.count ? cues[index + 1].time : length
            let slide = item.slides.first { $0.id == cue.slideID }
            let section = slide.flatMap { item.section(of: $0) }
            let name = "Cue \(index + 1)"
            let detail = slide.map { item.ownLabel(of: $0) ?? section?.name ?? $0.label } ?? "Missing slide"
            cueChip(id: cue.id, time: cue.time, width: max(28, x(end - cue.time) - 2), color: section?.color,
                    symbol: nil, title: name, detail: detail, track: .slides)
        }
    }

    private var mediaCues: some View {
        ForEach(timing.media ?? []) { cue in
            let asset = store.service.media.first { $0.id == cue.mediaID }
            cueChip(id: cue.id, time: cue.time, width: 120, color: nil, symbol: asset?.isMovie == true ? "film" : "photo",
                    title: asset?.name ?? "Missing media", detail: nil, track: .media)
        }
    }

    private var actionCues: some View {
        ForEach(timing.actions ?? []) { cue in
            cueChip(id: cue.id, time: cue.time, width: 150, color: nil, symbol: ActionCatalog.symbol(cue.action),
                    title: ActionCatalog.sentence(cue.action, store: store), detail: nil, track: .actions)
        }
    }

    @ViewBuilder
    private var audioBar: some View {
        if let audio = timing.audio {
            let track = store.showSetup.audio.tracks.first { $0.id == audio.trackID }
            HStack(spacing: 5) {
                Image(systemName: "waveform")
                Text(track?.name ?? "Missing audio").lineLimit(1)
            }
            .font(Desk.font(size: 11, weight: .semibold)).foregroundStyle(Desk.primary)
            .padding(.horizontal, 8)
            .frame(width: max(60, x(track?.duration ?? player.length(of: item))), height: Self.laneHeight - 2, alignment: .leading)
            .background(Desk.secondary.opacity(0.28), in: Desk.controlShape)
            .padding(.top, 1)
            .contextMenu { addItems(.audio) }
            .help(track.map { "\($0.name) plays from the start of the timeline" } ?? "This track is no longer in the music library")
        } else if timing.isEmpty {
            Text("Choose audio with the track's menu, then press Record and Play and take the slides in time with it.")
                .font(Desk.font(size: 10.5)).foregroundStyle(Desk.quiet).lineLimit(1)
                .padding(.horizontal, 8).frame(height: Self.laneHeight).allowsHitTesting(false)
        }
    }

    /// One cue on its track: selected with a click, moved by dragging (one step on the Undo list when let go), with
    /// a menu for the rest. The Time field under the Timeline does the same as dragging.
    private func cueChip(id: String, time: Double, width: CGFloat, color: String?, symbol: String?,
                         title: String, detail: String?, track: SongTiming.Track) -> some View {
        let selected = view.selectedCueID == id
        let offset = dragging?.id == id ? dragging!.offset : 0
        let fill = color.map { Color(slideHex: $0) } ?? Desk.panel
        let text = color.map { ArrangementBar.readableText(on: $0) } ?? Desk.primary
        return HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(Desk.font(size: 10)) }
            Text(title).font(Desk.font(size: 11, weight: .semibold)).lineLimit(1)
            if let detail { Text(detail).font(Desk.font(size: 10.5)).opacity(0.85).lineLimit(1) }
        }
        .foregroundStyle(text)
        .padding(.horizontal, 6)
        .frame(width: width, height: Self.laneHeight - 2, alignment: .leading)
        .background(fill.opacity(color == nil ? 1 : 0.9), in: Desk.controlShape)
        .overlay { Desk.controlShape.strokeBorder(selected ? Color.white.opacity(0.9) : Desk.edge, lineWidth: selected ? 2 : 1) }
        .clipShape(Desk.controlShape)
        .contentShape(Desk.controlShape)
        .offset(x: x(time) + offset, y: 1)
        .gesture(DragGesture(minimumDistance: 3)
            .onChanged { dragging = (id, $0.translation.width) }
            .onEnded { value in
                dragging = nil
                let moved = max(0, time + Double(value.translation.width) / pointsPerSecond)
                run("update_timeline_cue", ["item_id": item.id, "cue_id": id, "time": (moved * 100).rounded() / 100])
                run("set_timeline_view", ["selected_cue_id": id])
            })
        .onTapGesture { run("set_timeline_view", ["selected_cue_id": id]) }
        .contextMenu { cueMenu(id: id, time: time, track: track) }
        .help(detail.map { title + " · " + $0 } ?? title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + (detail.map { ", " + $0 } ?? "") + ", at " + TimelineTransport.clock(time))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private func cueMenu(id: String, time: Double, track: SongTiming.Track) -> some View {
        Button("Go to cue") { run("set_timeline_playhead", ["item_id": item.id, "time": time]) }
        Button("Move to playhead") { run("update_timeline_cue", ["item_id": item.id, "cue_id": id, "time": playhead]) }
        if track == .slides, let slide = store.selectedSlide, item.slides.contains(where: { $0.id == slide.id }) {
            Button("Replace with selected slide") { run("update_timeline_cue", ["item_id": item.id, "cue_id": id, "slide_id": slide.id]) }
        }
        if track == .media, !store.service.media.isEmpty {
            Menu("Replace with") {
                ForEach(store.service.media) { asset in
                    Button { run("update_timeline_cue", ["item_id": item.id, "cue_id": id, "media_id": asset.id]) } label: {
                        MenuPictureLabel(asset.name, picture: MenuPicture.media(asset))
                    }
                }
            }
        }
        Divider()
        Button("Remove") { run("remove_timeline_cues", ["item_id": item.id, "cue_ids": [id]]) }
    }
}

/// The time ruler along the top of the Timeline. Clicking or dragging along it moves the playhead.
private struct TimelineRuler: View {
    let item: ServiceItem
    let length: Double
    let pointsPerSecond: Double
    let run: DeskRun

    /// Seconds between labelled marks, so labels stay about 70 points apart at any zoom.
    private var step: Double {
        [1, 2, 5, 10, 15, 30, 60, 120, 300, 600].first { $0 * pointsPerSecond >= 70 } ?? 600
    }

    var body: some View {
        let step = step
        Canvas { context, size in
            var mark = 0.0
            let minor = step / 5
            while mark <= length + 0.001 {
                let x = mark * pointsPerSecond
                let major = mark.truncatingRemainder(dividingBy: step) < 0.001 || step - mark.truncatingRemainder(dividingBy: step) < 0.001
                var line = Path()
                line.move(to: CGPoint(x: x, y: major ? size.height - 8 : size.height - 4))
                line.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(line, with: .color(Desk.quiet.opacity(major ? 0.9 : 0.5)), lineWidth: 1)
                if major {
                    context.draw(Text(TimelineTransport.clock(mark, tenths: false)).font(Desk.font(size: 9.5, weight: .medium)).foregroundStyle(Desk.secondary),
                                 at: CGPoint(x: x + 3, y: 1), anchor: .topLeading)
                }
                mark += minor
            }
        }
        .frame(width: CGFloat(length * pointsPerSecond), height: TimelineBar.rulerHeight)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            let time = max(0, min(length, Double(value.location.x) / pointsPerSecond))
            run("set_timeline_playhead", ["item_id": item.id, "time": (time * 10).rounded() / 10])
        })
        .accessibilityElement()
        .accessibilityLabel("Timeline ruler")
        .accessibilityHint("Click to move the playhead")
    }
}

/// The playhead line across the tracks. It alone follows the playing timeline, so the tracks are not redrawn each frame.
private struct TimelinePlayhead: View {
    let item: ServiceItem
    let pointsPerSecond: Double
    @ObservedObject private var player = TimelinePlayer.shared
    @ObservedObject private var other = OtherMac.shared

    var body: some View {
        // Another Mac says when its timeline starts and stops, and the time in between runs here.
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !(other.isRunning && other.timeline.playing))) { _ in line(other.timeline) }
    }

    private func line(_ timeline: TimelineStatus) -> some View {
        let x = CGFloat(timeline.position(in: item) * pointsPerSecond)
        let color = timeline.recording && timeline.playing && timeline.itemID == item.id ? Desk.live : Desk.accent
        return VStack(spacing: 0) {
            Image(systemName: "arrowtriangle.down.fill").font(Desk.font(size: 8)).foregroundStyle(color)
            Rectangle().fill(color).frame(width: 1.5)
        }
        .frame(width: 10)
        .offset(x: x - 5, y: TimelineBar.rulerHeight - 9)
        .frame(height: TimelineBar.rulerHeight + 4 * (TimelineBar.laneHeight + TimelineBar.laneGap), alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The controls under the Timeline: Go to beginning, Play or Stop, Record and Loop, the time, Duration, the selected
/// cue's time with Remove, and the zoom.
struct TimelineTransport: View {
    @ObservedObject var store: StudioStore
    let item: ServiceItem
    let length: Double
    let run: DeskRun
    @ObservedObject private var player = TimelinePlayer.shared
    @ObservedObject private var other = OtherMac.shared
    @ObservedObject private var timecode = TimecodeInput.shared
    @ObservedObject private var view = TimelineBarState.shared

    /// A time as the Timeline shows it: 1:05.3, or 1:05 on the ruler.
    static func clock(_ seconds: Double, tenths: Bool = true) -> String {
        let total = max(0, seconds)
        let minutes = Int(total) / 60
        let rest = total - Double(minutes * 60)
        let secondsText = tenths ? String(format: "%04.1f", rest) : String(format: "%02d", Int(rest))
        return "\(minutes):\(secondsText)"
    }

    private var timeline: TimelineStatus { other.timeline }
    private var playingHere: Bool { timeline.playing && timeline.itemID == item.id }
    private var timing: SongTiming { item.timing ?? SongTiming() }

    var body: some View {
        HStack(spacing: 6) {
            Button { run("rewind_timeline", ["item_id": item.id]) } label: { Image(systemName: "backward.end.fill") }
                .buttonStyle(DeskIconButton(size: 26)).deskIcon("Go to beginning")
            Button {
                if playingHere { run("stop_timeline", [:]) } else { run("play_timeline", ["item_id": item.id]) }
            } label: { Image(systemName: playingHere ? "stop.fill" : "play.fill") }
                .buttonStyle(DeskIconButton(size: 26, active: playingHere)).deskIcon(playingHere ? "Stop" : "Play")
            Button { run("set_timeline_recording", ["recording": !timeline.recording, "item_id": item.id]) } label: { Image(systemName: "record.circle") }
                .buttonStyle(DeskIconButton(size: 26, tint: timeline.recording ? Desk.live : nil, active: timeline.recording))
                .deskIcon(timeline.recording ? "Stop recording slides" : "Record slides as you take them while the timeline plays")
            Button { run("set_timeline", ["item_id": item.id, "loop": timing.loops != true]) } label: { Image(systemName: "repeat") }
                .buttonStyle(DeskIconButton(size: 26, active: timing.loops == true)).deskIcon(timing.loops == true ? "Stop looping" : "Loop")
            Button { run("set_timeline", ["item_id": item.id, "timecode": timing.timecode != true]) } label: { Image(systemName: "clock.arrow.2.circlepath") }
                .buttonStyle(DeskIconButton(size: 26, active: timing.timecode == true))
                .deskIcon(timing.timecode == true ? "Stop following timecode" : "Follow timecode from Settings › Inputs › Timecode")
            if timing.timecode == true {
                Text("Starts at").font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
                CommitField(prompt: "00:00:00:00", value: Timecode.text(seconds: timing.timecodeStart ?? 0, frames: timecode.frameCount),
                            width: 92, monospaced: true) { text in
                    if let seconds = Timecode.seconds(from: text, frames: timecode.frameCount), seconds >= 0, seconds < 86_400 {
                        run("set_timeline", ["item_id": item.id, "timecode_start": seconds])
                    }
                }
                .help("The incoming timecode at which this timeline starts, as hours, minutes, seconds and frames")
                if timecode.followingItemID == item.id {
                    DeskPill(text: "TIMECODE", color: Desk.secondary)
                        .help("Incoming timecode is playing this timeline")
                } else if timecode.state == .notEngaged {
                    Button("Set up…") { run("open_settings", ["page": SettingsPage.timecode.rawValue]) }
                        .buttonStyle(DeskControl())
                        .help("Turn on timecode in Settings › Inputs › Timecode")
                }
            }
            TimelineView(.periodic(from: .now, by: other.isRunning && timeline.playing ? 0.1 : 60)) { _ in
                Text(Self.clock(timeline.position(in: item)) + " / " + Self.clock(length, tenths: false))
                    .accessibilityLabel("Playhead at \(Self.clock(timeline.position(in: item))) of \(Self.clock(length, tenths: false))")
            }
            .font(Desk.font(size: 12, weight: .semibold, design: .monospaced)).monospacedDigit()
            .foregroundStyle(playingHere ? Desk.primary : Desk.secondary)
            .padding(.horizontal, 6)
            Text("Duration").font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
            NumberField(value: timing.duration ?? length, width: 52) { seconds in
                run("set_timeline", ["item_id": item.id, "duration": max(0, min(SongTiming.longest, seconds))])
            }
            .help("Seconds the timeline runs. Enter 0 to fit the audio.")
            Text("s").font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
            if let id = view.selectedCueID, let cue = selectedCue(id) {
                DeskRule(vertical: true).frame(height: 18).padding(.horizontal, 4)
                Text(cue.name).font(Desk.font(size: 11.5, weight: .semibold)).foregroundStyle(Desk.primary).lineLimit(1)
                Text("at").font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
                NumberField(value: cue.time, width: 56, whole: false) { seconds in
                    run("update_timeline_cue", ["item_id": item.id, "cue_id": id, "time": max(0, seconds)])
                }
                .help("Seconds from the start")
                Button { run("remove_timeline_cues", ["item_id": item.id, "cue_ids": [id]]) } label: { Image(systemName: "trash") }
                    .buttonStyle(DeskIconButton(size: 24, tint: Desk.live)).deskIcon("Remove \(cue.name)")
            }
            if let issue = timeline.issue, timeline.itemID == item.id {
                Text(issue).font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            Image(systemName: "minus.magnifyingglass").font(Desk.font(size: 10.5)).foregroundStyle(Desk.quiet)
            Slider(value: Binding(get: { view.zoom }, set: { run("set_timeline_view", ["zoom": $0]) }), in: 0...1)
                .controlSize(.small).frame(width: 110)
                .accessibilityLabel("Timeline zoom")
            Image(systemName: "plus.magnifyingglass").font(Desk.font(size: 10.5)).foregroundStyle(Desk.quiet)
        }
    }

    /// The selected cue's name and time, as the Timeline names it.
    private func selectedCue(_ id: String) -> (name: String, time: Double)? {
        if let index = timing.cues.firstIndex(where: { $0.id == id }) { return ("Cue \(index + 1)", timing.cues[index].time) }
        if let cue = timing.media?.first(where: { $0.id == id }) {
            return (store.service.media.first { $0.id == cue.mediaID }?.name ?? "Media", cue.time)
        }
        if let cue = timing.actions?.first(where: { $0.id == id }) { return (ActionCatalog.sentence(cue.action, store: store), cue.time) }
        return nil
    }
}
