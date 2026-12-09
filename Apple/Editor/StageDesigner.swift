import SwiftUI

/// The stage designer is the theme editor showing the Stage layouts gallery. These are its stage parts: the Stage
/// menu of live information, the starting designs, and the stage screens each layout is shown on. It opens from
/// Displays › Stage Layouts… and the Stage tab's Design button.
@MainActor
enum StageDesigner {
    static func register(in store: StudioStore) {
        // The editor's geometry follows the drawing open in it: a stage layout's own size in the stage designer.
        CanvasAlignment.editedCanvas = { [weak store] in
            guard let store, DeskNavigation.shared.destination == .themes, let theme = store.selectedPresentationTheme else { return .standard }
            return theme.canvasSize
        }
        let state = CommandField.structure([CommandField("open", "boolean", "The stage designer is open."),
                                            CommandField("layout_id", "string", "The stage layout selected in it.", required: false)])
        store.registerNativeTool(name: "open_stage_designer", description: "Open the stage designer, where stage layouts are made and edited: every object of the theme editor plus a Stage menu of live information such as the current and next slide, song sections, notes, clocks, timers, Sync, recording time and tickers. Choose a layout with layout_id. Stage screens show the layouts (set_output_stage_layout).",
                                 inputs: CommandField.structure([CommandField("layout_id", "string", "Stage layout from list_stage_layouts to select.", required: false)]),
                                 outputSchema: state) { [weak store] args in
            guard let store else { throw StudioError("Open Screens first.") }
            try ShowWorkspace.shared.check(.themes, store: store)
            try store.perform("open_theme_gallery", ["gallery_id": ShowGalleries.stage.id])
            if let id = args["layout_id"] as? String, !id.isEmpty {
                guard store.session.stageLayouts.contains(where: { $0.id == id }) else { throw StudioError("Choose a layout from list_stage_layouts.") }
                try store.perform("select_presentation_theme", ["theme_id": id])
            }
            DeskNavigation.shared.open(.themes)
            var result: JSONRecord = ["open": true]
            result["layout_id"] = store.selectedPresentationTheme?.id
            return result
        }
        store.registerNativeTool(name: "list_stage_layout_sizes", description: "List the sizes the stage designer's Layout size menu offers: the usual screen sizes, and each display's own size (its physical screen when it is open on one, otherwise the size it is drawn at for NDI and SDI). Set one with set_stage_layout_size.",
                                 inputs: CommandField.structure([]),
                                 outputSchema: CommandField.structure([
                                    CommandField("presets", "array", "Usual sizes with width, height, ratio and title.", items: ["type": "object"]),
                                    CommandField("displays", "array", "Each display's output_id, name, width, height, title and source (screen or settings).", items: ["type": "object"])
                                 ]), readOnly: true) { [weak store] _ in
            guard let store else { throw StudioError("Open Screens first.") }
            return ["presets": CanvasSize.presets.map(\.record),
                    "displays": displaySizes(in: store).map { entry in
                        entry.size.record.merging(["output_id": entry.output.id, "name": entry.output.name, "source": entry.source]) { _, new in new }
                    }]
        }
    }

    /// Each display's own size, so a stage layout can match the screen it is shown on.
    @MainActor static func displaySizes(in store: StudioStore) -> [(output: StudioOutput, size: CanvasSize, source: String)] {
        store.outputs.map { output in
            #if os(macOS)
            if let screen = OutputRouter.shared.screenPixelSize(forOutput: output.id) { return (output, screen, "screen") }
            #endif
            let settings = store.showSetup.outputSettings[output.id] ?? OutputSettings()
            return (output, CanvasSize(width: Double(settings.width), height: Double(settings.height)).clamped(), "settings")
        }
    }

    /// Where a new box from the Stage menu goes and how big it is, so it starts readable.
    static func fields(for link: LinkedText) -> JSONRecord {
        var fields: JSONRecord = ["kind": "text", "text": "", "linked_text": link.rawValue, "scaling": TextScaling.textDown.rawValue,
                                  "x": 0.5, "y": 0.5, "width": 0.4, "height": 0.1, "font_size": 64, "weight": SlideFontWeight.semibold.rawValue]
        switch link {
        case .currentText, .nextText, .stageNotes, .nextStageNotes, .presentationNotes, .currentSlideElement, .nextSlideElement:
            fields["width"] = 0.7; fields["height"] = 0.35
        case .stageMessage:
            fields.merge(["y": 0.9, "width": 0.94, "color": "#FFD60A", "weight": SlideFontWeight.bold.rawValue, "alignment": SlideTextAlignment.center.rawValue]) { _, new in new }
        case .ticker:
            fields.merge(["y": 0.95, "width": 1, "height": 0.08, "font_size": 44, "scroll_direction": TextScrollDirection.left.rawValue]) { _, new in new }
        case .currentSection:
            fields["color"] = "#FF453A"; fields["weight"] = SlideFontWeight.bold.rawValue
        case .time, .timeSeconds, .time24, .timer, .timecode, .recordingTime, .streamTime, .slideAdvance, .syncPlayhead, .planningCenterItemTime,
             .videoCountdown, .videoElapsed, .musicRemaining:
            fields["width"] = 0.3; fields["font_size"] = 80; fields["weight"] = SlideFontWeight.bold.rawValue
        default: break
        }
        return fields
    }

    static func fields(for fill: ObjectFillKind, outputID: String? = nil) -> JSONRecord {
        var fields: JSONRecord = ["kind": SlideElementKind.rectangle.rawValue, "fill_style": fill.rawValue, "corner_radius": 10,
                                  "x": 0.5, "y": 0.45, "width": 0.4, "height": 0.4]
        if fill == .chordChart { fields["width"] = 0.9; fields["height"] = 0.3 }
        // A section or label color reads best as a bar across the top of the screen.
        if fill == .sectionColor || fill == .labelColor { fields.merge(["y": 0.03, "width": 1, "height": 0.06, "corner_radius": 0]) { _, new in new } }
        fields["fill_output_id"] = outputID
        return fields
    }

    static let pictureFills: [ObjectFillKind] = [.currentSlide, .nextSlide, .chordChart, .broadcastStatus, .sectionColor, .labelColor, .timecodeStatus]
}

/// The editor bar's Stage menu: live information by group, the stage message, and live pictures.
struct StageElementsMenu: View {
    @ObservedObject var store: StudioStore
    let theme: PresentationTheme
    let run: (String, JSONRecord) -> Void

    var body: some View {
        Menu {
            Button { add(StageDesigner.fields(for: .stageMessage)) } label: { MenuPictureLabel("Stage message", systemImage: "person.wave.2") }
            Divider()
            ForEach(LinkedText.stageGroups, id: \.title) { group in
                Menu {
                    ForEach(group.items, id: \.self) { link in
                        Button(link.title) { add(StageDesigner.fields(for: link)) }
                    }
                } label: { MenuPictureLabel(group.title, systemImage: group.symbol) }
            }
            Divider()
            Menu {
                ForEach(StageDesigner.pictureFills, id: \.self) { fill in
                    Button(fill.title) { add(StageDesigner.fields(for: fill)) }
                }
                Menu(ObjectFillKind.screenPreview.title) {
                    ForEach(store.outputs) { output in
                        Button(output.name) { add(StageDesigner.fields(for: .screenPreview, outputID: output.id)) }
                    }
                }
            } label: { MenuPictureLabel("Pictures", systemImage: "photo.on.rectangle") }
        } label: {
            Label("Stage", systemImage: "person.wave.2").font(Desk.font(size: 12, weight: .semibold))
        }
        .menuStyle(.borderlessButton).fixedSize().tint(Desk.accent)
        .padding(.horizontal, 6)
        .help("Add live information for the band or speaker")
        .accessibilityIdentifier("stage-elements-menu")
    }

    private func add(_ fields: JSONRecord) {
        run("add_theme_element", fields.merging(["theme_id": theme.id]) { _, id in id })
    }
}

/// The top of the stage designer's list: its title and New, which offers each starting design or a copy.
struct StageLayoutsHeader: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "person.wave.2").font(Desk.font(size: 11, weight: .semibold)).foregroundStyle(Desk.accent)
            Text("Stage layouts").font(Desk.font(size: 12, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 4)
            Menu {
                ForEach(StageStarters.designs, id: \.self) { design in
                    Button { run("create_stage_layout", ["design": design]) } label: {
                        MenuPictureLabel(StageStarters.title(design), systemImage: StageStarters.symbol(design))
                    }
                }
                if !store.session.stageLayouts.isEmpty {
                    Divider()
                    Menu("Copy of") {
                        ForEach(store.session.stageLayouts) { layout in
                            Button(layout.name) { run("create_stage_layout", ["design": "copy", "copy_layout_id": layout.id]) }
                        }
                    }
                }
            } label: { Image(systemName: "plus").frame(width: 26, height: 26).contentShape(Rectangle()) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(Desk.primary)
                .deskIcon("New stage layout")
                .accessibilityIdentifier("stage-designer-new-layout")
        }
        .padding(.leading, 11).padding(.trailing, 4)
    }
}

/// Under a layout in the list: the stage screens showing it.
struct StageLayoutScreens: View {
    @ObservedObject var store: StudioStore
    let layout: PresentationTheme

    var body: some View {
        let names = store.outputs.filter { $0.look?.stageLayoutID == layout.id }.map(\.name)
        if !names.isEmpty {
            Label(names.joined(separator: ", "), systemImage: "display")
                .font(Desk.font(size: 9.5, weight: .medium)).foregroundStyle(Desk.next).lineLimit(1)
                .accessibilityLabel("Shown on " + names.joined(separator: ", "))
        }
    }
}

/// The first thing the stage designer shows before any stage layout exists: each starting design to begin from.
struct StageStarterPicker: View {
    let run: (String, JSONRecord) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 6) {
                    Image(systemName: "person.wave.2").font(Desk.font(size: 28, weight: .light)).foregroundStyle(Desk.accent)
                    Text("Design what the stage sees").font(Desk.font(size: 20, weight: .semibold))
                    Text("Pick a starting design. You can change everything in it, and make as many layouts as you need.")
                        .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary).multilineTextAlignment(.center)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
                    ForEach(StageStarters.designs, id: \.self) { design in
                        Button { run("create_stage_layout", ["design": design]) } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                StageStarterArtwork(design: design)
                                VStack(alignment: .leading, spacing: 2) {
                                    Label(StageStarters.title(design), systemImage: StageStarters.symbol(design))
                                        .font(Desk.font(size: 12.5, weight: .semibold))
                                    Text(StageStarters.summary(design)).font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary)
                                        .lineLimit(2, reservesSpace: true)
                                }
                            }
                            .padding(8).contentShape(Rectangle())
                        }
                        .buttonStyle(DeskTileButton())
                        .accessibilityLabel("New " + StageStarters.title(design) + " layout")
                    }
                }
            }
            .padding(24).frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
    }
}

/// A starting design drawn as it will look, with its boxes showing their sample words.
struct StageStarterArtwork: View {
    let design: String

    var body: some View {
        let layout = StageStarters.layout(design, outputs: ["a", "b", "c", "d"], timerID: nil)
        ZStack {
            Color.black
            SlideCanvas(slide: layout.editorSlide, animate: false, hideBackdrop: true)
        }
        .aspectRatio(16.0 / 9, contentMode: .fit)
        .deskPreviewFrame(radius: min(Desk.slideRadius, 6))
        .allowsHitTesting(false)
    }
}

/// The stage designer's Preview: the layout as a stage screen draws it, with live information filled in.
struct StageLayoutPreview: View {
    @ObservedObject var store: StudioStore
    let layout: PresentationTheme

    var body: some View {
        GeometryReader { space in
            let aspect = layout.canvasSize.aspect
            let width = max(1, min(space.size.width - 32, (space.size.height - 36) * aspect))
            let output = store.outputs.first { $0.look?.stageLayoutID == layout.id } ?? store.outputs.first(where: \.isStageScreen) ?? store.selectedOutput
            Group {
                if let output { StageLayoutView(output: output, layout: layout) } else { Color.black }
            }
            .frame(width: width, height: width / aspect)
            .clipped()
            .overlay { Rectangle().strokeBorder(.white.opacity(0.14), lineWidth: 1).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.55), radius: 22, y: 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityLabel("Preview of " + layout.name + " with live information")
    }
}

/// The inspector's Shown on section: each display, to show this layout on it or not. Turning one on makes it a
/// stage screen; turning it off makes it an audience display again.
struct StageShownOn: View {
    @ObservedObject var store: StudioStore
    let layout: PresentationTheme
    let run: (String, JSONRecord) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Shown on").font(Desk.font(size: 11, weight: .semibold)).foregroundStyle(Desk.secondary)
            ForEach(store.outputs) { output in
                let showing = output.look?.stageLayoutID == layout.id
                Toggle(isOn: Binding(get: { showing }, set: { on in
                    run("set_output_stage_layout", ["output_id": output.id, "layout_id": on ? layout.id : ""])
                })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(output.name).font(Desk.font(size: 12, weight: .medium)).lineLimit(1)
                        Text(output.isStageScreen && !showing ? "Stage screen with another layout" : output.isStageScreen ? "Stage screen" : "Audience display")
                            .font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary)
                    }
                }
                .toggleStyle(.switch).controlSize(.small)
            }
            Text("A display showing a stage layout is a stage screen: it shows this instead of the service, and it is the only kind of display that shows the stage message.")
                .font(Desk.font(size: 10.5)).foregroundStyle(Desk.quiet).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The stage designer's Layout size: the shape a stage layout is laid out at, so it fills a stage screen that is not
/// 16:9. Offers the usual sizes, each display's own size and exact pixels.
struct StageLayoutSizeRow: View {
    @ObservedObject var store: StudioStore
    let layout: PresentationTheme
    let run: (String, JSONRecord) -> Void

    private var size: CanvasSize { layout.canvasSize }

    private func choose(_ size: CanvasSize) {
        run("set_stage_layout_size", ["layout_id": layout.id, "width": Int(size.width), "height": Int(size.height)])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Layout size").font(Desk.font(size: 11, weight: .semibold)).foregroundStyle(Desk.secondary)
            Menu {
                Section("Usual sizes") {
                    ForEach(CanvasSize.presets, id: \.self) { preset in
                        Toggle(preset.title, isOn: Binding(get: { preset == size }, set: { if $0 { choose(preset) } }))
                    }
                }
                Section("Match a display") {
                    ForEach(StageDesigner.displaySizes(in: store), id: \.output.id) { entry in
                        Toggle(entry.output.name + " · " + entry.size.title, isOn: Binding(get: { entry.size == size }, set: { if $0 { choose(entry.size) } }))
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    ShapeOutline(aspect: size.aspect)
                    Text(size.title).font(Desk.font(size: 12)).lineLimit(1)
                }
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help("The shape of the stage screen this layout is for")
            HStack(spacing: 6) {
                NumberField(value: size.width, width: 64) { choose(CanvasSize(width: $0, height: size.height).clamped()) }
                    .accessibilityLabel("Layout width in pixels")
                Text("×").foregroundStyle(Desk.quiet)
                NumberField(value: size.height, width: 64) { choose(CanvasSize(width: size.width, height: $0).clamped()) }
                    .accessibilityLabel("Layout height in pixels")
                Text("pixels").font(Desk.font(size: 11)).foregroundStyle(Desk.quiet)
            }
            Text("Objects keep their places as the shape changes. Font sizes are pixels at this size.")
                .font(Desk.font(size: 10.5)).foregroundStyle(Desk.quiet).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A small rectangle in a size's shape, so the menu shows wide, square and portrait at a glance.
private struct ShapeOutline: View {
    let aspect: Double

    var body: some View {
        let width: CGFloat = aspect >= 1 ? 18 : 18 * aspect
        let height: CGFloat = aspect >= 1 ? 18 / aspect : 18
        RoundedRectangle(cornerRadius: 2).strokeBorder(Desk.secondary, lineWidth: 1.2)
            .frame(width: max(6, width), height: max(6, height))
            .frame(width: 18, height: 18)
            .accessibilityHidden(true)
    }
}
