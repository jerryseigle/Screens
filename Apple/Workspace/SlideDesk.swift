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
            // The Flow Editor takes a column on the left, and the slides fit the room that is left.
            let flowWidth: CGFloat = showsFlowEditor && store.selectedItem != nil ? min(400, max(260, geo.size.width * 0.38)) : 0
            let scale = layout.scale(for: max(1, geo.size.width - flowWidth - 2 * margin))
            let cues = CueHighlights(store: store, playback: playback)
            VStack(alignment: .leading, spacing: 0) {
                if let item = store.selectedItem {
                    let entries = item.arrangedSlides
                    let marks = SlideMarks(entries: entries, cues: cues, selectedSlideID: store.selectedSlide?.id)
                    itemHeading(item, tight: tight)
                    if layout.showsArrangements { ArrangementBar(store: store, item: item, cues: cues, run: run) }
                    if showsTimeline { TimelineBar(store: store, item: item, run: run) }
                    gridHeading(item, entries: entries)
                    HStack(alignment: .top, spacing: 0) {
                        if flowWidth > 0 {
                            FlowEditorColumn(store: store, item: item, run: run, show: show, enterCustomTiming: enterCustomTiming)
                                .frame(width: flowWidth - margin)
                                .padding(.leading, margin).padding(.bottom, 8)
                        }
                        Group {
                            if item.slides.isEmpty {
                                DeskEmpty(icon: "rectangle.on.rectangle", title: "No slides yet",
                                          action: "Add slide", tapped: { show(.addSlide(item)) })
                                    .deskMediaDrop(store: store, target: .append(item.id))
                            } else if useList {
                                phoneCues(item, entries: entries, tall: phoneLayout && geo.size.height > 445, marks: marks)
                            } else {
                                ScrollView {
                                    let row = scale.row(at: layout.sliderPosition(in: scale))
                                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 1), spacing: 0), count: row.columns),
                                              alignment: .leading, spacing: OperatorAppearance.shared.number(.rowSpacing)) {
                                        ForEach(Array(entries.filter { !$0.leftOut }.enumerated()), id: \.element.id) { position, entry in
                                            reorderable(tile(item: item, entry: entry, number: position + 1, marks: marks, arranged: entries.isArranged)
                                                .padding(.horizontal, row.gutter / 2),
                                                        item: item, entry: entry, axis: .horizontal, columns: row.columns, arranged: entries.isArranged)
                                        }
                                        let leftOut = entries.filter(\.leftOut)
                                        if !leftOut.isEmpty {
                                            Section {
                                                ForEach(leftOut) { entry in
                                                    tile(item: item, entry: entry, number: entry.slideIndex + 1, marks: marks, arranged: true)
                                                        .padding(.horizontal, row.gutter / 2)
                                                }
                                            } header: { leftOutHeader(item).padding(.horizontal, row.gutter / 2) }
                                        }
                                    }.padding(.horizontal, margin + row.inset - row.gutter / 2).padding(.top, 4)
                                    dropLane(item).padding(.horizontal, margin + row.inset)
                                }
                                .accessibilityIdentifier("run-slide-grid")
                            }
                        }
                        // Slides scroll beneath the floating transition and zoom controls.
                        .safeAreaInset(edge: .bottom, spacing: 0) { footer(scale: scale) }
                    }
                } else {
                    DeskEmpty(icon: "rectangle.stack", title: "Select a service item",
                              action: "Add service item", tapped: { show(.addItem) })
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .onChange(of: scale.available, initial: true) { _, width in layout.setAvailableWidth(width) }
                .onChange(of: phoneLayout, initial: true) { _, compact in layout.currentPhoneLayout = compact }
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

    /// The Timeline shows above the slides in Run on a Mac-sized window, as the Flow Editor does.
    private var showsTimeline: Bool {
        layout.showsTimeline && !phoneLayout && DeskNavigation.shared.destination == .run
    }

    /// The Flow Editor shows beside the slides in Run on a Mac-sized window, not in Show mode or on a phone.
    private var showsFlowEditor: Bool {
        layout.showsFlowEditor && !phoneLayout && DeskNavigation.shared.destination == .run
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
            Button { run("set_slide_view", ["arrangements": !layout.showsArrangements]) } label: {
                Group {
                    if tight { Image(systemName: "rectangle.split.3x1") }
                    else { Label("Arrangements", systemImage: "rectangle.split.3x1") }
                }.foregroundStyle(layout.showsArrangements ? Desk.accent : Desk.primary)
            }
            .buttonStyle(DeskControl(floating: true))
            .accessibilityLabel("Arrangements").accessibilityAddTraits(layout.showsArrangements ? .isSelected : [])
            .help(layout.showsArrangements ? "Hide the arrangement bar" : "Show the song's sections and arrangements above the slides")
            if !phoneLayout && DeskNavigation.shared.destination == .run {
                Button { run("set_slide_view", ["timeline": !layout.showsTimeline]) } label: {
                    Group {
                        if tight { Image(systemName: "timeline.selection") }
                        else { Label("Timeline", systemImage: "timeline.selection") }
                    }.foregroundStyle(layout.showsTimeline ? Desk.accent : Desk.primary)
                }
                .buttonStyle(DeskControl(floating: true))
                .accessibilityLabel("Timeline").accessibilityAddTraits(layout.showsTimeline ? .isSelected : [])
                .help(layout.showsTimeline ? "Hide the Timeline" : "Show the presentation's cues in time with the music, to play and record them")
                Button { run("set_slide_view", ["flow_editor": !layout.showsFlowEditor]) } label: {
                    Group {
                        if tight { Image(systemName: "text.justify.left") }
                        else { Label("Flow Editor", systemImage: "text.justify.left") }
                    }.foregroundStyle(layout.showsFlowEditor ? Desk.accent : Desk.primary)
                }
                .buttonStyle(DeskControl(floating: true))
                .accessibilityLabel("Flow Editor").accessibilityAddTraits(layout.showsFlowEditor ? .isSelected : [])
                .help(layout.showsFlowEditor ? "Hide the Flow Editor" : "Show every slide's words in one column, to edit them and split and join slides")
            }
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

    private func gridHeading(_ item: ServiceItem, entries: [ArrangedSlide]) -> some View {
        HStack(spacing: 4) {
            Text("Slides").font(Desk.font(size: 12, weight: .semibold)).foregroundStyle(Desk.secondary)
            Text("\(entries.filter { !$0.leftOut }.count)").font(Desk.font(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(Desk.secondary)
                .padding(.horizontal, 6).padding(.vertical, 2).background(.white.opacity(0.08), in: Capsule())
                .padding(.leading, 3)
            if let arrangement = item.chosenArrangement, entries.isArranged {
                Text("in \(arrangement.name)").font(Desk.font(size: 11)).foregroundStyle(Desk.quiet).lineLimit(1).padding(.leading, 3)
            }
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

    private func phoneCues(_ item: ServiceItem, entries: [ArrangedSlide], tall: Bool, marks: SlideMarks) -> some View {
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
                ForEach(Array(entries.filter { !$0.leftOut }.enumerated()), id: \.element.id) { position, entry in
                    reorderable(listRow(item: item, entry: entry, number: position + 1, marks: marks, arranged: entries.isArranged),
                                item: item, entry: entry, axis: .vertical, columns: nil, arranged: entries.isArranged)
                }
                let leftOut = entries.filter(\.leftOut)
                if !leftOut.isEmpty {
                    leftOutHeader(item)
                    ForEach(leftOut) { entry in listRow(item: item, entry: entry, number: entry.slideIndex + 1, marks: marks, arranged: true) }
                }
                dropLane(item)
            }.padding(.horizontal, 14).padding(.bottom, 6)
        }
    }

    private func listRow(item: ServiceItem, entry: ArrangedSlide, number: Int, marks: SlideMarks, arranged: Bool) -> some View {
        let slide = item.slides[entry.slideIndex]
        let selected = marks.selected == entry.id
        let cue = marks.marker(for: entry)
        return Button { take(slide, entry: entry, arranged: arranged) } label: {
            HStack(spacing: 10) {
                Text(String(format: "%02d", number))
                    .font(Desk.font(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(selected ? Desk.accent : Desk.quiet)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        if item.playsAsAnnouncement(slide) {
                            Image(systemName: "megaphone").foregroundStyle(Desk.secondary).accessibilityLabel("Announcement")
                        }
                        SlideStateMarks(slide: slide)
                        if let section = item.section(of: slide) {
                            Circle().fill(Color(slideHex: section.color)).frame(width: 6, height: 6).accessibilityHidden(true)
                        }
                        SlideCaption(item: item, slide: slide, labels: store.showSetup.sectionsAndLabels, size: 10, weight: .semibold,
                                     color: selected ? Desk.accent : Desk.secondary)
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
        .opacity(slide.isDisabled ? 0.45 : entry.leftOut ? 0.6 : 1)
        .deskSlideDrag(slide.id)
        .padding(.bottom, 4)
        .accessibilityLabel("Slide \(number), \(item.caption(of: slide))")
        .accessibilityValue(cue?.title ?? (selected ? "Selected" : entry.leftOut ? "Not in this arrangement" : ""))
        .accessibilityHint(slide.text)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu { slideMenu(item: item, slide: slide, arranged: arranged) }
        .modifier(SectionLabelEditorAnchor(store: store, item: item, slideID: slide.id, first: entry.occurrence == 1, run: run))
        .modifier(SlideHotKeyEditorAnchor(store: store, itemID: item.id, slideID: slide.id, first: entry.occurrence == 1, run: run))
    }

    private func tile(item: ServiceItem, entry: ArrangedSlide, number: Int, marks: SlideMarks, arranged: Bool) -> some View {
        let slide = item.slides[entry.slideIndex]
        let selected = marks.selected == entry.id
        let cue = marks.marker(for: entry)
        let outline = cue?.color ?? (selected ? Desk.accent : nil)
        let section = item.section(of: slide)
        return Button {
            take(slide, entry: entry, arranged: arranged)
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
                .overlay(alignment: .topTrailing) {
                    if let key = slide.hotKey { HotKeyCap(letter: key, size: 11).padding(7) }
                }
                HStack(spacing: 6) {
                    Text(String(format: "%02d", number))
                        .font(Desk.font(size: 10, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(cue?.color ?? (selected ? Desk.accent : Desk.quiet))
                    Circle().fill(section.map { Color(slideHex: $0.color) } ?? itemTint(item.kind).opacity(0.85))
                        .frame(width: section == nil ? 4 : 6, height: section == nil ? 4 : 6)
                        .accessibilityHidden(true)
                    if item.playsAsAnnouncement(slide) {
                        Image(systemName: "megaphone").font(Desk.font(size: 10))
                            .foregroundStyle(Desk.secondary).accessibilityLabel("Announcement")
                    }
                    SlideStateMarks(slide: slide, showsHotKey: false)
                    SlideCaption(item: item, slide: slide, labels: store.showSetup.sectionsAndLabels, size: 11, weight: .medium,
                                 color: selected || cue != nil ? Desk.primary : Desk.secondary)
                    Spacer(minLength: 0)
                    SlideTimingLabel(slide: slide)
                }.padding(.horizontal, 3)
            }.contentShape(Rectangle())
        }
        .buttonStyle(DeskTileButton())
        .opacity(slide.isDisabled ? 0.45 : entry.leftOut ? 0.6 : 1)
        .accessibilityLabel("Slide \(number), \(item.caption(of: slide))")
        .accessibilityValue(cue?.title ?? (selected ? "Selected" : entry.leftOut ? "Not in this arrangement" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .deskSlideDrag(slide.id)
        .contextMenu { slideMenu(item: item, slide: slide, arranged: arranged) }
        .modifier(SectionLabelEditorAnchor(store: store, item: item, slideID: slide.id, first: entry.occurrence == 1, run: run))
        .modifier(SlideHotKeyEditorAnchor(store: store, itemID: item.id, slideID: slide.id, first: entry.occurrence == 1, run: run))
    }

    @ViewBuilder
    private func slideMenu(item: ServiceItem, slide: StudioSlide, arranged: Bool) -> some View {
        SlideMenuItems(store: store, item: item, slide: slide, arranged: arranged, run: run, show: show, enterCustomTiming: enterCustomTiming)
    }

    /// Slides can be dragged to a new place only in the master; in an arrangement the bar sets the order.
    @ViewBuilder
    private func reorderable<Content: View>(_ content: Content, item: ServiceItem, entry: ArrangedSlide, axis: Axis, columns: Int?,
                                            arranged: Bool) -> some View {
        if arranged {
            content
        } else {
            content.deskSlideDrop(store: store, item: item, index: entry.slideIndex, axis: axis, columns: columns, preview: dropPreview)
        }
    }

    private func leftOutHeader(_ item: ServiceItem) -> some View {
        HStack(spacing: 8) {
            SectionCaption(label: "Not in \(item.chosenArrangement?.name ?? "this arrangement")")
            Text("Click one to call it anyway; Next carries on from there.").font(Desk.font(size: 11)).foregroundStyle(Desk.quiet)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 14).padding(.bottom, 6)
    }

    private func take(_ slide: StudioSlide, entry: ArrangedSlide, arranged: Bool) {
        // A disabled slide never goes live, so clicking it only selects it.
        if slide.isDisabled {
            run("select_slide", ["slide_id": slide.id])
        } else if playback.scope == .service {
            var args: JSONRecord = ["slide_id": slide.id]
            // A repeated chorus says which time it is, so Next carries on from that place in the arrangement.
            if arranged, !entry.leftOut { args["occurrence"] = entry.occurrence }
            run("take_service_slide", args)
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

    private var useList: Bool { layout.effectiveLayout(phoneLayout: phoneLayout) == .list }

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

/// Which entry in the grid's order carries Live, Next and Selected, so only one copy of a repeated chorus is marked.
private struct SlideMarks {
    let live: String?
    let next: String?
    let selected: String?

    init(entries: [ArrangedSlide], cues: CueHighlights, selectedSlideID: String?) {
        func find(_ slideID: String?, _ occurrence: Int) -> String? {
            guard let slideID else { return nil }
            return (entries.first { $0.slideID == slideID && $0.occurrence == occurrence } ?? entries.first { $0.slideID == slideID })?.id
        }
        live = find(cues.current, cues.currentOccurrence)
        next = find(cues.next, cues.nextOccurrence)
        selected = selectedSlideID != nil && selectedSlideID == cues.current ? live : find(selectedSlideID, 1)
    }

    func marker(for entry: ArrangedSlide) -> (title: String, color: Color, live: Bool)? {
        if entry.id == live { return ("Live", Desk.live, true) }
        if entry.id == next { return ("Next", Desk.next, false) }
        return nil
    }
}

private extension Array where Element == ArrangedSlide {
    /// True when an arrangement sets the order, rather than the master.
    var isArranged: Bool { contains { $0.passIndex != nil } }
}
