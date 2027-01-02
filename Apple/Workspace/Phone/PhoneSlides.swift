#if os(iOS)
import SwiftUI

/// The Slides tab: the whole service in one scroll, each song or item under its own heading that
/// stays in view. A tap shows a slide, and the list follows what is live.
struct PhoneSlides: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    @ObservedObject private var playback = PlaybackButtonSettings.shared
    /// The iPhone is sideways.
    let wide: Bool
    @Environment(\.operatorMotionEnabled) private var motionEnabled

    var body: some View {
        let cues = CueHighlights(store: store, playback: playback)
        ScrollViewReader { reader in
            ScrollView {
                if store.service.items.isEmpty {
                    DeskEmpty(icon: "rectangle.stack", title: "This service is empty. Choose another one, or prepare it on a Mac or iPad.",
                              action: "Choose a service") { run("show_phone_sheet", ["sheet": "service"]) }.padding(.top, 30)
                }
                LazyVGrid(columns: PhoneLayout.slideColumns(wide: wide), spacing: 14, pinnedViews: .sectionHeaders) {
                    ForEach(store.service.items) { item in
                        let entries = item.arrangedSlides
                        let marks = SlideMarks(entries: entries, cues: cues, selectedSlideID: nil)
                        Section {
                            // A lazy grid scrolls only to the ids its rows are made from, so each one names its item too.
                            ForEach(entries.map { Row(id: item.id + $0.id, entry: $0) }) { row in
                                tile(item, row.entry, cue: marks.marker(for: row.entry), arranged: entries.isArranged)
                            }
                        } header: {
                            heading(item, live: item.id == cues.currentItem, next: item.id == cues.nextItem).id("item-" + item.id)
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 16)
            }
            .accessibilityIdentifier("phone-slides")
            .onAppear { follow(cues, reader, animated: false) }
            // Turning the iPhone lays the slides out again, so the live one is brought back into view.
            .onChange(of: wide) { follow(cues, reader, animated: false) }
            .onChange(of: [cues.current ?? "", String(cues.currentOccurrence)]) { follow(cues, reader, animated: true) }
            // An item chosen on the service page comes to the top. Taking a slide selects its item too, and that one is in view.
            .onChange(of: store.selectedItem?.id) { _, id in
                guard let id, id != cues.currentItem else { return }
                withAnimation(motionEnabled ? .easeInOut(duration: 0.3) : nil) { reader.scrollTo("item-" + id, anchor: .top) }
            }
        }
    }

    private struct Row: Identifiable {
        let id: String
        let entry: ArrangedSlide
    }

    private func follow(_ cues: CueHighlights, _ reader: ScrollViewProxy, animated: Bool) {
        guard let item = store.service.items.first(where: { $0.id == cues.currentItem }),
              let live = SlideMarks(entries: item.arrangedSlides, cues: cues, selectedSlideID: nil).live else { return }
        // The grid lays itself out first, so a slide further down is there to scroll to.
        Task { @MainActor in
            withAnimation(animated && motionEnabled ? .easeInOut(duration: 0.3) : nil) { reader.scrollTo(item.id + live, anchor: .center) }
        }
    }

    private func heading(_ item: ServiceItem, live: Bool, next: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: itemSymbol(item.kind)).font(Desk.font(size: 13, weight: .semibold)).foregroundStyle(itemTint(item.kind))
            Text(item.title).font(Desk.font(size: 15.5, weight: .semibold)).lineLimit(1)
            if let arrangement = item.chosenArrangement { Text(arrangement.name).font(Desk.font(size: 12)).foregroundStyle(Desk.quiet).lineLimit(1) }
            Spacer(minLength: 4)
            if live || next { DeskPill(text: live ? "LIVE" : "NEXT", color: live ? Desk.live : Desk.next, filled: live, label: Desk.label(on: .live)) }
            else if item.slides.isEmpty { Text("No slides").font(Desk.font(size: 11.5)).foregroundStyle(Desk.quiet) }
        }
        .frame(minHeight: 40).padding(.horizontal, 16)
        .background(.ultraThinMaterial)
        .padding(.horizontal, -16)
        .accessibilityAddTraits(.isHeader)
    }

    private func tile(_ item: ServiceItem, _ entry: ArrangedSlide, cue: (title: String, color: Color, live: Bool)?, arranged: Bool) -> some View {
        let slide = item.slides[entry.slideIndex]
        let movie = item.movie(on: slide, media: store.media(for: slide))
        return Button { takeSlide(slide, entry: entry, arranged: arranged, in: store, scope: playback.scope, run: run) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.black.aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { SlideCanvas(slide: slide, media: store.media(for: slide), emphasizesSongLyrics: item.kind == .song).allowsHitTesting(false) }
                    .deskPreviewFrame(ring: cue?.color, emphasized: cue != nil, radius: 11)
                    .overlay(alignment: .topLeading) {
                        if let cue {
                            DeskPill(text: cue.title, color: cue.color, filled: true, label: cue.live ? Desk.label(on: .live) : Desk.label(on: .next)).padding(7)
                        }
                    }
                HStack(spacing: 5) {
                    if let section = item.section(of: slide) { Circle().fill(Color(slideHex: section.color)).frame(width: 7, height: 7) }
                    SlideStateMarks(slide: slide, showsHotKey: false)
                    SlideCaption(item: item, slide: slide, labels: store.showSetup.sectionsAndLabels, size: 14, weight: .medium,
                                 color: cue == nil ? Desk.secondary : Desk.primary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePressStyle())
        .opacity(slide.isDisabled ? 0.45 : entry.leftOut ? 0.6 : 1)
        .accessibilityLabel(item.caption(of: slide)).accessibilityValue(cue?.title ?? (entry.leftOut ? "Not in this arrangement" : ""))
        .contextMenu {
            Section("Send only to") {
                ForEach(store.outputs) { output in
                    Button { run("show_slide", ["slide_id": slide.id, "output_id": output.id]) } label: { Label(output.name, systemImage: "display") }
                }
            }
            Toggle(isOn: Binding(get: { slide.isDisabled }, set: { run("edit_slide", ["slide_id": slide.id, "disabled": $0]) })) {
                Label("Disable slide", systemImage: "eye.slash")
            }
            if let movie { VideoLoopControl(asset: movie, place: .slideMenu, run: { run($0, $1) }) }
        }
    }
}
#endif
