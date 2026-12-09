import SwiftUI

/// A slide's Section menu, in its right-click menu and in the slide editor: Edit…, the presentation's own sections and
/// the saved sections in their colors, Remove section and Settings…. Choosing a section starts it at the slide, in any
/// kind of presentation, so the slides after it that were in the same section follow.
struct SlideSectionMenu: View {
    @ObservedObject var store: StudioStore
    let item: ServiceItem
    let slide: StudioSlide
    /// Edit… opens a popover on the slide's tile, so it is offered only where the tile is.
    var offersEdit = true
    /// In the slide editor the menu's title is the slide's section.
    var showsCurrent = false
    let run: (String, JSONRecord) -> Void

    var body: some View {
        let current = item.section(of: slide)
        let saved = store.showSetup.sectionsAndLabels.sections
        let own = (item.sections ?? []).filter { section in !saved.contains { $0.name.matchesName(section.name) } }
        Menu {
            if offersEdit {
                Button("Edit…") { run("set_section_label_editor", ["slide_id": slide.id, "kind": "section"]) }
                Divider()
            }
            if !own.isEmpty {
                ForEach(own) { section in choice(section.name, color: section.color, checked: section.id == current?.id) }
                Divider()
            }
            ForEach(saved) { section in
                // A section the presentation already has keeps its own color.
                let color = item.sections?.first { $0.name.matchesName(section.name) }?.color ?? section.color
                choice(section.name, color: color, checked: current?.name.matchesName(section.name) == true)
            }
            Divider()
            Button("Remove section") { run("remove_slide_section", ["slide_id": slide.id]) }.disabled(current == nil)
            Button("Settings…") {
                run("set_sections_labels_page", ["tab": "sections"])
                run("open_settings", ["page": SettingsPage.sectionsLabels.rawValue])
            }
        } label: {
            Text(showsCurrent ? "Section: " + (current?.name ?? "None") : "Section")
        }
        .help("The section this slide starts or belongs to")
    }

    private func choice(_ name: String, color: String, checked: Bool) -> some View {
        MenuCheckChoice(title: name, picture: MenuPicture.swatch(color), checked: checked) {
            run("start_section", ["slide_id": slide.id, "section": name])
        }
    }
}

/// A slide's Label menu: Edit…, None, the saved labels in their colors and Settings…. A label is a cue on one slide,
/// such as Instrumental, shown after its section; it never changes which section the slide is in.
struct SlideLabelMenu: View {
    @ObservedObject var store: StudioStore
    let item: ServiceItem
    let slide: StudioSlide
    var offersEdit = true
    var showsCurrent = false
    let run: (String, JSONRecord) -> Void

    var body: some View {
        let current = item.ownLabel(of: slide)
        let saved = store.showSetup.sectionsAndLabels.labels
        Menu {
            if offersEdit {
                Button("Edit…") { run("set_section_label_editor", ["slide_id": slide.id, "kind": "label"]) }
                Divider()
            }
            MenuCheckChoice(title: "None", checked: current == nil) { set("") }
            if let current, !saved.contains(where: { $0.name.matchesName(current) }) {
                MenuCheckChoice(title: current, checked: true) {}
            }
            ForEach(saved) { label in
                MenuCheckChoice(title: label.name, picture: MenuPicture.swatch(label.color), checked: current?.matchesName(label.name) == true) {
                    set(label.name)
                }
            }
            Divider()
            Button("Settings…") {
                run("set_sections_labels_page", ["tab": "labels"])
                run("open_settings", ["page": SettingsPage.sectionsLabels.rawValue])
            }
        } label: {
            Text(showsCurrent ? "Label: " + (current ?? "None") : "Label")
        }
        .help("A cue on this slide for the band and the team, such as Instrumental")
    }

    private func set(_ label: String) { run("set_slide_label", ["slide_ids": [slide.id], "label": label]) }
}

/// Shows the Edit… popover of a slide's Section or Label menu on the slide's tile. A slide that plays more than once
/// in an arrangement shows it on its first tile.
struct SectionLabelEditorAnchor: ViewModifier {
    @ObservedObject var store: StudioStore
    let item: ServiceItem
    let slideID: String
    let first: Bool
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var choices = ScreenChoices.shared

    func body(content: Content) -> some View {
        content.popover(isPresented: Binding(get: { first && choices.sectionLabelEditor?.slideID == slideID },
                                             set: { if !$0 { run("set_section_label_editor", ["slide_id": ""]) } }),
                        arrowEdge: .bottom) {
            SectionLabelEditorPopover(store: store, item: item, run: run)
        }
    }
}

/// The Edit… popover: a name, with the saved names a click away, and a color. For a section, Save renames or recolors
/// the slide's section in this presentation, or starts a section there; for a label, Save sets the label and saves it
/// with its color, so every slide with that label shows the color.
private struct SectionLabelEditorPopover: View {
    @ObservedObject var store: StudioStore
    let item: ServiceItem
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var choices = ScreenChoices.shared

    var body: some View {
        if let editor = choices.sectionLabelEditor {
            let isSection = editor.kind == "section"
            let names = isSection ? store.showSetup.sectionsAndLabels.sections.map(\.name) : store.showSetup.sectionsAndLabels.labels.map(\.name)
            VStack(alignment: .leading, spacing: 12) {
                Text(isSection ? "Section" : "Label").font(Desk.font(size: 13, weight: .semibold)).foregroundStyle(Desk.primary)
                HStack(spacing: 6) {
                    TextField(isSection ? "Section name" : "Label", text: Binding(get: { editor.name }, set: { change(editor, ["name": $0]) }))
                        .textFieldStyle(.plain).deskField()
                        .onSubmit { save(editor) }
                    Menu {
                        ForEach(names, id: \.self) { name in Button(name) { change(editor, ["name": name]) } }
                    } label: { Image(systemName: "chevron.down") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .deskIcon(isSection ? "Saved sections" : "Saved labels")
                }
                HStack(spacing: 10) {
                    SwatchPicker(selected: editor.color, colors: ["#3B82F6", "#EF4444", "#A855F7", "#14B8A6", "#F59E0B", "#22C55E", "#0EA5E9", "#64748B"]) {
                        change(editor, ["color": $0])
                    }
                    EditorColorWell(title: "Color", hex: editor.color, showsTitle: false) { change(editor, ["color": $0]) }
                }
                Text(isSection ? "Changes this section wherever it plays in this presentation."
                               : "Saves the label with its color, so every slide with this label changes.")
                    .font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Cancel") { run("set_section_label_editor", ["slide_id": ""]) }.buttonStyle(DeskControl())
                        .keyboardShortcut(.cancelAction)
                    Button("Save") { save(editor) }.buttonStyle(DeskControl(primary: true))
                        .disabled(isSection && editor.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(16)
            .frame(width: 300)
        }
    }

    private func change(_ editor: ScreenChoices.SectionLabelEditor, _ fields: JSONRecord) {
        run("set_section_label_editor", fields.merging(["slide_id": editor.slideID, "kind": editor.kind]) { $1 })
    }

    private func save(_ editor: ScreenChoices.SectionLabelEditor) {
        let name = editor.name.trimmingCharacters(in: .whitespaces)
        guard let slide = item.slides.first(where: { $0.id == editor.slideID }) else { return }
        if editor.kind == "section" {
            guard !name.isEmpty else { return }
            // Renaming keeps the section and its place in arrangements; a name another section has joins that one.
            if let current = item.section(of: slide), !(item.sections ?? []).contains(where: { $0.id != current.id && $0.name.matchesName(name) }) {
                run("update_section", ["item_id": item.id, "section": current.id, "name": name, "color": editor.color])
            } else {
                run("start_section", ["slide_id": slide.id, "section": name, "color": editor.color])
            }
        } else {
            var fields: JSONRecord = ["slide_ids": [slide.id], "label": name]
            if !name.isEmpty { fields["color"] = editor.color }
            run("set_slide_label", fields)
        }
        run("set_section_label_editor", ["slide_id": ""])
    }
}

/// A slide's section and label as its tile shows them: "Verse 2" then an Instrumental tag in the label's color.
/// A slide with no section shows its label.
struct SlideCaption: View {
    let item: ServiceItem
    let slide: StudioSlide
    let labels: SectionsAndLabels
    let size: CGFloat
    let weight: Font.Weight
    let color: Color

    var body: some View {
        let section = item.section(of: slide)
        let label = item.ownLabel(of: slide)
        let labelColor = label.flatMap { labels.label(named: $0)?.color }
        HStack(spacing: 5) {
            if let section {
                Text(section.name).font(Desk.font(size: size, weight: weight)).foregroundStyle(color).lineLimit(1)
            } else if label == nil || labelColor == nil {
                Text(slide.label).font(Desk.font(size: size, weight: weight)).foregroundStyle(color).lineLimit(1)
            }
            if let label, section != nil || labelColor != nil {
                SlideLabelTag(text: label, hex: labelColor, size: size - 1.5)
            }
        }
    }
}

/// A slide label drawn as a small tag in its color, or outlined when the label is not saved with one.
struct SlideLabelTag: View {
    let text: String
    let hex: String?
    var size: CGFloat = 9.5

    var body: some View {
        Text(text)
            .font(Desk.font(size: size, weight: .semibold)).lineLimit(1)
            .foregroundStyle(hex.map(Self.readable) ?? Desk.secondary)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background { if let hex { Capsule().fill(Color(slideHex: hex)) } }
            .overlay { if hex == nil { Capsule().strokeBorder(Desk.edge) } }
            .accessibilityLabel("Label: " + text)
    }

    /// Black or white words, whichever reads on the label's color.
    private static func readable(_ hex: String) -> Color {
        let digits = hex.dropFirst()
        guard digits.count == 6, let value = Int(digits, radix: 16) else { return .white }
        let red = Double((value >> 16) & 0xFF), green = Double((value >> 8) & 0xFF), blue = Double(value & 0xFF)
        return (0.299 * red + 0.587 * green + 0.114 * blue) / 255 > 0.62 ? .black : .white
    }
}
