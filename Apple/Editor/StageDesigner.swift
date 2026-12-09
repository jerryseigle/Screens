import SwiftUI

/// The stage designer is the theme editor showing the Stage layouts gallery. These are its stage parts: the Stage
/// menu of live information, the starting designs, and the stage screens each layout is shown on. It opens from
/// Displays › Stage Layouts… and the Stage tab's Design button.
@MainActor
enum StageDesigner {
    static func register(in store: StudioStore) {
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
    }

    /// Where a new box from the Stage menu goes and how big it is, so it starts readable.
    static func fields(for link: LinkedText) -> JSONRecord {
        var fields: JSONRecord = ["kind": "text", "text": "", "linked_text": link.rawValue, "scaling": TextScaling.textDown.rawValue,
                                  "x": 0.5, "y": 0.5, "width": 0.4, "height": 0.1, "font_size": 64, "weight": SlideFontWeight.semibold.rawValue]
        switch link {
        case .currentText, .nextText, .stageNotes, .nextStageNotes:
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
        fields["fill_output_id"] = outputID
        return fields
    }

    static let pictureFills: [ObjectFillKind] = [.currentSlide, .nextSlide, .chordChart, .broadcastStatus]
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
            let width = max(1, min(space.size.width - 32, (space.size.height - 36) * 16 / 9))
            let output = store.outputs.first { $0.look?.stageLayoutID == layout.id } ?? store.outputs.first(where: \.isStageScreen) ?? store.selectedOutput
            Group {
                if let output { StageLayoutView(output: output, layout: layout) } else { Color.black }
            }
            .frame(width: width, height: width * 9 / 16)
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
