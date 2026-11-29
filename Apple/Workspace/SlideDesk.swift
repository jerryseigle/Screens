import SwiftUI

struct SlideDesk: View {
    @ObservedObject var store: StudioStore
    let phoneLayout: Bool
    @Binding var showTransparency: Bool
    @ObservedObject private var layout = SlideViewSettings.shared
    @ObservedObject private var playback = PlaybackButtonSettings.shared
    @State private var dropPreview = SlideDropPreview()
    let run: DeskRun
    let show: ShowDeskSheet

    var body: some View {
        GeometryReader { geo in
            let tight = geo.size.width < 500
            let margin = OperatorAppearance.shared.number(.gridMargin)
            let scale = SlideGridScale(available: max(1, geo.size.width - 2 * margin))
            let cues = CueHighlights(store: store, current: playback.currentSlideID(in: store))
            VStack(alignment: .leading, spacing: 0) {
                if let item = store.selectedItem {
                    itemHeading(item, tight: tight)
                    DeskRule()
                    gridHeading(item)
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
                            }.padding(.horizontal, margin + row.inset - row.gutter / 2).padding(.top, 2)
                            dropLane(item).padding(.horizontal, margin + row.inset)
                        }
                        .accessibilityIdentifier("run-slide-grid")
                    }
                    DeskRule()
                    footer(scale: scale)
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
        .background(Desk.canvas)
    }

    private func itemHeading(_ item: ServiceItem, tight: Bool) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(store.service.title).lineLimit(1)
                    Image(systemName: "chevron.right").font(Desk.font(size: 8, weight: .bold))
                    Text(item.section).lineLimit(1)
                }.font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
                HStack(spacing: 8) {
                    Text(item.title).font(Desk.font(size: tight ? 22 : 27, weight: .bold))
                        .tracking(-0.85).lineLimit(2).minimumScaleFactor(0.78)
                    if !tight {
                        Label(item.kind.rawValue.capitalized, systemImage: itemSymbol(item.kind))
                            .font(Desk.font(size: 10, weight: .medium)).foregroundStyle(itemTint(item.kind))
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(itemTint(item.kind).opacity(0.09), in: Capsule())
                    }
                }
            }
            Spacer(minLength: 4)
            Button { TransitionEditTarget.presentation(item.id).open(in: store) } label: {
                if tight { Image(systemName: "circle.lefthalf.filled") }
                else { Label("Transition", systemImage: "circle.lefthalf.filled") }
            }
            .buttonStyle(DeskControl()).accessibilityLabel("Presentation transitions")
            .accessibilityIdentifier("presentation-transitions")
            if !phoneLayout {
                Button {
                    if let selected = store.selectedSlide { show(.editSlide(selected)) }
                } label: { Label("Edit", systemImage: "pencil") }
                .buttonStyle(DeskControl()).disabled(store.selectedSlide == nil).deskIcon("Edit")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12).background(Desk.panel)
    }

    private func gridHeading(_ item: ServiceItem) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "square.grid.2x2").font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
            Text("Slides").font(Desk.font(size: 12, weight: .semibold))
            Text("\(item.slides.count)").font(Desk.font(size: 11, design: .monospaced)).foregroundStyle(Desk.quiet)
            Spacer()
            Button { show(.addSlide(item)) } label: {
                Image(systemName: "plus").frame(width: 24, height: 27)
            }.buttonStyle(.plain).deskIcon("Add slide")
            HStack(spacing: 0) {
                layoutButton(.grid, symbol: "square.grid.2x2", active: !useList)
                layoutButton(.list, symbol: "list.bullet", active: useList)
            }.background(Desk.inset, in: RoundedRectangle(cornerRadius: 4))
            Menu {
                Toggle("Show transparency", isOn: $showTransparency)
                Button("Reset thumbnail size") { run("reset_thumbnail_size", [:]) }
                Divider()
                Button("Edit service item") { show(.editItem(item)) }
                Button("Undo") { run("undo", [:]) }.disabled(!store.canUndo)
                Button("Redo") { run("redo", [:]) }.disabled(!store.canRedo)
            } label: {
                Image(systemName: "slider.horizontal.3").frame(width: 24, height: 27)
            }.menuStyle(.borderlessButton).fixedSize().deskIcon("Slide view options")
        }.padding(.horizontal, 14).frame(height: 37)
    }

    private func phoneCues(_ item: ServiceItem, tall: Bool, cues: CueHighlights) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if tall, let slide = store.selectedSlide {
                    ZStack(alignment: .topLeading) {
                        SlideCanvas(slide: slide, media: store.media(for: slide), showTransparency: showTransparency)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                        badge("SELECTED", color: Desk.accent)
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
                                    Text(slide.label).font(Desk.font(size: 10, weight: .semibold))
                                        .foregroundStyle(selected ? Desk.accent : Desk.secondary)
                                    if let cue {
                                        Text(cue.title.uppercased()).font(Desk.font(size: 9, weight: .bold))
                                            .foregroundStyle(cue.color)
                                    }
                                }
                                Text(slide.text.isEmpty ? (slide.hasAssignedMedia ? "Media cue" : slide.label) : slide.text.replacingOccurrences(of: "\n", with: " "))
                                    .font(Desk.font(size: 14, weight: selected ? .semibold : .regular)).lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 1)
                            if selected { Image(systemName: "checkmark").font(Desk.font(size: 10, weight: .bold)).foregroundStyle(Desk.accent) }
                        }.padding(.horizontal, 10).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 47, alignment: .leading)
                        .background(selected ? Desk.selected : Desk.inset, in: RoundedRectangle(cornerRadius: 5))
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
                        Button("Slide transitions…") { TransitionEditTarget.slide(item.id, slide.id).open(in: store) }
                        Button("Move earlier") { run("move_slide", ["slide_id": slide.id, "to_index": index - 1]) }
                            .disabled(index == 0)
                        Button("Move later") { run("move_slide", ["slide_id": slide.id, "to_index": index + 1]) }
                            .disabled(index + 1 == item.slides.count)
                    }
                }
                dropLane(item)
            }.padding(.horizontal, 12).padding(.bottom, 6)
        }
    }

    private func tile(item: ServiceItem, slide: StudioSlide, index: Int, cues: CueHighlights) -> some View {
        let selected = store.selectedSlide?.id == slide.id
        let cue = cues.marker(for: slide.id)
        let outline = cue?.color ?? (selected ? Desk.accent : Desk.edge)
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
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .overlay {
                            RoundedRectangle(cornerRadius: 5)
                                .strokeBorder(outline, lineWidth: cue != nil || selected ? 2 : 1)
                        }
                    if let cue { badge(cue.title.uppercased(), color: cue.color) }
                    else if selected { badge("SELECTED", color: Desk.accent) }
                }
                HStack(spacing: 6) {
                    Text(String(format: "%02d", index + 1))
                        .font(Desk.font(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(Desk.quiet)
                    RoundedRectangle(cornerRadius: 1).fill(itemTint(item.kind).opacity(0.75)).frame(width: 2, height: 9)
                    Text(slide.label).font(Desk.font(size: 11, weight: .medium)).foregroundStyle(Desk.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                }.padding(.horizontal, 2)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Slide \(index + 1), \(slide.label)")
        .accessibilityValue(cue?.title ?? (selected ? "Selected" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .deskSlideDrag(slide.id)
        .contextMenu {
            Button("Edit slide") { show(.editSlide(slide)) }
            ApplyThemeMenu(store: store, target: ["slide_id": slide.id], run: run)
            Button("Slide transitions…") { TransitionEditTarget.slide(item.id, slide.id).open(in: store) }
            Button("Move earlier") { run("move_slide", ["slide_id": slide.id, "to_index": index - 1]) }
                .disabled(index == 0)
            Button("Move later") { run("move_slide", ["slide_id": slide.id, "to_index": index + 1]) }
                .disabled(index + 1 == item.slides.count)
        }
    }

    private func take(_ slide: StudioSlide) {
        if playback.scope == .service {
            run("take_service_slide", ["slide_id": slide.id])
        } else if let output = store.selectedOutput {
            run("show_slide", ["output_id": output.id, "slide_id": slide.id])
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 4, height: 4)
            Text(text).font(Desk.font(size: 8, weight: .heavy)).tracking(0.7)
        }.foregroundStyle(color)
            .padding(.vertical, 3).padding(.horizontal, 5)
            .background(.black.opacity(0.80), in: RoundedRectangle(cornerRadius: 3))
            .padding(5)
    }

    private var useList: Bool { layout.layout == .list || (layout.layout == .automatic && phoneLayout) }

    private func layoutButton(_ mode: SlideLayout, symbol: String, active: Bool) -> some View {
        Button { run("set_slide_view", ["layout": mode.rawValue]) } label: {
            Image(systemName: symbol).font(Desk.font(size: 12, weight: .medium)).frame(width: 31, height: 26)
                .foregroundStyle(active ? Desk.primary : Desk.quiet)
                .background(active ? Desk.edge : .clear, in: RoundedRectangle(cornerRadius: 4))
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
                    .frame(width: min(260, max(90, scale.available * 0.32)))
                    .controlSize(.small).accessibilityLabel("Thumbnail size")
                    .help("Resize slide previews")
                Image(systemName: "square.grid.2x2").accessibilityHidden(true)
            }
        }.font(Desk.font(size: 10)).foregroundStyle(Desk.secondary).padding(.horizontal, 12).frame(height: 35).background(Desk.panel)
    }

}

private struct CueHighlights {
    let current: String?
    let next: String?

    @MainActor
    init(store: StudioStore, current: String?) {
        self.current = current
        let ordered = store.service.items.flatMap(\.slides)
        if let current, let index = ordered.firstIndex(where: { $0.id == current }), ordered.indices.contains(index + 1) {
            next = ordered[index + 1].id
        } else {
            next = nil
        }
    }

    func marker(for id: String) -> (title: String, color: Color)? {
        if id == current { return ("Live", Desk.live) }
        if id == next { return ("Next", Desk.next) }
        return nil
    }
}
