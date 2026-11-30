import SwiftUI

struct SlideDesk: View {
    @ObservedObject var store: StudioStore
    let phoneLayout: Bool
    @Binding var showTransparency: Bool
    @ObservedObject private var layout = SlideViewSettings.shared
    @ObservedObject private var playback = PlaybackButtonSettings.shared
    @State private var dropPreview = SlideDropPreview()
    @State private var customTiming: SlideTimingTarget?
    @State private var customSeconds = ""
    let run: DeskRun
    let show: ShowDeskSheet

    var body: some View {
        GeometryReader { geo in
            let tight = geo.size.width < 500
            let margin = OperatorAppearance.shared.number(.gridMargin)
            let scale = SlideGridScale(available: max(1, geo.size.width - 2 * margin))
            let cues = CueHighlights(store: store, playback: playback)
            VStack(alignment: .leading, spacing: 0) {
                if let item = store.selectedItem {
                    itemHeading(item, tight: tight)
                    gridHeading(item)
                    Group {
                        if item.slides.isEmpty {
                            DeskEmpty(icon: "rectangle.on.rectangle", title: "No slides yet",
                                      action: "Add slide", tapped: { show(.addSlide(item)) })
                                .deskMediaDrop(store: store, target: .append(item.id))
                        } else if useList {
                            phoneCues(item, tall: phoneLayout && geo.size.height > 445, cues: cues)
                        } else {
                            ScrollView {
                                let row = scale.row(at: layout.sliderPosition(in: scale))
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 1), spacing: 0), count: row.columns),
                                          alignment: .leading, spacing: OperatorAppearance.shared.number(.rowSpacing)) {
                                    ForEach(Array(item.slides.enumerated()), id: \.element.id) { index, slide in
                                        tile(item: item, slide: slide, index: index, cues: cues)
                                            .padding(.horizontal, row.gutter / 2)
                                            .deskSlideDrop(store: store, item: item, index: index, axis: .horizontal,
                                                           columns: row.columns, preview: dropPreview)
                                    }
                                }.padding(.horizontal, margin + row.inset - row.gutter / 2).padding(.top, 4)
                                dropLane(item).padding(.horizontal, margin + row.inset)
                            }
                            .accessibilityIdentifier("run-slide-grid")
                        }
                    }
                    // Slides scroll beneath the floating transition and zoom controls.
                    .safeAreaInset(edge: .bottom, spacing: 0) { footer(scale: scale) }
                } else {
                    DeskEmpty(icon: "rectangle.stack", title: "Select a service item",
                              action: "Add service item", tapped: { show(.addItem) })
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .onChange(of: scale.available, initial: true) { _, width in layout.setAvailableWidth(width) }
        }
        .onChange(of: store.selectedItem?.slides.map(\.id)) { _, _ in dropPreview.clear() }
        .onChange(of: useList) { _, _ in dropPreview.clear() }
        .onDisappear { dropPreview.clear() }
        .alert("Custom slide timing", isPresented: Binding(
            get: { customTiming != nil }, set: { if !$0 { customTiming = nil } }
        ), presenting: customTiming) { target in
            TextField("Seconds", text: $customSeconds)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .accessibilityLabel("Seconds before advancing")
            Button("Cancel", role: .cancel) {}
            Button("Apply") {
                if let seconds = validCustomSeconds { target.set(seconds: seconds, run: run) }
            }.disabled(validCustomSeconds == nil)
        } message: { target in
            switch target {
            case .slide: Text("Set how many seconds this slide stays on screen (0.1–3,600).")
            case .presentation: Text("Set how many seconds each slide in this presentation stays on screen (0.1–3,600).")
            }
        }
    }

    private var validCustomSeconds: Double? {
        let input = customSeconds.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let seconds = input.wholeMatch(of: FloatingPointFormatStyle<Double>.number)?.output,
              (SlideTiming.minimum...SlideTiming.maximum).contains(seconds) else { return nil }
        return seconds
    }

    private func enterCustomTiming(_ target: SlideTimingTarget, _ seconds: Double?) {
        let initial = seconds.flatMap { $0 > 0 ? $0 : nil } ?? 10
        customSeconds = initial.formatted(.number.grouping(.never).precision(.fractionLength(0...15)))
        customTiming = target
    }

    private func itemHeading(_ item: ServiceItem, tight: Bool) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(store.service.title).lineLimit(1)
                    Image(systemName: "chevron.right").font(Desk.font(size: 8, weight: .bold)).foregroundStyle(Desk.quiet)
                    Text(item.section).lineLimit(1)
                }.font(Desk.font(size: 11, weight: .medium)).foregroundStyle(Desk.secondary)
                HStack(spacing: 9) {
                    Text(item.title).font(Desk.font(size: tight ? 21 : 25, weight: .bold))
                        .tracking(-0.5).lineLimit(2).minimumScaleFactor(0.78)
                    Menu {
                        Picker("Playback layer", selection: Binding(get: { item.playsAsAnnouncement }, set: { enabled in
                            run("edit_presentation", ["item_id": item.id, "announcement_mode": enabled ? "include" : "exclude"])
                        })) {
                            Text("Slide").tag(false)
                            Text("Announcements").tag(true)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: item.playsAsAnnouncement ? "megaphone" : itemSymbol(item.kind))
                            if !tight {
                                Text(item.playsAsAnnouncement ? "Announcements" : (item.kind == .announcement ? "Slide" : item.kind.rawValue.capitalized))
                            }
                            Image(systemName: "chevron.down").font(Desk.font(size: 8, weight: .semibold))
                        }
                        .font(Desk.font(size: 10.5, weight: .semibold)).foregroundStyle(itemTint(item.kind))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(itemTint(item.kind).opacity(0.14), in: Capsule())
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Presentation playback layer")
                    .accessibilityValue(item.playsAsAnnouncement ? "Announcements" : "Slide")
                    .help("Choose this presentation’s playback layer")
                }
            }
            Spacer(minLength: 4)
            Button { TransitionEditTarget.presentation(item.id).open(in: store) } label: {
                if tight { Image(systemName: "circle.lefthalf.filled") }
                else { Label("Transition", systemImage: "circle.lefthalf.filled") }
            }
            .buttonStyle(DeskControl(floating: true)).accessibilityLabel("Presentation transitions")
            .accessibilityIdentifier("presentation-transitions")
            if !phoneLayout {
                Button {
                    if let selected = store.selectedSlide { show(.editSlide(selected)) }
                } label: { Label("Edit", systemImage: "pencil") }
                .buttonStyle(DeskControl(floating: true)).disabled(store.selectedSlide == nil).deskIcon("Edit")
            }
        }
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 8)
    }

    private func gridHeading(_ item: ServiceItem) -> some View {
        HStack(spacing: 4) {
            Text("Slides").font(Desk.font(size: 12, weight: .semibold)).foregroundStyle(Desk.secondary)
            Text("\(item.slides.count)").font(Desk.font(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(Desk.secondary)
                .padding(.horizontal, 6).padding(.vertical, 2).background(.white.opacity(0.08), in: Capsule())
                .padding(.leading, 3)
            Spacer()
            SlideTimingMenu(item: item, slide: store.selectedSlide, run: run, enterCustom: enterCustomTiming)
            Button { show(.addSlide(item)) } label: {
                Image(systemName: "plus")
            }.buttonStyle(DeskIconButton(size: 26)).deskIcon("Add slide")
            HStack(spacing: 1) {
                layoutButton(.grid, symbol: "square.grid.2x2", active: !useList)
                layoutButton(.list, symbol: "list.bullet", active: useList)
            }.padding(2).background(.white.opacity(0.06), in: Desk.rounded(8)).padding(.horizontal, 4)
            Menu {
                Toggle("Show transparency", isOn: $showTransparency)
                Button("Reset thumbnail size") { run("reset_thumbnail_size", [:]) }
                Divider()
                Button("Edit service item") { show(.editItem(item)) }
                Button("Undo") { run("undo", [:]) }.disabled(!store.canUndo)
                Button("Redo") { run("redo", [:]) }.disabled(!store.canRedo)
            } label: {
                Image(systemName: "slider.horizontal.3").frame(width: 24, height: 26)
            }.menuStyle(.borderlessButton).fixedSize().deskIcon("Slide view options")
        }.padding(.horizontal, 16).frame(height: 34)
    }

    private func phoneCues(_ item: ServiceItem, tall: Bool, cues: CueHighlights) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if tall, let slide = store.selectedSlide {
                    ZStack(alignment: .topLeading) {
                        SlideCanvas(slide: slide, media: store.media(for: slide), showTransparency: showTransparency)
                            .deskPreviewFrame(ring: Desk.accent)
                        badge("Selected", color: Desk.accent)
                    }
                    .frame(maxHeight: 186)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 8)
                    .accessibilityLabel("Selected slide, \(slide.text)")
                }
                ForEach(Array(item.slides.enumerated()), id: \.element.id) { index, slide in
                    let selected = store.selectedSlide?.id == slide.id
                    let cue = cues.marker(for: slide.id)
                    Button { take(slide) } label: {
                        HStack(spacing: 10) {
                            Text(String(format: "%02d", index + 1))
                                .font(Desk.font(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(selected ? Desk.accent : Desk.quiet)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 7) {
                                    if item.playsAsAnnouncement(slide) {
                                        Image(systemName: "megaphone").foregroundStyle(Desk.secondary).accessibilityLabel("Announcement")
                                    }
                                    Text(slide.label).font(Desk.font(size: 10, weight: .semibold))
                                        .foregroundStyle(selected ? Desk.accent : Desk.secondary)
                                    if let cue {
                                        DeskPill(text: cue.title, color: cue.color, filled: cue.live, label: Desk.label(on: .live))
                                    }
                                    SlideTimingLabel(slide: slide)
                                }
                                Text(slide.text.isEmpty ? (slide.hasAssignedMedia ? "Media cue" : slide.label) : slide.text.replacingOccurrences(of: "\n", with: " "))
                                    .font(Desk.font(size: 14, weight: selected ? .semibold : .regular)).lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 1)
                            if selected { Image(systemName: "checkmark").font(Desk.font(size: 10, weight: .bold)).foregroundStyle(Desk.accent) }
                        }.padding(.horizontal, 10).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 47, alignment: .leading)
                        .background {
                            Desk.rounded(9).fill(selected ? Desk.selected : .white.opacity(0.045))
                                .operatorFeedback(for: selected)
                        }
                        .overlay {
                            Desk.rounded(9).strokeBorder(cue?.color.opacity(0.7) ?? (selected ? Desk.accent.opacity(0.5) : .clear), lineWidth: 1)
                                .allowsHitTesting(false)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .deskSlideDrag(slide.id)
                    .padding(.bottom, 4)
                    .deskSlideDrop(store: store, item: item, index: index, axis: .vertical, preview: dropPreview)
                    .accessibilityLabel("Slide \(index + 1), \(slide.label)")
                    .accessibilityValue(cue?.title ?? (selected ? "Selected" : ""))
                    .accessibilityHint(slide.text)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .contextMenu {
                        Button("Edit slide") { show(.editSlide(slide)) }
                        ApplyThemeMenu(store: store, target: ["slide_id": slide.id], run: run)
                        announcementToggle(item: item, slide: slide)
                        Button("Slide transitions…") { TransitionEditTarget.slide(item.id, slide.id).open(in: store) }
                        slideTimingMenu(slide)
                        Button("Move earlier") { run("move_slide", ["slide_id": slide.id, "to_index": index - 1]) }
                            .disabled(index == 0)
                        Button("Move later") { run("move_slide", ["slide_id": slide.id, "to_index": index + 1]) }
                            .disabled(index + 1 == item.slides.count)
                    }
                }
                dropLane(item)
            }.padding(.horizontal, 14).padding(.bottom, 6)
        }
    }

    private func tile(item: ServiceItem, slide: StudioSlide, index: Int, cues: CueHighlights) -> some View {
        let selected = store.selectedSlide?.id == slide.id
        let cue = cues.marker(for: slide.id)
        let outline = cue?.color ?? (selected ? Desk.accent : nil)
        return Button {
            take(slide)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topLeading) {
                    Color.black.aspectRatio(16.0 / 9, contentMode: .fit)
                        .overlay {
                            SlideCanvas(slide: slide, media: store.media(for: slide),
                                        showTransparency: showTransparency, emphasizesSongLyrics: item.kind == .song)
                                .allowsHitTesting(false)
                        }
                        .deskPreviewFrame(ring: outline, emphasized: cue != nil || selected)
                    if let cue { badge(cue.title, color: cue.color, filled: cue.live) }
                    else if selected { badge("Selected", color: Desk.accent) }
                }
                HStack(spacing: 6) {
                    Text(String(format: "%02d", index + 1))
                        .font(Desk.font(size: 10, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(cue?.color ?? (selected ? Desk.accent : Desk.quiet))
                    Circle().fill(itemTint(item.kind).opacity(0.85)).frame(width: 4, height: 4)
                    if item.playsAsAnnouncement(slide) {
                        Image(systemName: "megaphone").font(Desk.font(size: 10))
                            .foregroundStyle(Desk.secondary).accessibilityLabel("Announcement")
                    }
                    Text(slide.label).font(Desk.font(size: 11, weight: .medium))
                        .foregroundStyle(selected || cue != nil ? Desk.primary : Desk.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                    SlideTimingLabel(slide: slide)
                }.padding(.horizontal, 3)
            }.contentShape(Rectangle())
        }
        .buttonStyle(DeskTileButton())
        .accessibilityLabel("Slide \(index + 1), \(slide.label)")
        .accessibilityValue(cue?.title ?? (selected ? "Selected" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .deskSlideDrag(slide.id)
        .contextMenu {
            Button("Edit slide") { show(.editSlide(slide)) }
            ApplyThemeMenu(store: store, target: ["slide_id": slide.id], run: run)
            announcementToggle(item: item, slide: slide)
            Button("Slide transitions…") { TransitionEditTarget.slide(item.id, slide.id).open(in: store) }
            slideTimingMenu(slide)
            Button("Move earlier") { run("move_slide", ["slide_id": slide.id, "to_index": index - 1]) }
                .disabled(index == 0)
            Button("Move later") { run("move_slide", ["slide_id": slide.id, "to_index": index + 1]) }
                .disabled(index + 1 == item.slides.count)
        }
    }

    private func slideTimingMenu(_ slide: StudioSlide) -> some View {
        Menu("Auto-advance") {
            SlideTimingOptions(target: .slide(slide.id), seconds: slide.autoAdvanceSeconds ?? 0,
                              run: run, enterCustom: enterCustomTiming)
        }
    }

    private func announcementToggle(item: ServiceItem, slide: StudioSlide) -> some View {
        Toggle("Play as Announcement", isOn: Binding(get: { item.playsAsAnnouncement(slide) }, set: { enabled in
            let mode = AnnouncementMode(included: enabled, inheriting: item.playsAsAnnouncement)
            run("edit_slide", ["slide_id": slide.id, "announcement_mode": mode.rawValue])
        }))
    }

    private func take(_ slide: StudioSlide) {
        if playback.scope == .service {
            run("take_service_slide", ["slide_id": slide.id])
        } else if let output = store.selectedOutput {
            run("show_slide", ["output_id": output.id, "slide_id": slide.id])
        }
    }

    private func badge(_ text: String, color: Color, filled: Bool = false) -> some View {
        HStack(spacing: 4) {
            if !filled { Circle().fill(color).frame(width: 5, height: 5) }
            Text(text).font(Desk.font(size: 9, weight: .heavy)).tracking(0.6).textCase(.uppercase)
        }.foregroundStyle(filled ? Desk.label(on: .live) : color)
            .padding(.vertical, 3.5).padding(.horizontal, 7)
            .background { if filled { Capsule().fill(color) } else { Capsule().fill(.black.opacity(0.72)) } }
            .padding(7)
    }

    private var useList: Bool { layout.layout == .list || (layout.layout == .automatic && phoneLayout) }

    private func layoutButton(_ mode: SlideLayout, symbol: String, active: Bool) -> some View {
        Button { run("set_slide_view", ["layout": mode.rawValue]) } label: {
            Image(systemName: symbol).font(Desk.font(size: 11.5, weight: .medium)).frame(width: 28, height: 22)
                .foregroundStyle(active ? Desk.primary : Desk.quiet)
                .background(.white.opacity(active ? 0.14 : 0), in: Desk.rounded(6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).deskIcon(mode == .grid ? "Grid view" : "List view")
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func dropLane(_ item: ServiceItem) -> some View {
        Color.clear
            .frame(maxWidth: .infinity, minHeight: 26).contentShape(Rectangle())
            .accessibilityLabel("End of presentation")
            .accessibilityIdentifier("media-add-slides")
            .deskMediaDrop(store: store, target: .append(item.id))
    }

    private func footer(scale: SlideGridScale) -> some View {
        HStack(spacing: 9) {
            TransitionFooterControls(store: store)
            Spacer(minLength: 0)
            if !useList {
                Image(systemName: "square.grid.3x3").accessibilityHidden(true)
                Slider(value: Binding(get: { layout.sliderPosition(in: scale) },
                                      set: { run("set_slide_view", ["zoom": $0]) }), in: 0...1)
                    .frame(width: min(240, max(90, scale.available * 0.28)))
                    .controlSize(.small).accessibilityLabel("Thumbnail size")
                    .help("Resize slide previews")
                Image(systemName: "square.grid.2x2").accessibilityHidden(true)
            }
        }
        .font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary)
        .padding(.horizontal, 14).frame(height: 38)
        .deskGlass(in: Capsule())
        .padding(.horizontal, phoneLayout ? 8 : 12).padding(.top, 6).padding(.bottom, phoneLayout ? 6 : Desk.panelInset)
    }

}

private struct CueHighlights {
    let current: String?
    let next: String?

    @MainActor
    init(store: StudioStore, playback: PlaybackButtonSettings) {
        let current = playback.currentSlideID(in: store)
        self.current = current
        if let timed = Self.nextTimedSlide(in: store, scope: playback.scope) {
            next = timed
            return
        }
        let ordered = store.service.items.flatMap(\.slides)
        if let current, let index = ordered.firstIndex(where: { $0.id == current }), ordered.indices.contains(index + 1) {
            next = ordered[index + 1].id
        } else {
            next = nil
        }
    }

    @MainActor
    private static func nextTimedSlide(in store: StudioStore, scope: PlaybackScope) -> String? {
        let targets = scope == .service ? store.outputs.filter { $0.displayLook.followsService } : [store.selectedOutput].compactMap { $0 }
        for output in targets {
            let takeID: String?
            if scope == .service {
                takeID = store.servicePlaybackTakeID
            } else if let position = output.announcementPlayback, position.serviceID == store.service.id {
                takeID = position.takeID
            } else {
                takeID = output.cue(in: store.service)?.takeID
            }
            guard let takeID else { continue }
            let channel: LiveChannel
            if output.channels?.announcement?.takeID == takeID { channel = .announcement }
            else if output.live?.takeID == takeID { channel = .slide }
            else { continue }
            if output.displayLook.visibleLayers.contains(channel),
               let next = store.nextTimedSlideID(outputID: output.id, channel: channel) { return next }
        }
        return nil
    }

    func marker(for id: String) -> (title: String, color: Color, live: Bool)? {
        if id == current { return ("Live", Desk.live, true) }
        if id == next { return ("Next", Desk.next, false) }
        return nil
    }
}
