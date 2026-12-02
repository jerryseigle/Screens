import SwiftUI

/// A presentation's song and slide tools: sections and arrangements, the key and chords, builds, slide actions,
/// and formatting part of a line.
struct SongDesk: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    let done: () -> Void
    @ObservedObject private var choices = ScreenChoices.shared

    private var tools: ScreenChoices.SongTools { choices.songTools }
    private var nashville: Bool { tools.nashville }
    private var findWords: String { tools.findWords }
    private var item: ServiceItem? { store.selectedItem }
    private var slide: StudioSlide? { item?.slides.first { $0.id == (tools.slideID ?? store.selectedSlide?.id) } ?? item?.slides.first }

    var body: some View {
        if let item {
            ShowPage(title: item.title, symbol: "music.note.list", detail: "Sections, arrangements, chords, builds and slide actions", done: done) {
                sections(item)
                arrangements(item)
                keyAndChords(item)
                if let slide { slideTools(item, slide) }
            }
        } else {
            DeskEmpty(icon: "music.note.list", title: "Choose a presentation in the service first.")
        }
    }

    // MARK: Sections

    private func sections(_ item: ServiceItem) -> some View {
        let list = item.sections ?? []
        return DeskSection(title: "Sections", detail: "Verse, Chorus, Bridge: name the parts of the song so it can jump to them and play them in any order") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(list) { section in
                    HStack {
                        Circle().fill(Color(slideHex: section.color)).frame(width: 12, height: 12)
                        CommitField(prompt: "Name", value: section.name, width: 160) { name in save(item, list.map { $0.id == section.id ? SongSection(id: $0.id, name: name, color: $0.color) : $0 }) }
                        SwatchPicker(selected: section.color, colors: ["#3B82F6", "#EF4444", "#A855F7", "#14B8A6", "#F59E0B", "#22C55E", "#64748B", "#0EA5E9"]) { color in
                            save(item, list.map { $0.id == section.id ? SongSection(id: $0.id, name: $0.name, color: color) : $0 })
                        }
                        Text("\(item.slides.filter { $0.groupID == section.id }.count) slides").font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
                        Spacer()
                        Button("Go to") { run("go_to_section", ["section": section.id, "item_id": item.id]) }.buttonStyle(DeskControl())
                        Button { save(item, list.filter { $0.id != section.id }) } label: { Image(systemName: "minus.circle") }.buttonStyle(DeskIconButton(tint: Desk.live)).deskIcon("Remove section")
                    }
                }
                HStack {
                    Button { save(item, list + [SongSection(name: "Chorus", color: SongSection.color(for: "Chorus"))]) } label: { Label("Add section", systemImage: "plus") }.buttonStyle(DeskControl())
                    Button("Make sections from slide labels") { run("group_song_by_labels", ["item_id": item.id]) }.buttonStyle(DeskControl())
                }
                if !list.isEmpty {
                    SectionCaption(label: "Slides")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(item.slides) { slide in
                            HStack {
                                Text(slide.label).font(Desk.font(size: 11.5)).lineLimit(1)
                                Spacer()
                                Picker("", selection: Binding(get: { slide.groupID ?? "" }, set: { run("set_slide_section", ["slide_ids": [slide.id], "section_id": $0]) })) {
                                    Text("No section").tag("")
                                    ForEach(list) { Text($0.name).tag($0.id) }
                                }.frame(width: 120)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color(slideHex: item.section(of: slide)?.color ?? "#333333").opacity(0.18), in: Desk.rounded(7))
                        }
                    }
                }
            }.deskCard()
        }
    }

    private func save(_ item: ServiceItem, _ sections: [SongSection]) {
        run("set_song_sections", ["item_id": item.id, "sections": sections.map(\.record)])
    }

    // MARK: Arrangements

    private func arrangements(_ item: ServiceItem) -> some View {
        let sections = item.sections ?? []
        return DeskSection(title: "Arrangements", detail: "Running orders built from the sections; sections can repeat") {
            VStack(alignment: .leading, spacing: 8) {
                SettingRow(title: "Plays") {
                    Picker("", selection: Binding(get: { item.arrangementID ?? "" }, set: { run("choose_arrangement", ["item_id": item.id, "arrangement_id": $0]) })) {
                        Text("Slides as written").tag("")
                        ForEach(item.arrangements ?? []) { Text($0.name).tag($0.id) }
                    }.frame(width: 200)
                }
                ForEach(item.arrangements ?? []) { arrangement in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            CommitField(prompt: "Name", value: arrangement.name, width: 160) { saveArrangement(item, arrangement, name: $0, order: arrangement.sectionIDs) }
                            Spacer()
                            Button { run("delete_arrangement", ["item_id": item.id, "arrangement_id": arrangement.id]) } label: { Image(systemName: "trash") }.buttonStyle(DeskIconButton(tint: Desk.live)).deskIcon("Delete arrangement")
                        }
                        ScrollView(.horizontal) {
                            HStack(spacing: 4) {
                                ForEach(Array(arrangement.sectionIDs.enumerated()), id: \.offset) { index, id in
                                    let section = sections.first { $0.id == id }
                                    Button { saveArrangement(item, arrangement, name: arrangement.name, order: arrangement.sectionIDs.enumerated().filter { $0.offset != index }.map(\.element)) } label: {
                                        Text(section?.name ?? "?").font(Desk.font(size: 11, weight: .semibold)).padding(.horizontal, 8).padding(.vertical, 4)
                                            .background(Color(slideHex: section?.color ?? "#555555").opacity(0.75), in: Capsule()).foregroundStyle(.white)
                                    }.buttonStyle(.plain).help("Remove from the arrangement")
                                }
                            }
                        }
                        HStack(spacing: 4) {
                            Text("Add").font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
                            ForEach(sections) { section in
                                Button(section.name) { saveArrangement(item, arrangement, name: arrangement.name, order: arrangement.sectionIDs + [section.id]) }.buttonStyle(DeskControl())
                            }
                        }
                    }.padding(10).background(.white.opacity(0.04), in: Desk.rounded(10))
                }
                HStack {
                    CommitField(prompt: "Arrangement name", value: tools.arrangementName, width: 160) { run("set_song_tools", ["arrangement_name": $0]) }
                    Button { run("save_arrangement", ["item_id": item.id, "name": tools.arrangementName, "sections": sections.map(\.id), "choose": true]) } label: { Label("New arrangement", systemImage: "plus") }
                        .buttonStyle(DeskControl()).disabled(sections.isEmpty)
                }
            }.deskCard()
        }
    }

    private func saveArrangement(_ item: ServiceItem, _ arrangement: SongArrangement, name: String, order: [String]) {
        run("save_arrangement", ["item_id": item.id, "arrangement_id": arrangement.id, "name": name, "sections": order])
    }

    // MARK: Key and chords

    private func keyAndChords(_ item: ServiceItem) -> some View {
        let keys = ["C", "C#", "Db", "D", "Eb", "E", "F", "F#", "Gb", "G", "Ab", "A", "Bb", "B", "Cm", "C#m", "Dm", "Ebm", "Em", "Fm", "F#m", "Gm", "G#m", "Am", "Bbm", "Bm"]
        return DeskSection(title: "Key and chords", detail: "Chords show on stage chord charts in the band's key, as letters or Nashville numbers") {
            VStack(alignment: .leading, spacing: 6) {
                SettingRow(title: "Chart written in") {
                    Picker("", selection: Binding(get: { item.chartKey ?? "" }, set: { run("set_song_key", ["item_id": item.id, "key": item.playingKey ?? "", "chart_key": $0]) })) {
                        Text("Unknown").tag(""); ForEach(keys, id: \.self) { Text($0).tag($0) }
                    }.frame(width: 120)
                }
                SettingRow(title: "Band plays in", detail: "The chart is shown in this key without changing it.") {
                    Picker("", selection: Binding(get: { item.playingKey ?? "" }, set: { run("set_song_key", ["item_id": item.id, "key": $0]) })) {
                        Text("Chart key").tag(""); ForEach(keys, id: \.self) { Text($0).tag($0) }
                    }.frame(width: 120)
                }
                HStack {
                    Button("Rewrite the chart in the band's key") { run("set_song_key", ["item_id": item.id, "key": item.playingKey ?? "", "transpose_chart": true]) }
                        .buttonStyle(DeskControl()).disabled(item.playingKey == nil || item.chartKey == nil)
                    Toggle("Nashville numbers", isOn: Binding(get: { nashville }, set: { run("set_song_tools", ["nashville": $0]) })).font(Desk.font(size: 12))
                }
            }.deskCard()
        }
    }

    // MARK: One slide

    private func slideTools(_ item: ServiceItem, _ slide: StudioSlide) -> some View {
        DeskSection(title: "Slide", detail: "Chords, builds, actions and formatting for one slide") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Slide", selection: Binding(get: { slide.id }, set: { run("set_song_tools", ["slide_id": $0]) })) {
                    ForEach(item.slides) { Text($0.label).tag($0.id) }
                }.frame(width: 260)
                SectionCaption(label: "Chords (ChordPro: [G]Amazing [C]grace)")
                CommitField(prompt: "[G]Amazing [C]grace", value: slide.chords ?? "", monospaced: true) { run("set_slide_chords", ["slide_id": slide.id, "chords": $0]) }
                if let chords = slide.chords, !chords.isEmpty {
                    let target = item.playingKey ?? item.chartKey
                    let shift = item.chartKey.flatMap { from in target.flatMap { Chords.semitones(from: from, to: $0) } } ?? 0
                    Text(Chords.chart(chords, semitones: shift, key: target, nashvilleKey: nashville ? target : nil))
                        .font(.system(size: 13, design: .monospaced)).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.black.opacity(0.35), in: Desk.rounded(8))
                }
                SectionCaption(label: "Builds")
                HStack {
                    Text((slide.builds?.count).map { "\($0) builds: each Next press shows the next one." } ?? "Everything shows at once.").font(Desk.font(size: 12))
                    Spacer()
                    Button("One line at a time") { run("build_slide_points", ["slide_id": slide.id]) }.buttonStyle(DeskControl())
                    if slide.builds != nil { Button("Show all at once") { run("set_slide_builds", ["slide_id": slide.id, "builds": []]) }.buttonStyle(DeskControl()) }
                }
                SectionCaption(label: "When this slide goes live")
                StepListEditor(store: store, list: "slide:" + slide.id, steps: slide.actions ?? []) { run("set_slide_actions", ["slide_id": slide.id, "actions": stepRecords($0)]) }
                SectionCaption(label: "Format words")
                let boxes = slide.objects.filter { $0.elementKind == .text && !$0.text.isEmpty }
                if let box = boxes.max(by: { $0.text.count < $1.text.count }) {
                    HStack {
                        CommitField(prompt: "Words to format", value: findWords, width: 200) { run("set_song_tools", ["find_words": $0]) }
                        Button { format(box, ["bold": true]) } label: { Image(systemName: "bold") }.buttonStyle(DeskIconButton()).deskIcon("Bold")
                        Button { format(box, ["italic": true]) } label: { Image(systemName: "italic") }.buttonStyle(DeskIconButton()).deskIcon("Italic")
                        Button { format(box, ["underline": true]) } label: { Image(systemName: "underline") }.buttonStyle(DeskIconButton()).deskIcon("Underline")
                        SwatchPicker(selected: "", colors: ["#FFD60A", "#FF453A", "#64D2FF", "#30D158"]) { format(box, ["color": $0]) }
                        Button("Bigger") { format(box, ["scale": 1.3]) }.buttonStyle(DeskControl())
                        Button("Clear") { run("clear_text_formatting", ["object_id": box.id]) }.buttonStyle(DeskControl())
                    }
                    Text("Formats every match of the words in \u{201C}\(String(box.text.prefix(40)))\u{201D}. To format words you select with the mouse, use the Text field in the slide editor.").font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary)
                }
            }.deskCard()
        }
    }

    private func format(_ box: SlideObject, _ fields: JSONRecord) {
        guard !findWords.isEmpty else { return }
        var args = fields
        args["object_id"] = box.id
        args["find"] = findWords
        args["occurrence"] = 0
        run("format_text", args)
    }
}
