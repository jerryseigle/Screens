import SwiftUI

/// Settings › Sections & Labels: the saved sections (Verse 1, Chorus, Point 1) and slide labels (Instrumental,
/// Spoken Word) that every slide's Section and Label menus offer, each with its color, and the key
/// that goes to a section while its presentation is live. Sections and Labels tabs, a list with Add and Remove, then
/// the chosen one's name, color and shortcut. Every control runs a command from SectionsAndLabels or ScreenChoices.
struct SectionsLabelsSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var choices = ScreenChoices.shared

    private var saved: SectionsAndLabels { store.showSetup.sectionsAndLabels }
    private var page: ScreenChoices.SectionsLabelsPage { choices.sectionsLabelsPage }
    private var section: SavedSection? { saved.sections.first { $0.id == page.sectionID } ?? saved.sections.first }
    private var label: SavedLabel? { saved.labels.first { $0.id == page.labelID } ?? saved.labels.first }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                DeskTab(title: "Sections", active: page.tab == "sections") { run("set_sections_labels_page", ["tab": "sections"]) }
                DeskTab(title: "Labels", active: page.tab == "labels") { run("set_sections_labels_page", ["tab": "labels"]) }
            }
            .deskTabTrack()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Sections and labels tabs")
            .padding(.top, 12)
            Form {
                if page.tab == "labels" { labelsTab } else { sectionsTab }
            }
            .formStyle(.grouped)
        }
        .labeledContentStyle(SettingsRowStyle())
    }

    // MARK: Sections

    @ViewBuilder private var sectionsTab: some View {
        Section {
            SettingsListBox(empty: "Add a section such as Verse 1 or Point 1.", removeTitle: "Remove", canRemove: section != nil,
                            remove: { if let section { run("delete_saved_section", ["section_id": section.id]) } }) {
                ForEach(saved.sections) { item in
                    SavedNameRow(name: item.name, color: item.color, detail: item.keyName,
                                 selected: item.id == section?.id) {
                        run("set_sections_labels_page", ["section_id": item.id])
                    }
                }
            } add: {
                Button {
                    run("create_saved_section", [:])
                    if let added = store.showSetup.sectionsAndLabels.sections.last { run("set_sections_labels_page", ["section_id": added.id]) }
                } label: { Label("Add", systemImage: "plus") }
                .buttonStyle(.borderless)
            }
        } footer: {
            Text("A slide's Section menu offers these in every presentation. Choosing one starts that section at the slide.")
        }
        if let section {
            Section {
                FormTextField(title: "Name", prompt: "Section name", value: section.name) {
                    run("update_saved_section", ["section_id": section.id, "name": $0])
                }
                LabeledContent("Color") {
                    EditorColorWell(title: "Color", hex: section.color, showsTitle: false) { run("update_saved_section", ["section_id": section.id, "color": $0]) }
                }
                Picker("Shortcut", selection: Binding(get: { section.hotKey ?? "" }, set: { run("update_saved_section", ["section_id": section.id, "hot_key": $0]) })) {
                    Text("None").tag("")
                    ForEach(freeKeys(for: section), id: \.self) { Text(section.pressedAlone ? $0.uppercased() : "Control-" + $0.uppercased()).tag($0) }
                }
                if section.hotKey != nil {
                    Picker("Press", selection: Binding(get: { section.pressedAlone ? "plain" : "control" },
                                                       set: { run("update_saved_section", ["section_id": section.id, "hot_key_style": $0]) })) {
                        Text("With Control").tag("control")
                        Text("The letter alone, in Run").tag("plain").disabled(!(section.hotKey ?? "").allSatisfy(\.isLetter))
                    }
                }
            } footer: {
                Text(section.pressedAlone
                     ? "Pressing the letter in Run goes to this section of the live song, unless a slide of the presentation has that letter as its hot key. A new name or color also changes this section in the open service."
                     : "The shortcut goes to this section while its presentation is live, as Presentation › Go to Section does. A new name or color also changes this section in the open service.")
            }
            .id(section.id)
        }
        Section {
            SettingsLinkRow(page: .keyMappings, run: run)
        } footer: {
            Text("Key Mappings lists every key Screens answers to: sections, menu commands, macros and overlays.")
        }
    }

    /// Keys no other saved section pressed the same way uses, plus this section's own. Only letters can be pressed alone.
    private func freeKeys(for section: SavedSection) -> [String] {
        let taken = Set(saved.sections.filter { $0.id != section.id && $0.pressedAlone == section.pressedAlone }.compactMap(\.hotKey))
        let keys = section.pressedAlone ? "abcdefghijklmnopqrstuvwxyz" : "abcdefghijklmnopqrstuvwxyz0123456789"
        return Array(keys).map(String.init).filter { !taken.contains($0) }
    }

    // MARK: Labels

    @ViewBuilder private var labelsTab: some View {
        Section {
            SettingsListBox(empty: "Add a label such as Instrumental or Pause.", removeTitle: "Remove", canRemove: label != nil,
                            remove: { if let label { run("delete_saved_label", ["label_id": label.id]) } }) {
                ForEach(saved.labels) { item in
                    SavedNameRow(name: item.name, color: item.color, detail: nil, selected: item.id == label?.id) {
                        run("set_sections_labels_page", ["label_id": item.id])
                    }
                }
            } add: {
                Button {
                    run("create_saved_label", [:])
                    if let added = store.showSetup.sectionsAndLabels.labels.last { run("set_sections_labels_page", ["label_id": added.id]) }
                } label: { Label("Add", systemImage: "plus") }
                .buttonStyle(.borderless)
            }
        } footer: {
            Text("A label is a cue for the band and the team on one slide, shown after its section. A slide's Label menu offers these in every presentation.")
        }
        if let label {
            Section {
                FormTextField(title: "Name", prompt: "Label", value: label.name) {
                    run("update_saved_label", ["label_id": label.id, "name": $0])
                }
                LabeledContent("Color") {
                    EditorColorWell(title: "Color", hex: label.color, showsTitle: false) { run("update_saved_label", ["label_id": label.id, "color": $0]) }
                }
            } footer: {
                Text("The color shows on every slide with this label. A new name also changes it on the open service's slides.")
            }
            .id(label.id)
        }
    }
}

/// One saved section or label in the list: its color, its name and, for a section, its shortcut.
private struct SavedNameRow: View {
    let name: String
    let color: String
    let detail: String?
    let selected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: 8) {
                Circle().fill(Color(slideHex: color)).frame(width: 10, height: 10).frame(width: 20)
                Text(name).lineLimit(1)
                Spacer(minLength: 8)
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(selected ? Color.primary.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(detail ?? "")
    }
}
