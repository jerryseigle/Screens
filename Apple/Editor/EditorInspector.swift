import SwiftUI
import UniformTypeIdentifiers

enum EditorInspectorPage: String, CaseIterable {
    case layers = "Layers", format = "Format", notes = "Stage notes", chords = "Chords"

    var symbol: String {
        switch self {
        case .layers: return "square.3.layers.3d"
        case .format: return "slider.horizontal.3"
        case .notes: return "note.text"
        case .chords: return "music.note.list"
        }
    }
}

struct EditorInspector: View {
    @ObservedObject var store: StudioStore
    let item: ServiceItem
    let slide: StudioSlide
    let selected: SlideObject?
    @Binding var selection: String?
    @Binding var page: EditorInspectorPage
    @Binding var arranging: Bool
    @Binding var arrangeIDs: Set<String>
    let run: DeskRun
    let selectNew: (String, JSONRecord) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(EditorInspectorPage.allCases.filter { $0 != .chords || item.kind == .song }, id: \.self) { tab in
                        DeskTab(title: tab.rawValue, symbol: tab.symbol, active: page == tab,
                                identifier: "editor-tab-" + tab.rawValue) { page = tab }
                    }
                }.deskTabTrack().padding(.horizontal, 10).padding(.top, 9).padding(.bottom, 7)
            }.scrollIndicators(.hidden)
            switch page {
            case .layers:
                layers
            case .format:
                ScrollView {
                    if let selected {
                        EditorObjectFormat(store: store, object: selected, media: store.service.media, run: run) { fields in
                            run("edit_slide_object", fields.merging(["object_id": selected.id]) { _, id in id })
                        }.id(selected.id).padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 12)
                    } else { slideProperties }
                }
            case .notes, .chords:
                ScrollView {
                    EditorStageNotes(store: store, slide: slide, chord: page == .chords, run: run)
                        .id(slide.id + page.rawValue)
                    if page == .notes, let item = store.service.items.first(where: { $0.slides.contains { $0.id == slide.id } }) {
                        EditorWritingField(name: "Presentation notes", value: item.notes ?? "", multiline: true,
                                           emptyHint: "Notes for this whole presentation, such as who prays after it…") { text in
                            run("edit_presentation", ["item_id": item.id, "notes": text])
                        }
                        .id(item.id + "-notes")
                        .help("Stage layouts with a Presentation notes box show these while any slide of this presentation is live")
                        .padding(.horizontal, 14).padding(.bottom, 8)
                    }
                }

            }
        }
        .background(.white.opacity(0.045), in: Desk.rounded(min(Desk.panelRadius, 14)))
        .overlay { Desk.rounded(min(Desk.panelRadius, 14)).strokeBorder(Desk.edge.opacity(0.75), lineWidth: 1).allowsHitTesting(false) }
        .clipShape(Desk.rounded(min(Desk.panelRadius, 14)))
    }

    private var layers: some View {
        ScrollView {
            VStack(spacing: 2) {
                let objects = slide.objects.sorted { $0.z < $1.z }
                if !objects.isEmpty {
                    HStack {
                        Button {
                            arranging.toggle()
                        } label: {
                            Label(arranging ? "Finish arrangement" : "Arrange", systemImage: "align.horizontal.center")
                                .padding(.horizontal, 7).frame(height: 24)
                        }.buttonStyle(DeskRowButton(selected: arranging, radius: 7)).foregroundStyle(arranging ? Desk.accent : Desk.secondary)
                        if arranging {
                            Menu("Align or distribute") {
                                ForEach(ObjectArrangement.allCases, id: \.self) { mode in
                                    Button {
                                        run("arrange_slide_objects", ["slide_id": slide.id, "object_ids": Array(arrangeIDs), "mode": mode.rawValue])
                                    } label: { MenuPictureLabel(mode.name, systemImage: mode.symbol) }.disabled(arrangeIDs.count < mode.minimumObjects)
                                }
                            }.fixedSize()
                            Menu {
                                Button {
                                    do {
                                        let reply = try store.perform("duplicate_slide_objects", ["slide_id": slide.id, "object_ids": Array(arrangeIDs)])
                                        let ids = reply["object_ids"] as? [String] ?? []
                                        arrangeIDs = Set(ids)
                                        selection = ids.last
                                    } catch { ServiceFiles.shared.issue = error.localizedDescription }
                                } label: { MenuPictureLabel("Duplicate selection", systemImage: "plus.square.on.square") }.disabled(arrangeIDs.isEmpty)
                                Button {
                                    run("group_slide_objects", ["slide_id": slide.id, "object_ids": Array(arrangeIDs)])
                                } label: { MenuPictureLabel("Group selection", systemImage: "square.on.square.squareshape.controlhandles") }.disabled(arrangeIDs.count < 2)
                                Button {
                                    run("ungroup_slide_objects", ["slide_id": slide.id, "object_ids": Array(arrangeIDs)])
                                } label: { MenuPictureLabel("Ungroup selection", systemImage: "square.on.square.dashed") }.disabled(!slide.objects.contains(where: { arrangeIDs.contains($0.id) && $0.groupID != nil }))
                            } label: { Image(systemName: "square.on.square.dashed") }
                            .fixedSize().deskIcon("Selection actions")
                        }
                        Spacer()
                    }.font(Desk.font(size: 11.5, weight: .semibold)).padding(.horizontal, 2).frame(minHeight: 26)
                }
                ForEach(Array(objects.enumerated().reversed()), id: \.element.id) { index, object in
                    HStack(spacing: 4) {
                        Button {
                            if arranging {
                                if arrangeIDs.contains(object.id) { arrangeIDs.remove(object.id) } else { arrangeIDs.insert(object.id) }
                            } else { selection = object.id }
                        } label: {
                            HStack(spacing: 9) {
                                if arranging {
                                    Image(systemName: arrangeIDs.contains(object.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(Desk.accent)
                                }
                                Image(systemName: object.editorSymbol).frame(width: 18).foregroundStyle(Desk.accent)
                                Text(object.editorName(media: store.service.media)).lineLimit(1)
                                if object.groupID != nil { Image(systemName: "link").font(.caption2).foregroundStyle(Desk.quiet) }
                                Spacer(minLength: 1)
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("Select " + object.editorName(media: store.service.media))
                        Button {
                            run("edit_slide_object", ["object_id": object.id, "hidden": object.hidden != true])
                        } label: { Image(systemName: object.hidden == true ? "eye.slash" : "eye") }
                            .buttonStyle(EditorIconButton()).deskIcon(object.hidden == true ? "Show object" : "Hide object")
                        Button { selection = object.id; page = .format } label: { Image(systemName: "slider.horizontal.3") }
                            .buttonStyle(EditorIconButton()).deskIcon("Format object")
                        Menu {
                            Button { run("reorder_slide_object", ["object_id": object.id, "to_index": index + 1]) } label: {
                                MenuPictureLabel("Bring forward", systemImage: "square.2.layers.3d.top.filled")
                            }.disabled(index == objects.count - 1)
                            Button { run("reorder_slide_object", ["object_id": object.id, "to_index": index - 1]) } label: {
                                MenuPictureLabel("Send backward", systemImage: "square.2.layers.3d.bottom.filled")
                            }.disabled(index == 0)
                            Divider()
                            Button { selectNew("duplicate_slide_object", ["object_id": object.id]) } label: { MenuPictureLabel("Duplicate object", systemImage: "plus.square.on.square") }
                            Button(role: .destructive) { run("delete_slide_object", ["object_id": object.id]) } label: { MenuPictureLabel("Delete object", systemImage: "trash") }
                        } label: { Image(systemName: "ellipsis").frame(minWidth: 24, minHeight: 24) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(Desk.secondary).deskIcon("Object actions")
                    }
                    .font(Desk.font(size: 12, weight: .medium)).padding(.leading, 9).padding(.trailing, 4).frame(minHeight: 32)
                    .background(selection == object.id ? Desk.selected : Color.clear, in: Desk.rounded(8))
                    .draggable(EditorLayerDrag(slideID: slide.id, objectID: object.id))
                    .dropDestination(for: EditorLayerDrag.self) { entries, _ in
                        guard entries.count == 1, let entry = entries.first, entry.slideID == slide.id,
                              entry.objectID != object.id else { return false }
                        run("reorder_slide_object", ["object_id": entry.objectID, "to_index": index])
                        return true
                    }
                }
                Button { selection = nil; page = .format } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "photo").frame(width: 18).foregroundStyle(Desk.quiet)
                        Text("Media").font(Desk.font(size: 12, weight: .medium))
                        Text(slide.hasAssignedMedia ? (store.media(for: slide)?.name ?? slide.theme.rawValue.capitalized) : "Keep playing")
                            .font(.caption).foregroundStyle(Desk.secondary).lineLimit(1)
                        Spacer()
                        Image(systemName: "slider.horizontal.3").foregroundStyle(Desk.secondary)
                    }.padding(.leading, 9).padding(.trailing, 11).frame(height: 32).contentShape(Rectangle())
                }.buttonStyle(DeskRowButton())
            }.padding(.horizontal, 8).padding(.bottom, 8)
        }
    }

    private var slideProperties: some View {
        VStack(alignment: .leading, spacing: 12) {
            EditorWritingField(name: "Label", value: slide.label) { text in
                run("edit_slide", ["slide_id": slide.id, "label": text])
            }.id(slide.id)
            if let item = store.service.items.first(where: { $0.slides.contains { $0.id == slide.id } }) {
                HStack(spacing: 12) {
                    SlideSectionMenu(store: store, item: item, slide: slide, offersEdit: false, showsCurrent: true, run: run)
                    SlideLabelMenu(store: store, item: item, slide: slide, offersEdit: false, showsCurrent: true, run: run)
                    Spacer()
                }
                .font(.callout).menuStyle(.borderlessButton)
            }
            HStack(spacing: 12) {
                SlideMediaMenu(store: store, slide: slide, run: run)
                PhotoImportButton(store: store, slideID: slide.id, usage: "media")
                Spacer()
                Button("Delete slide", role: .destructive) { run("delete_slide", ["slide_id": slide.id]) }
            }.font(.callout)
            SlideBackgroundRow(color: slide.backgroundColor, opacity: slide.backgroundOpacity) { fields in
                run("edit_slide", fields.merging(["slide_id": slide.id]) { _, id in id })
            }
        }.padding(.horizontal, 14).padding(.vertical, 8)
    }
}

private struct EditorLayerDrag: Codable, Transferable {
    let slideID: String
    let objectID: String
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "com.churchpolished.screens.slide-object"))
    }
}

private struct EditorStageNotes: View {
    @ObservedObject var store: StudioStore
    let slide: StudioSlide
    let chord: Bool
    let run: DeskRun
    @State private var writing: String?
    private var saved: String { (chord ? slide.chords : slide.stageNotes) ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            EditorWritingField(name: chord ? "Chord cues" : "Stage notes", value: saved, multiline: true,
                               emptyHint: chord ? "Enter chord cues for the band…" : "Enter a note for the stage display…",
                               changed: { writing = $0 }) { text in
                run("set_slide_notes", ["slide_id": slide.id, chord ? "chords" : "stage_notes": text])
            }
            HStack {
                Spacer()
                // The words go up as a stage message, which only stage screens show.
                let stageScreens = store.outputs.filter(\.isStageScreen)
                Menu {
                    Button("All stage screens") { run("show_stage_message", ["text": writing ?? saved]) }
                    if stageScreens.count > 1 {
                        Divider()
                        ForEach(stageScreens) { output in
                            Button(output.name) { run("show_stage_message", ["output_id": output.id, "text": writing ?? saved]) }
                        }
                    }
                } label: { Label("Show on stage", systemImage: "person.wave.2") }
                .fixedSize().font(.caption.weight(.semibold))
                .disabled(stageScreens.isEmpty || (writing ?? saved).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help(stageScreens.isEmpty ? "Make a display a stage screen in Settings › Displays to send notes to the stage." : "Show these words as a stage message")
            }
        }
        .padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 8)
        .onChange(of: saved) { if writing == saved { writing = nil } }
    }
}

extension SlideObject {
    var editorSymbol: String { elementKind.editorSymbol }
    func editorName(media: [MediaAsset]) -> String {
        switch elementKind {
        case .text:
            // A box showing live information is named for what it shows until it is given words of its own.
            if text.isEmpty, let link = style?.text("linked_text").flatMap(LinkedText.init(rawValue:)), link != .none { return link.title }
            return text.split(separator: "\n").first.map(String.init) ?? "Text"
        case .image, .video: return media.first { $0.id == mediaID }?.name ?? elementKind.displayName
        default:
            if let fill = style?.text("fill_style").flatMap(ObjectFillKind.init(rawValue:)), fill.showsSource, ![.media, .videoInput, .web].contains(fill) { return fill.title }
            return elementKind.displayName
        }
    }
}

/// Stage text and slide copy commit on a typing pause, Return, or when the operator changes slides.
struct EditorWritingField: View {
    let name: String
    let value: String
    var multiline = false
    var emptyHint = ""
    var changed: ((String) -> Void)?
    let commit: (String) -> Void
    @State private var draft: String
    @State private var dirty = false
    @FocusState private var focused: Bool

    init(name: String, value: String, multiline: Bool = false, emptyHint: String = "", changed: ((String) -> Void)? = nil, commit: @escaping (String) -> Void) {
        self.name = name; self.value = value; self.multiline = multiline; self.emptyHint = emptyHint; self.changed = changed; self.commit = commit
        _draft = State(initialValue: value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(Desk.font(size: 11, weight: .semibold)).foregroundStyle(Desk.secondary)
            if multiline {
                TextEditor(text: binding).font(.system(size: 13))
                    .scrollContentBackground(.hidden).focused($focused)
                    .padding(5).frame(minHeight: 47)
                    .background(.white.opacity(0.06), in: Desk.rounded(8))
                    .overlay { Desk.rounded(8).strokeBorder(focused ? Desk.accent.opacity(0.8) : Desk.edge.opacity(0.7), lineWidth: 1).allowsHitTesting(false) }
                    .overlay(alignment: .topLeading) {
                        if draft.isEmpty && !focused {
                            Text(emptyHint).font(.system(size: 13)).foregroundStyle(Desk.quiet)
                                .padding(.horizontal, 10).padding(.vertical, 8).allowsHitTesting(false)
                        }
                    }
                    .accessibilityLabel(name)
            } else {
                TextField(name, text: binding).focused($focused)
                    .textFieldStyle(.roundedBorder).onSubmit { save() }
            }
        }
        .task(id: draft) {
            guard dirty else { return }
            try? await Task.sleep(for: .milliseconds(430))
            if !Task.isCancelled { save() }
        }
        .onChange(of: value) { if !dirty { draft = value } }
        .onChange(of: focused) { if !focused { save() } }
        .onDisappear { save() }
    }

    private var binding: Binding<String> {
        Binding(get: { draft }, set: { draft = $0; dirty = true; changed?($0) })
    }
    private func save() {
        guard dirty else { return }
        dirty = false
        if draft != value { commit(draft) }
    }
}

struct EditorObjectFormat: View {
    let store: StudioStore
    let object: SlideObject
    let media: [MediaAsset]
    let run: DeskRun
    var editingTheme = false
    let apply: (JSONRecord) -> Void
    @ObservedObject private var editor = EditorWorkspaceState.shared
    private var browsingFonts: Bool { editor.selection(in: store).fontBrowserOpen }
    private var fontQuery: String { editor.selection(in: store).fontQuery }

    private func setFontBrowser(_ fields: JSONRecord) {
        guard let slide = store.selectedSlide else { return }
        run("set_slide_editor", fields.merging(["slide_id": slide.id, "object_id": object.id]) { _, value in value })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if object.elementKind == .text {
                if editingTheme {
                    EditorWritingField(name: "Text slot name", value: object.text) { apply(["text": $0]) }
                } else {
                    EditorRichTextField(store: store, object: object, run: run) { apply(["text": $0]) }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { fontFields; alignment }
                    VStack(alignment: .leading, spacing: 10) { fontFields; alignment }
                }
            }
            if object.elementKind == .text && !editingTheme && browsingFonts {
                fontBrowser
            }
            if object.elementKind.showsMedia {
                let video = object.elementKind == .video
                Picker(video ? "Video" : "Image", selection: Binding(get: { object.mediaID ?? "" }, set: { apply(["media_id": $0]) })) {
                    ForEach(media.filter { $0.isMovie == video }) { asset in Text(asset.name).tag(asset.id) }
                }.fixedSize()
            }
            if !editingTheme {
                // A stage layout box linked to a slide box by name shows this object's words.
                EditorWritingField(name: "Name", value: object.name ?? "", emptyHint: "Name it for stage screens, such as Translation") {
                    apply(["object_name": $0])
                }
                .id(object.id + "-name")
                .help("Stage layouts can show the words of the slide box with this name")
            }
            geometry
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { paint; entrance }
                VStack(alignment: .leading, spacing: 10) { paint; entrance }
            }
            if !editingTheme {
                DeskRule().padding(.vertical, 2)
                ObjectStyleControls(object: object, siblings: store.selectedSlide?.objects ?? [], apply: apply)
                ObjectStyleClipboard(store: store, target: ["object_id": object.id], run: run)
            }
        }
    }

    private var geometry: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { position; dimensions; rotation }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) { position; rotation }
                HStack(spacing: 8) { dimensions }
            }
        }
    }
    @ViewBuilder private var position: some View {
        number("X", object.x * CanvasAlignment.width, "Horizontal position") { apply(["x": $0 / CanvasAlignment.width]) }
        number("Y", object.y * CanvasAlignment.height, "Vertical position") { apply(["y": $0 / CanvasAlignment.height]) }
    }
    @ViewBuilder private var dimensions: some View {
        number("W", object.boxWidth * CanvasAlignment.width, "Object width") { apply(["width": $0 / CanvasAlignment.width]) }
        if editingTheme || object.elementKind != .text || object.height != nil {
            number("H", object.boxHeight * CanvasAlignment.height, "Object height") { apply(["height": $0 / CanvasAlignment.height]) }
        }
    }
    private var rotation: some View {
        number("°", object.angle ?? 0, "Rotation") { apply(["angle": $0]) }
    }
    private func number(_ caption: String, _ value: Double, _ label: String, apply: @escaping (Double) -> Void) -> some View {
        NumberBox(caption: caption, value: value, title: label, commit: apply)
    }
    private var fontFields: some View {
        HStack(spacing: 6) {
            if editingTheme {
                Menu {
                    ForEach(SlideTypeface.allCases, id: \.self) { typeface in
                        Button(typeface.rawValue.capitalized) { apply(["typeface": typeface.rawValue]) }
                    }
                    Menu("Installed fonts") {
                        ForEach(SlideFonts.families, id: \.self) { family in
                            Button(family) { apply(["font_family": family]) }
                        }
                    }
                } label: { fontLabel }.fixedSize().deskIcon("Choose typeface")
            } else {
                Button { setFontBrowser(["font_browser_open": !browsingFonts]) } label: { fontLabel }
                    .buttonStyle(DeskControl()).deskIcon("Choose typeface")
            }
            Picker("Weight", selection: Binding(get: { object.effectiveWeight }, set: { apply(["weight": $0.rawValue]) })) {
                ForEach(SlideFontWeight.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }.labelsHidden().fixedSize()
            number("pt", object.fontSize, "Font size") { apply(["font_size": $0]) }
        }
    }
    private var fontLabel: some View {
        Label(object.fontFamily ?? (object.typeface ?? .sans).rawValue.capitalized, systemImage: "textformat")
            .lineLimit(1)
    }
    private var fontBrowser: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Search fonts", text: Binding(get: { fontQuery }, set: { setFontBrowser(["font_query": $0]) })).textFieldStyle(.roundedBorder)
            if fontQuery.isEmpty {
                HStack(spacing: 8) {
                    ForEach(SlideTypeface.allCases, id: \.self) { family in
                        Button(family.rawValue.capitalized) { apply(["typeface": family.rawValue]); setFontBrowser(["font_browser_open": false]) }
                            .buttonStyle(DeskControl())
                    }
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(SlideFonts.matching(fontQuery), id: \.self) { family in
                        Button {
                            apply(["font_family": family])
                            setFontBrowser(["font_browser_open": false])
                        } label: {
                            Text(family).font(.custom(family, fixedSize: 13)).padding(.horizontal, 7)
                                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                        }.buttonStyle(DeskRowButton(radius: 6))
                    }
                }
            }.frame(height: 105)
        }.padding(10).background(.black.opacity(0.22), in: Desk.rounded(10))
            .overlay { Desk.rounded(10).strokeBorder(Desk.edge.opacity(0.6), lineWidth: 1).allowsHitTesting(false) }
    }

    private var alignment: some View {
        EditorAlignmentPicker(value: object.alignment ?? .center) { apply(["alignment": $0.rawValue]) }
    }

    private var paint: some View {
        HStack(spacing: 9) {
            if !object.elementKind.showsSource {
                EditorColorWell(title: "Color", hex: object.color) { apply(["color": $0]) }
            }
            number("%", (object.opacity ?? 1) * 100, "Opacity") { apply(["opacity": $0 / 100]) }
        }
    }

    private var entrance: some View {
        HStack(spacing: 5) {
            Picker("Entrance", selection: Binding(get: { object.animation }, set: { apply(["animation": $0.rawValue]) })) {
                ForEach(TextAnimation.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }.fixedSize()
            if object.animation != .none {
                number("s", object.duration, "Animation duration") { apply(["duration": $0]) }
            }
        }.font(.callout)
    }
}

/// A color drawn above Media and behind the objects of a slide or of every slide a layout formats.
struct SlideBackgroundRow: View {
    let color: String?
    let opacity: Double?
    let change: (JSONRecord) -> Void

    var body: some View {
        StyleRow("Background") {
            if let color {
                EditorColorWell(title: "Background color", hex: color, showsTitle: false) { change(["background_color": $0]) }
                NumberBox(caption: "%", value: (opacity ?? 1) * 100, title: "Background opacity") {
                    change(["background_opacity": min(1, max(0, $0 / 100))])
                }
                Button { change(["background_color": ""]) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(DeskIconButton(size: 22)).deskIcon("Remove background color")
            } else {
                Button("Add color") { change(["background_color": "#000000"]) }.buttonStyle(DeskControl())
            }
        }
        .font(Desk.font(size: 11.5, weight: .medium))
    }
}

struct EditorAlignmentPicker: View {
    let value: SlideTextAlignment
    let choose: (SlideTextAlignment) -> Void

    var body: some View {
        HStack(spacing: 1) {
            ForEach(SlideTextAlignment.allCases, id: \.self) { option in
                let chosen = value == option
                Button { choose(option) } label: {
                    Image(systemName: "text.align" + option.rawValue)
                        .font(Desk.font(size: 12, weight: .medium))
                        .foregroundStyle(chosen ? Desk.primary : Desk.secondary)
                        .frame(width: 30, height: 22)
                        .background(.white.opacity(chosen ? 0.14 : 0), in: Desk.rounded(6))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).deskIcon("Align " + option.rawValue)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }.padding(2).background(.white.opacity(0.06), in: Desk.rounded(8))
    }
}

/// Reports the chosen color as the six-digit RGB value slide objects store.
struct EditorColorWell: View {
    let title: String
    let hex: String
    var showsTitle = true
    let commit: (String) -> Void
    @Environment(\.self) private var environment

    var body: some View {
        let picker = ColorPicker(title, selection: Binding(get: { Color(slideHex: hex) }, set: { color in
            let rgb = color.resolve(in: environment)
            func byte(_ component: Float) -> Int { Int((Double(max(0, min(1, component))) * 255).rounded()) }
            commit(String(format: "#%02X%02X%02X", byte(rgb.red), byte(rgb.green), byte(rgb.blue)))
        }), supportsOpacity: false)
        if showsTitle { picker.fixedSize() } else { picker.labelsHidden().fixedSize() }
    }
}

struct NumberBox: View {
    let caption: String
    let value: Double
    let title: String
    let commit: (Double) -> Void
    @FocusState private var focused: Bool
    @State private var text = ""

    var body: some View {
        HStack(spacing: 4) {
            Text(caption).foregroundStyle(Desk.secondary)
            TextField(title, text: $text).labelsHidden().textFieldStyle(.plain)
                .multilineTextAlignment(.trailing).focused($focused)
                .onSubmit { save() }
        }
        .font(Desk.font(size: 11.5, weight: .medium)).monospacedDigit()
        .padding(.horizontal, 8).frame(width: 70, height: 26)
        .background(.white.opacity(0.06), in: Desk.rounded(7))
        .overlay(Desk.rounded(7).strokeBorder(focused ? Desk.accent : Desk.edge.opacity(0.7)))
        .onChange(of: value, initial: true) { if !focused { reset() } }
        .onChange(of: focused) { if !focused { save() } }
        .help(title)
    }
    private func reset() { text = value.formatted(.number.grouping(.never).precision(.fractionLength(0...2))) }
    private func save() {
        guard let parsed = try? Double(text, format: .number), abs(parsed - value) > 0.004 else { reset(); return }
        commit(parsed)
    }
}
