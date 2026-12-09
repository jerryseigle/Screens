import SwiftUI
import UniformTypeIdentifiers

/// The arrangement bar above a presentation's slides. The Sections row is the master, the sections in the order
/// the slides are written; dragging along it moves their slides. The row under it is the arrangement that plays,
/// built by dragging sections in and repeating, reordering or removing them without moving any slides. Every change
/// runs move_section, save_arrangement, choose_arrangement, duplicate_arrangement or delete_arrangement, so a
/// chatbot can make the same changes.
struct ArrangementBar: View {
    @ObservedObject var store: StudioStore
    let item: ServiceItem
    let cues: CueHighlights
    let run: DeskRun
    @ObservedObject private var choices = ScreenChoices.shared
    @State private var naming: Naming?
    @State private var dropSpot: DropSpot?
    @State private var hovered: Int?

    /// The name prompt that is open: a new arrangement, or renaming one.
    private enum Naming: Identifiable {
        case new
        case rename(String)
        var id: String { if case .rename(let id) = self { return id }; return "new" }
    }

    /// The two rows a section can be dropped on.
    enum BarRow { case sections, arrangement }

    /// Where a dragged section would land: the row, the chip it would go before, and the chip that is showing it.
    struct DropSpot: Equatable {
        let row: BarRow
        let index: Int
        let owner: Int
    }

    private var sections: [SongSection] { item.sections ?? [] }
    private var arrangement: SongArrangement? { item.chosenArrangement }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if sections.isEmpty {
                noSections
            } else {
                sectionsRow
                arrangementRow
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Desk.inset.opacity(0.55), in: Desk.cardShape)
        .overlay { Desk.cardShape.strokeBorder(Desk.edge).allowsHitTesting(false) }
        .padding(.horizontal, 16).padding(.bottom, 6)
        .alert(namingTitle, isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }), presenting: naming) { mode in
            TextField("Arrangement name", text: Binding(get: { choices.songTools.arrangementName },
                                                         set: { run("set_song_tools", ["arrangement_name": $0]) }))
            Button("Cancel", role: .cancel) {}
            Button(mode.id == "new" ? "Create" : "Rename") { finishNaming(mode) }
                .disabled(choices.songTools.arrangementName.trimmingCharacters(in: .whitespaces).isEmpty)
        } message: { mode in
            Text(mode.id == "new" ? "It starts with the master's order. Drag sections to change it; the slides stay where they are."
                                  : "Choose a name the band will recognize, such as Sunday or Acoustic.")
        }
    }

    // MARK: Rows

    private var noSections: some View {
        HStack(spacing: 10) {
            Image(systemName: "rectangle.split.3x1").foregroundStyle(Desk.quiet)
            Text("Arrangements are built from sections such as Verse 1, Chorus or Point 1. Right-click a slide and choose Section to start one.")
                .font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Button("Make sections from labels") { run("group_song_by_labels", ["item_id": item.id]) }
                .buttonStyle(DeskControl())
                .help("Start a section at each slide labeled Verse, Chorus, Point 1 and so on")
            Button("Song tools…") { run("open_workspace_view", ["view": DeskDestination.song.rawValue]) }
                .buttonStyle(DeskControl())
        }
    }

    /// The master: each section where its slides are written. Dragging along the row moves the slides.
    private var sectionsRow: some View {
        let order = item.masterSectionOrder
        return HStack(spacing: 10) {
            caption("Sections")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(Array(order.enumerated()), id: \.offset) { index, id in
                        if let section = sections.first(where: { $0.id == id }) { sectionChip(section, at: index, in: order) }
                    }
                }.padding(.vertical, 1).padding(.horizontal, 5)
            }
        }
    }

    private var arrangementRow: some View {
        HStack(spacing: 10) {
            arrangementMenu
            if let arrangement {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(Array(arrangement.sectionIDs.enumerated()), id: \.offset) { index, id in
                            passChip(index: index, sectionID: id, in: arrangement)
                        }
                        endZone(arrangement)
                    }.padding(.vertical, 1).padding(.horizontal, 5)
                }
            } else {
                Text("Master — Choose an arrangement to change the flow of this presentation.")
                    .font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary).lineLimit(1)
                Spacer(minLength: 0)
            }
        }
    }

    private var arrangementMenu: some View {
        Menu {
            Toggle("Master", isOn: Binding(get: { arrangement == nil }, set: { if $0 { choose("") } }))
            ForEach(item.arrangements ?? []) { option in
                Toggle(option.name, isOn: Binding(get: { option.id == arrangement?.id }, set: { if $0 { choose(option.id) } }))
            }
            Divider()
            Button { startNaming(.new) } label: { MenuPictureLabel("New arrangement…", systemImage: "plus") }
            if let arrangement {
                Button { startNaming(.rename(arrangement.id)) } label: { MenuPictureLabel("Rename “\(arrangement.name)”…", systemImage: "pencil") }
                Button { run("duplicate_arrangement", ["item_id": item.id, "arrangement_id": arrangement.id]) } label: {
                    MenuPictureLabel("Duplicate “\(arrangement.name)”", systemImage: "plus.square.on.square")
                }
                Button(role: .destructive) { run("delete_arrangement", ["item_id": item.id, "arrangement_id": arrangement.id]) } label: {
                    MenuPictureLabel("Delete “\(arrangement.name)”", systemImage: "trash")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(arrangement?.name ?? "Master").lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(Desk.font(size: 8.5, weight: .semibold)).foregroundStyle(Desk.secondary)
            }
            .font(Desk.font(size: 12, weight: .semibold)).foregroundStyle(Desk.primary)
            .padding(.horizontal, 10).frame(minWidth: 118, minHeight: 26, alignment: .leading)
            .background(.white.opacity(0.07), in: Desk.controlShape)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Arrangement").accessibilityValue(arrangement?.name ?? "Master")
        .help("Choose the master or the arrangement that plays, or make, rename, duplicate or delete one")
    }

    // MARK: Chips

    private func sectionChip(_ section: SongSection, at index: Int, in order: [String]) -> some View {
        let name = Self.placeName(section.name, at: index, in: order)
        return Button { append(section.id) } label: { chip(name, color: section.color) }
            .buttonStyle(.plain)
            .help(arrangement.map { "Click to add \(section.name) to the end of \($0.name), or drag it down into place. Drag along this row to move its slides in the master." }
                  ?? "Drag along this row to move \(section.name)'s slides in the master")
            .onDrag { DeskDrag.provider(type: DeskDrag.section, value: "master:\(index):\(section.id)") }
            .modifier(ChipDrop(row: .sections, index: index, last: index == order.count - 1, spot: $dropSpot, operation: .move) {
                receiveInMaster($0, at: $1, order: order)
            })
            .contextMenu {
                Button { append(section.id) } label: { MenuPictureLabel("Add to end of arrangement", systemImage: "plus") }
                    .disabled(arrangement == nil)
                Divider()
                Button { moveInMaster(index, to: index - 1, order: order) } label: { MenuPictureLabel("Move earlier in master", systemImage: "arrow.left") }
                    .disabled(index == 0)
                Button { moveInMaster(index, to: index + 1, order: order) } label: { MenuPictureLabel("Move later in master", systemImage: "arrow.right") }
                    .disabled(index + 1 == order.count)
            }
            .accessibilityLabel("Section \(name), \(index + 1) of \(order.count) in the master")
            .accessibilityHint(arrangement == nil ? "Drag to move its slides" : "Adds it to the end of the arrangement")
            .accessibilityAction(named: "Move earlier in master") { moveInMaster(index, to: index - 1, order: order) }
            .accessibilityAction(named: "Move later in master") { moveInMaster(index, to: index + 1, order: order) }
    }

    private func passChip(index: Int, sectionID: String, in arrangement: SongArrangement) -> some View {
        let section = sections.first { $0.id == sectionID }
        let name = section.map { Self.placeName($0.name, at: index, in: arrangement.sectionIDs) } ?? "Missing section"
        let state = passState(index)
        return chip(name, color: section?.color ?? "#555555", state: state,
                    removable: hovered == index) { remove(at: index, from: arrangement) }
            .onHover { inside in hovered = inside ? index : (hovered == index ? nil : hovered) }
            .onDrag { DeskDrag.provider(type: DeskDrag.section, value: "pass:\(index)") }
            .modifier(ChipDrop(row: .arrangement, index: index, last: false, spot: $dropSpot, operation: .copy) {
                receive($0, at: $1, into: arrangement)
            })
            .contextMenu {
                Button { move(index, to: index - 1, in: arrangement) } label: { MenuPictureLabel("Move earlier", systemImage: "arrow.left") }
                    .disabled(index == 0)
                Button { move(index, to: index + 2, in: arrangement) } label: { MenuPictureLabel("Move later", systemImage: "arrow.right") }
                    .disabled(index + 1 == arrangement.sectionIDs.count)
                Button { save(arrangement, inserting: sectionID, at: index + 1) } label: { MenuPictureLabel("Repeat \(name)", systemImage: "repeat") }
                Divider()
                Button(role: .destructive) { remove(at: index, from: arrangement) } label: {
                    MenuPictureLabel("Remove from \(arrangement.name)", systemImage: "minus.circle")
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(name), \(index + 1) of \(arrangement.sectionIDs.count)")
            .accessibilityValue(state == .live ? "Live" : state == .next ? "Next" : "")
            .accessibilityAction(named: "Move earlier") { move(index, to: index - 1, in: arrangement) }
            .accessibilityAction(named: "Move later") { move(index, to: index + 2, in: arrangement) }
            .accessibilityAction(named: "Remove") { remove(at: index, from: arrangement) }
    }

    /// The end of the arrangement: a drop target, and a menu of sections to add for anyone not dragging.
    private func endZone(_ arrangement: SongArrangement) -> some View {
        Menu {
            ForEach(sections) { section in
                Button(section.name) { append(section.id) }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus")
                if arrangement.sectionIDs.isEmpty { Text("Drag a section here") }
            }
            .font(Desk.font(size: 11, weight: .semibold)).foregroundStyle(Desk.secondary)
            .padding(.horizontal, 10).frame(minHeight: 24)
            .overlay { Capsule().strokeBorder(Desk.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
            .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Add a section to the end, or drop one here")
        .accessibilityLabel("Add a section to the end")
        .modifier(ChipDrop(row: .arrangement, index: arrangement.sectionIDs.count, last: false, halves: false, spot: $dropSpot, operation: .copy) {
            receive($0, at: $1, into: arrangement)
        })
    }

    private enum PassState { case none, live, next }

    private func chip(_ name: String, color: String, state: PassState = .none, removable: Bool = false,
                      remove: (() -> Void)? = nil) -> some View {
        let fill = Color(slideHex: color)
        return HStack(spacing: 5) {
            if state != .none {
                Circle().fill(state == .live ? Desk.live : Desk.next).frame(width: 6, height: 6)
                    .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1))
            }
            Text(name).lineLimit(1)
            if removable, let remove {
                Button(action: remove) { Image(systemName: "xmark.circle.fill").font(Desk.font(size: 11)) }
                    .buttonStyle(.plain).deskIcon("Remove \(name)")
            }
        }
        .font(Desk.font(size: 11.5, weight: .semibold))
        .foregroundStyle(Self.readableText(on: color))
        .padding(.horizontal, 9).frame(minHeight: 24)
        .background(fill.opacity(0.9), in: Capsule())
        .overlay {
            if state != .none {
                Capsule().strokeBorder(state == .live ? Desk.live : Desk.next, lineWidth: 2).padding(-2.5)
            }
        }
        .padding(state == .none ? 0 : 2.5)
        .contentShape(Capsule())
    }

    private func caption(_ text: String) -> some View {
        SectionCaption(label: text).frame(width: 118, alignment: .leading)
    }

    /// A section's name, numbered when it comes more than once in the row, such as Chorus 2.
    static func placeName(_ name: String, at index: Int, in order: [String]) -> String {
        let id = order[index]
        guard order.filter({ $0 == id }).count > 1 else { return name }
        return "\(name) \(order.prefix(index + 1).filter { $0 == id }.count)"
    }

    /// Whether this pass holds the live slide, or the slide Next will take.
    private func passState(_ index: Int) -> PassState {
        func pass(of slideID: String?, occurrence: Int) -> Int? {
            guard let slideID, let position = item.position(of: slideID, occurrence: occurrence), !position.outsidePlayOrder,
                  position.item.id == item.id else { return nil }
            return position.passIndex
        }
        guard item.slides.contains(where: { $0.id == cues.current }) else { return .none }
        let live = pass(of: cues.current, occurrence: cues.currentOccurrence)
        if live == index { return .live }
        let next = item.slides.contains(where: { $0.id == cues.next }) ? pass(of: cues.next, occurrence: cues.nextOccurrence) : nil
        return next == index && next != live ? .next : .none
    }

    // MARK: Changes

    private func payload(_ providers: [NSItemProvider], _ use: @escaping (String) -> Void) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(DeskDrag.section.identifier) }) else { return false }
        provider.loadDataRepresentation(forTypeIdentifier: DeskDrag.section.identifier) { data, _ in
            guard let data, let text = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async { use(text) }
        }
        return true
    }

    /// A drop on the arrangement: a section from the Sections row is added there, and a pass moves there.
    private func receive(_ providers: [NSItemProvider], at index: Int, into arrangement: SongArrangement) -> Bool {
        payload(providers) { text in
            let parts = text.split(separator: ":").map(String.init)
            if parts.first == "master", parts.count == 3 {
                save(arrangement, inserting: parts[2], at: index)
            } else if parts.first == "pass", parts.count == 2, let from = Int(parts[1]) {
                move(from, to: index, in: arrangement)
            }
        }
    }

    /// A drop on the Sections row: a section dragged along it moves its slides in the master.
    private func receiveInMaster(_ providers: [NSItemProvider], at destination: Int, order: [String]) -> Bool {
        payload(providers) { text in
            let parts = text.split(separator: ":").map(String.init)
            guard parts.first == "master", parts.count == 3, let from = Int(parts[1]), order.indices.contains(from) else { return }
            moveInMaster(from, to: destination > from ? destination - 1 : destination, order: order)
        }
    }

    /// Moves the section written at `from` in the master, with its slides, to the final place `to`.
    private func moveInMaster(_ from: Int, to: Int, order: [String]) {
        guard order.indices.contains(from), order.indices.contains(to), from != to else { return }
        let place = order.prefix(from + 1).filter { $0 == order[from] }.count
        run("move_section", ["item_id": item.id, "section": order[from], "place": place, "to_index": to])
    }

    /// Moves one pass so it lands before the pass now at `destination` (or at the end), as a drop between chips does.
    private func move(_ from: Int, to destination: Int, in arrangement: SongArrangement) {
        var order = arrangement.sectionIDs
        guard order.indices.contains(from), (0...order.count).contains(destination), destination != from, destination != from + 1 else { return }
        order.move(fromOffsets: IndexSet(integer: from), toOffset: destination)
        save(arrangement, order: order)
    }

    private func save(_ arrangement: SongArrangement, inserting sectionID: String, at index: Int) {
        var order = arrangement.sectionIDs
        order.insert(sectionID, at: min(max(0, index), order.count))
        save(arrangement, order: order)
    }

    private func remove(at index: Int, from arrangement: SongArrangement) {
        var order = arrangement.sectionIDs
        guard order.indices.contains(index) else { return }
        order.remove(at: index)
        hovered = nil
        save(arrangement, order: order)
    }

    private func append(_ sectionID: String) {
        guard let arrangement else { return }
        save(arrangement, inserting: sectionID, at: arrangement.sectionIDs.count)
    }

    private func save(_ arrangement: SongArrangement, order: [String]) {
        run("save_arrangement", ["item_id": item.id, "arrangement_id": arrangement.id, "sections": order])
    }

    private func choose(_ id: String) {
        run("choose_arrangement", ["item_id": item.id, "arrangement_id": id])
    }

    private var namingTitle: String {
        if case .rename = naming { return "Rename arrangement" }
        return "New arrangement"
    }

    private func startNaming(_ mode: Naming) {
        switch mode {
        case .new: run("set_song_tools", ["arrangement_name": item.uniqueArrangementName("New arrangement")])
        case .rename(let id): run("set_song_tools", ["arrangement_name": item.arrangements?.first { $0.id == id }?.name ?? ""])
        }
        naming = mode
    }

    private func finishNaming(_ mode: Naming) {
        let name = choices.songTools.arrangementName.trimmingCharacters(in: .whitespaces)
        switch mode {
        case .new: run("save_arrangement", ["item_id": item.id, "name": name, "choose": true])
        case .rename(let id): run("save_arrangement", ["item_id": item.id, "arrangement_id": id, "name": name])
        }
    }

    /// Dark or light words, whichever reads on a church's own section color.
    static func readableText(on hex: String) -> Color {
        let rgb = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
        let channels = [rgb >> 16 & 255, rgb >> 8 & 255, rgb & 255].map { Double($0) / 255 }
        let luminance = 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]
        return luminance > 0.6 ? .black.opacity(0.85) : .white
    }
}

/// Makes a chip in the arrangement bar a drop target. The pointer's half of the chip says whether a section lands
/// before or after it, and the mark is drawn over the gap between chips, so nothing moves while dragging.
private struct ChipDrop: ViewModifier {
    let row: ArrangementBar.BarRow
    let index: Int
    /// The last chip of a row with nothing after it draws the mark at its end too.
    let last: Bool
    var halves = true
    @Binding var spot: ArrangementBar.DropSpot?
    let operation: DropOperation
    let perform: ([NSItemProvider], Int) -> Bool
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .overlay(alignment: .leading) { if spot?.row == row && spot?.index == index { mark.offset(x: -4) } }
            .overlay(alignment: .trailing) { if last && spot?.row == row && spot?.index == index + 1 { mark.offset(x: 4) } }
            .onDrop(of: [DeskDrag.section], delegate: Delegate(chip: self))
    }

    private var mark: some View {
        Capsule().fill(Desk.accent).frame(width: 3, height: 22).allowsHitTesting(false).accessibilityHidden(true)
    }

    private func landing(_ info: DropInfo) -> Int {
        halves && info.location.x >= width / 2 ? index + 1 : index
    }

    private struct Delegate: DropDelegate {
        let chip: ChipDrop

        func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [DeskDrag.section]) }

        func dropEntered(info: DropInfo) { _ = dropUpdated(info: info) }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            let next = ArrangementBar.DropSpot(row: chip.row, index: chip.landing(info), owner: chip.index)
            if chip.spot != next { chip.spot = next }
            return DropProposal(operation: chip.operation)
        }

        /// Only the chip showing the mark clears it, so entering the next chip before leaving this one keeps it.
        func dropExited(info: DropInfo) {
            if chip.spot?.row == chip.row, chip.spot?.owner == chip.index { chip.spot = nil }
        }

        func performDrop(info: DropInfo) -> Bool {
            let landing = chip.landing(info)
            chip.spot = nil
            return chip.perform(info.itemProviders(for: [DeskDrag.section]), landing)
        }
    }
}
