import Foundation

/// A section name a church keeps for every presentation, such as Verse 1, Chorus or Point 1, with its color and an
/// optional key that goes to it while the presentation is live. A slide's Section menu offers these.
struct SavedSection: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var color: String
    /// One letter or digit that goes to this section, such as c for Chorus.
    var hotKey: String?
    /// The letter is pressed alone in Run, as a slide's hot key is, rather than with Control. Only letters can be
    /// pressed alone; a slide's own letter comes first in its presentation.
    var plainKey: Bool?

    var pressedAlone: Bool { plainKey == true }

    /// The key in the words commands use: "Control-C", or "C" when it is pressed alone.
    var keyName: String? {
        guard let hotKey, !hotKey.isEmpty else { return nil }
        return (pressedAlone ? "" : "Control-") + hotKey.uppercased()
    }

    var record: JSONRecord {
        var record: JSONRecord = ["section_id": id, "name": name, "color": color]
        record["hot_key"] = hotKey
        record["hot_key_style"] = hotKey == nil ? nil : pressedAlone ? "plain" : "control"
        record["key"] = keyName
        return record
    }
}

/// A slide label a church keeps for every presentation, such as Instrumental or Spoken Word, with its color. A label
/// is a cue for the band and the team on one slide; it never changes which section the slide is in.
struct SavedLabel: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var color: String

    var record: JSONRecord { ["label_id": id, "name": name, "color": color] }
}

/// The saved sections and slide labels, kept in Settings › Sections & Labels and offered in every slide's
/// right-click menu, in the slide editor and on stage screens.
struct SectionsAndLabels: Codable, Equatable {
    var sections = SectionsAndLabels.standardSections
    var labels = SectionsAndLabels.standardLabels

    /// The label a slide has when it has none of its own: the section's name repeats, or this word when it has no section.
    static let plainLabel = "Slide"

    /// The usual song sections. Their IDs stay the same on every computer so a church's copies sync as one list.
    static let standardSections: [SavedSection] = {
        var names: [(String, String?)] = [("Verse", "v")]
        names += (1...6).map { ("Verse \($0)", nil) }
        names += [("Chorus", "c")] + (1...4).map { ("Chorus \($0)", nil) }
        names += [("Bridge", "b")] + (1...3).map { ("Bridge \($0)", nil) }
        names += [("Pre-Chorus", "p"), ("Tag", "t"), ("Intro", "i"), ("Ending", "e"), ("Outro", nil), ("Interlude", nil),
                  ("Vamp", nil), ("Turnaround", nil), ("Blank", nil)]
        return names.map { name, key in
            SavedSection(id: "section-" + name.lowercased().replacingOccurrences(of: " ", with: "-"), name: name,
                         color: SongSection.color(for: name), hotKey: key)
        }
    }()

    static let standardLabels: [SavedLabel] = [
        SavedLabel(id: "label-blank-slide", name: "Blank Slide", color: "#64748B"),
        SavedLabel(id: "label-instrumental", name: "Instrumental", color: "#0EA5E9"),
        SavedLabel(id: "label-repeat", name: "Repeat", color: "#F59E0B"),
        SavedLabel(id: "label-spoken-word", name: "Spoken Word", color: "#EC4899")
    ]

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        sections = (try? values.decodeIfPresent([SavedSection].self, forKey: .sections)) ?? Self.standardSections
        labels = (try? values.decodeIfPresent([SavedLabel].self, forKey: .labels)) ?? Self.standardLabels
    }

    func section(named name: String) -> SavedSection? { sections.first { $0.name.matchesName(name) } }
    func label(named name: String) -> SavedLabel? { labels.first { $0.name.matchesName(name) } }

    var record: JSONRecord { ["sections": sections.map(\.record), "labels": labels.map(\.record)] }
}

extension String {
    /// The same name typed with other capitals or spaces around it.
    func matchesName(_ other: String) -> Bool {
        trimmingCharacters(in: .whitespaces).localizedCaseInsensitiveCompare(other.trimmingCharacters(in: .whitespaces)) == .orderedSame
    }
}

extension ServiceItem {
    /// The label a slide shows after its section, such as Instrumental, or nil when it has none of its own: its label
    /// only repeats its section's name or is the plain word Slide, as Label › None leaves it.
    func ownLabel(of slide: StudioSlide) -> String? {
        if let section = section(of: slide), slide.label.matchesName(section.name) { return nil }
        return slide.label.matchesName(SectionsAndLabels.plainLabel) ? nil : slide.label
    }

    /// The slide's section and label in words, as its tile shows them, such as "Verse 2 · Instrumental".
    func caption(of slide: StudioSlide) -> String {
        let parts = [section(of: slide)?.name, ownLabel(of: slide)].compactMap { $0 }
        return parts.isEmpty ? slide.label : parts.joined(separator: " · ")
    }

    /// The label a slide gets when its own label is taken away, as Label › None does.
    func plainLabel(of slide: StudioSlide) -> String { section(of: slide)?.name ?? SectionsAndLabels.plainLabel }

    /// Starts a section at a slide, as choosing one in a slide's Section menu does: the slide and the slides after it
    /// that were in the same section move to it, so choosing a section partway through one splits it. A section of
    /// the same name in this presentation is reused. Labels that only repeated the old section's name follow it.
    @discardableResult
    mutating func startSection(named name: String, color: String?, defaultColor: String, at slideIndex: Int) -> SongSection {
        let old = slides[slideIndex].groupID
        let oldName = section(of: slides[slideIndex])?.name
        var all = sections ?? []
        let target: SongSection
        if let match = all.firstIndex(where: { $0.name.matchesName(name) }) {
            if let color { all[match].color = color }
            target = all[match]
        } else {
            target = SongSection(name: name, color: color ?? defaultColor)
            all.append(target)
        }
        sections = all
        var index = slideIndex
        repeat {
            slides[index].groupID = target.id
            if let oldName, slides[index].label.matchesName(oldName) { slides[index].label = target.name }
            index += 1
        } while index < slides.count && slides[index].groupID == old && old != target.id
        if let old, old != target.id { retire(old, replacedBy: target.id) }
        return target
    }

    /// Takes away the section a slide is in, as Remove section does: that run of slides joins the section before
    /// it, or has no section when it comes first.
    mutating func removeSection(at slideIndex: Int) {
        guard let old = slides[slideIndex].groupID else { return }
        var start = slideIndex
        while start > 0, slides[start - 1].groupID == old { start -= 1 }
        var end = slideIndex
        while end + 1 < slides.count, slides[end + 1].groupID == old { end += 1 }
        let previous = start > 0 ? slides[start - 1].groupID : nil
        let oldName = sections?.first { $0.id == old }?.name
        let newName = previous.flatMap { id in sections?.first { $0.id == id }?.name }
        for index in start...end {
            slides[index].groupID = previous
            if let oldName, let newName, slides[index].label.matchesName(oldName) { slides[index].label = newName }
        }
        retire(old, replacedBy: nil)
    }

    /// Renames or recolors one section. Labels that only repeated its name follow the new name.
    mutating func updateSection(_ id: String, name: String?, color: String?) throws {
        guard let index = sections?.firstIndex(where: { $0.id == id }) else { throw StudioError("That section is not in this presentation.") }
        if let name {
            guard !(sections ?? []).contains(where: { $0.id != id && $0.name.matchesName(name) }) else {
                throw StudioError("This presentation already has a section called \(name). Choose it from the Section menu instead.")
            }
            let oldName = sections![index].name
            for slide in slides.indices where slides[slide].groupID == id && slides[slide].label.matchesName(oldName) {
                slides[slide].label = name
            }
            sections![index].name = name
        }
        if let color { sections![index].color = color }
    }

    /// Drops a section no slide is in any more. Where an arrangement played it, it plays the section that took its
    /// slides instead, so splitting or renaming a section never breaks an arrangement.
    private mutating func retire(_ id: String, replacedBy replacement: String?) {
        guard !slides.contains(where: { $0.groupID == id }) else { return }
        sections?.removeAll { $0.id == id }
        if sections?.isEmpty == true { sections = nil }
        for arrangement in (arrangements ?? []).indices {
            if let replacement {
                arrangements![arrangement].sectionIDs = arrangements![arrangement].sectionIDs.map { $0 == id ? replacement : $0 }
            } else {
                arrangements![arrangement].sectionIDs.removeAll { $0 == id }
            }
        }
    }
}

extension StudioSession {
    var sectionsAndLabels: SectionsAndLabels {
        get { showSetup.sectionsAndLabels }
        set { showSetup.sectionsAndLabels = newValue }
    }

    /// The color a new section gets: the saved section's of that name, or the usual color for the name.
    func sectionColor(for name: String) -> String { sectionsAndLabels.section(named: name)?.color ?? SongSection.color(for: name) }

    /// The color of a saved label of that name, or nil for a label that is not saved.
    func labelColor(for label: String) -> String? { sectionsAndLabels.label(named: label)?.color }
}

extension ShowCommands {
    private static func hexColor(_ value: String?, _ what: String) throws -> String? {
        guard let value else { return nil }
        guard value.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil else { throw StudioError("Use a six-digit color such as #3B82F6 for \(what).") }
        return value.uppercased()
    }

    private static func savedName(_ value: String?, _ what: String) throws -> String? {
        guard let value else { return nil }
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        try StudioValidation.name(name, what)
        guard name.count <= 40 else { throw StudioError("\(what) can be up to 40 characters.") }
        return name
    }

    /// A section's key from hot_key and hot_key_style, or nil when neither was given. The style kept is the
    /// section's own unless a new one is given; a new key with no style is pressed with Control.
    private static func hotKey(_ value: String?, style: String?, current: SavedSection?, among sections: [SavedSection]) throws -> (key: String?, plain: Bool)? {
        guard value != nil || style != nil else { return nil }
        let key = (value ?? current?.hotKey ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        if key.isEmpty {
            guard value != nil else { throw StudioError("Give the section a hot_key before choosing how it is pressed.") }
            return (nil, false)
        }
        let plain: Bool
        switch style {
        case nil: plain = current?.pressedAlone ?? false
        case "plain": plain = true
        case "control": plain = false
        default: throw StudioError("Choose plain (the letter alone, in Run) or control (Control with the key) for hot_key_style.")
        }
        guard key.count == 1, key.range(of: "^[a-z0-9]$", options: .regularExpression) != nil else { throw StudioError("Choose one letter or digit for the shortcut.") }
        if plain, key.range(of: "^[a-z]$", options: .regularExpression) == nil { throw StudioError("Only a letter can be pressed alone. Use Control with \(key) instead.") }
        if let other = sections.first(where: { $0.id != current?.id && $0.hotKey == key && $0.pressedAlone == plain }) {
            throw StudioError("\(other.keyName ?? key.uppercased()) already goes to \(other.name). Choose another key or clear that one first.")
        }
        return (key, plain)
    }

    private static func uniqueName(_ base: String, in names: [String]) -> String {
        var name = base
        var number = 2
        while names.contains(where: { $0.matchesName(name) }) { name = "\(base) \(number)"; number += 1 }
        return name
    }

    static let sectionsAndLabelsResult = CommandField.structure([
        CommandField("sections", "array", "Saved sections in order, each with section_id, name, color, hot_key (the letter or digit that goes to it), hot_key_style (control: pressed with Control, as Presentation › Go to Section shows; plain: the letter alone in Run, as a slide's hot key) and key (such as Control-C, or C).", items: ["type": "object"]),
        CommandField("labels", "array", "Saved slide labels in order, each with label_id, name and color.", items: ["type": "object"])
    ])

    static let sectionsAndLabelsCommands: [CommandDefinition] = [
        CommandDefinition("get_sections_and_labels", "Read the saved sections and slide labels: the names and colors a slide's Section and Label menus offer in every presentation, as Settings › Sections & Labels lists them, with each section's key (Control with a letter or digit, or a letter pressed alone in Run).",
                          [], result: sectionsAndLabelsResult, readOnly: true) { state, _ in
            state.session.sectionsAndLabels.record
        },
        CommandDefinition("create_saved_section", "Add a saved section, as Add does in Settings › Sections & Labels. A slide's Section menu offers it in every presentation.",
                          [CommandField("name", "string", "Section name, such as Verse 7 or Point 1. Defaults to a unique New section.", required: false),
                           CommandField("color", "string", "Six-digit color such as #3B82F6. Defaults to the usual color for the name.", required: false),
                           CommandField("hot_key", "string", "A letter or digit that goes to the section while it is live. Empty for none.", required: false),
                           CommandField("hot_key_style", "string", "control (the default): pressed with Control, such as Control-C. plain: the letter alone in Run; a slide's own hot key comes first in its presentation.", required: false, choices: ["control", "plain"])],
                          result: CommandField.structure([CommandField("section_id", "string", "The new saved section.")]), draftEdit: true) { state, args in
            var setup = state.session.sectionsAndLabels
            let name = try savedName(args.optionalString("name"), "Section name") ?? uniqueName("New section", in: setup.sections.map(\.name))
            guard setup.section(named: name) == nil else { throw StudioError("There is already a saved section called \(name).") }
            let key = try hotKey(args.optionalString("hot_key"), style: args.optionalString("hot_key_style"), current: nil, among: setup.sections)
            let section = SavedSection(name: name, color: try hexColor(args.optionalString("color"), name) ?? SongSection.color(for: name),
                                       hotKey: key?.key, plainKey: key?.plain == true ? true : nil)
            setup.sections.append(section)
            state.session.sectionsAndLabels = setup
            return ["section_id": section.id]
        },
        CommandDefinition("update_saved_section", "Change a saved section's name, color or key, as Settings › Sections & Labels does. A new name or color also changes the sections of that name in this service, and slide labels that only repeated the old name.",
                          [CommandField("section_id", "string", "Saved section from get_sections_and_labels."),
                           CommandField("name", "string", "New name.", required: false),
                           CommandField("color", "string", "Six-digit color such as #3B82F6.", required: false),
                           CommandField("hot_key", "string", "A letter or digit that goes to the section. Empty removes it.", required: false),
                           CommandField("hot_key_style", "string", "control: pressed with Control, such as Control-C. plain: the letter alone in Run; a slide's own hot key comes first in its presentation. Leave it out to keep the section's style.", required: false, choices: ["control", "plain"])],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            var setup = state.session.sectionsAndLabels
            let id = args.string("section_id")
            guard let index = setup.sections.firstIndex(where: { $0.id == id }) else { throw StudioError("Choose a saved section from get_sections_and_labels.") }
            let oldName = setup.sections[index].name
            let name = try savedName(args.optionalString("name"), "Section name")
            if let name, setup.sections.contains(where: { $0.id != id && $0.name.matchesName(name) }) { throw StudioError("There is already a saved section called \(name).") }
            let color = try hexColor(args.optionalString("color"), name ?? oldName)
            if let key = try hotKey(args.optionalString("hot_key"), style: args.optionalString("hot_key_style"), current: setup.sections[index], among: setup.sections) {
                setup.sections[index].hotKey = key.key
                setup.sections[index].plainKey = key.plain ? true : nil
            }
            if let name { setup.sections[index].name = name }
            if let color { setup.sections[index].color = color }
            state.session.sectionsAndLabels = setup
            // Sections of that name in this service follow the saved one, as long as the new name is free there.
            for item in state.session.service.items.indices {
                guard let section = state.session.service.items[item].sections?.first(where: { $0.name.matchesName(oldName) }) else { continue }
                let rename = name.flatMap { new in state.session.service.items[item].sections?.contains { $0.id != section.id && $0.name.matchesName(new) } == true ? nil : new }
                try state.session.service.items[item].updateSection(section.id, name: rename, color: color)
            }
            return ["ok": true]
        },
        CommandDefinition("delete_saved_section", "Remove a saved section from the Section menus, as Remove does in Settings › Sections & Labels. Presentations keep their own sections.",
                          [CommandField("section_id", "string", "Saved section from get_sections_and_labels.")], result: PresentationCommands.ack, draftEdit: true) { state, args in
            guard state.session.sectionsAndLabels.sections.contains(where: { $0.id == args.string("section_id") }) else { throw StudioError("Choose a saved section from get_sections_and_labels.") }
            state.session.sectionsAndLabels.sections.removeAll { $0.id == args.string("section_id") }
            return ["ok": true]
        },
        CommandDefinition("create_saved_label", "Add a saved slide label, as Add does in Settings › Sections & Labels. A slide's Label menu offers it in every presentation.",
                          [CommandField("name", "string", "Label, such as Instrumental or Pause. Defaults to a unique New label.", required: false),
                           CommandField("color", "string", "Six-digit color such as #0EA5E9. Defaults to gray.", required: false)],
                          result: CommandField.structure([CommandField("label_id", "string", "The new saved label.")]), draftEdit: true) { state, args in
            var setup = state.session.sectionsAndLabels
            let name = try savedName(args.optionalString("name"), "Label") ?? uniqueName("New label", in: setup.labels.map(\.name))
            guard setup.label(named: name) == nil else { throw StudioError("There is already a saved label called \(name).") }
            let label = SavedLabel(name: name, color: try hexColor(args.optionalString("color"), name) ?? "#64748B")
            setup.labels.append(label)
            state.session.sectionsAndLabels = setup
            return ["label_id": label.id]
        },
        CommandDefinition("update_saved_label", "Change a saved slide label's name or color, as Settings › Sections & Labels does. The color shows on every slide with that label; a new name also renames the label on this service's slides.",
                          [CommandField("label_id", "string", "Saved label from get_sections_and_labels."),
                           CommandField("name", "string", "New name.", required: false),
                           CommandField("color", "string", "Six-digit color such as #0EA5E9.", required: false)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            var setup = state.session.sectionsAndLabels
            let id = args.string("label_id")
            guard let index = setup.labels.firstIndex(where: { $0.id == id }) else { throw StudioError("Choose a saved label from get_sections_and_labels.") }
            let oldName = setup.labels[index].name
            let name = try savedName(args.optionalString("name"), "Label")
            if let name, setup.labels.contains(where: { $0.id != id && $0.name.matchesName(name) }) { throw StudioError("There is already a saved label called \(name).") }
            if let color = try hexColor(args.optionalString("color"), name ?? oldName) { setup.labels[index].color = color }
            if let name {
                setup.labels[index].name = name
                for item in state.session.service.items.indices {
                    for slide in state.session.service.items[item].slides.indices where state.session.service.items[item].slides[slide].label.matchesName(oldName) {
                        state.session.service.items[item].slides[slide].label = name
                    }
                }
            }
            state.session.sectionsAndLabels = setup
            return ["ok": true]
        },
        CommandDefinition("delete_saved_label", "Remove a saved slide label from the Label menus, as Remove does in Settings › Sections & Labels. Slides keep the words of their labels, without its color.",
                          [CommandField("label_id", "string", "Saved label from get_sections_and_labels.")], result: PresentationCommands.ack, draftEdit: true) { state, args in
            guard state.session.sectionsAndLabels.labels.contains(where: { $0.id == args.string("label_id") }) else { throw StudioError("Choose a saved label from get_sections_and_labels.") }
            state.session.sectionsAndLabels.labels.removeAll { $0.id == args.string("label_id") }
            return ["ok": true]
        },
        CommandDefinition("start_section", "Start a section at a slide, in any kind of presentation, as choosing a section in the slide's Section menu does: the slide and the slides after it that were in the same section join it, so choosing one partway through a section splits it. A section of that name already in the presentation is reused; otherwise it gets the saved section's color or the usual color for its name. Arrangements that played a section emptied this way play the new one.",
                          [PresentationCommands.slideID,
                           CommandField("section", "string", "Section name, such as Chorus, Verse 2 or Point 1."),
                           CommandField("color", "string", "Six-digit color for the section, as Edit… sets it. Omit to keep or choose the usual color.", required: false)],
                          result: CommandField.structure([CommandField("section_id", "string", "The section the slide is in now."),
                                                          CommandField("slide_ids", "array", "The slides in that section.", items: ["type": "string"])]),
                          draftEdit: true) { state, args in
            let location = try state.session.slideLocation(args.string("slide_id"))
            let name = try savedName(args.string("section"), "Section name") ?? ""
            let color = try hexColor(args.optionalString("color"), name)
            var item = state.session.service.items[location.item]
            let section = item.startSection(named: name, color: color, defaultColor: state.session.sectionColor(for: name), at: location.slide)
            state.session.service.items[location.item] = item
            return ["section_id": section.id, "slide_ids": item.slides.filter { $0.groupID == section.id }.map(\.id)]
        },
        CommandDefinition("remove_slide_section", "Take away the section a slide is in, as Remove section does in the slide's Section menu: that run of slides joins the section before it, or has no section when it comes first.",
                          [PresentationCommands.slideID], result: PresentationCommands.ack, draftEdit: true) { state, args in
            let location = try state.session.slideLocation(args.string("slide_id"))
            guard state.session.service.items[location.item].slides[location.slide].groupID != nil else { throw StudioError("That slide is not in a section.") }
            state.session.service.items[location.item].removeSection(at: location.slide)
            return ["ok": true]
        },
        CommandDefinition("update_section", "Rename or recolor one section of a presentation, as Edit… in a slide's Section menu does. Slide labels that only repeated its name follow the new name. Saved sections stay as they are.",
                          [ShowCommands.songItem, CommandField("section", "string", "Section name or ID from list_song_sections."),
                           CommandField("name", "string", "New name.", required: false),
                           CommandField("color", "string", "Six-digit color such as #EF4444.", required: false)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.itemIndex(args.string("item_id"))
            guard let id = state.session.sectionIndex(args.string("section"), in: state.session.service.items[index]) else { throw StudioError("This presentation has no section called \(args.string("section")).") }
            let name = try savedName(args.optionalString("name"), "Section name")
            try state.session.service.items[index].updateSection(id, name: name, color: try hexColor(args.optionalString("color"), name ?? "the section"))
            return ["ok": true]
        },
        CommandDefinition("set_slide_label", "Set slides' labels, as a slide's Label menu does: a cue for the band and the team, such as Instrumental or Spoken Word, shown after the section on the slide and available to stage screens. An empty label is None: the slide shows only its section. With a color the label is also saved, or its saved color changed, so every slide with that label shows it.",
                          [CommandField("slide_ids", "array", "Slides to label.", items: ["type": "string"]),
                           CommandField("label", "string", "The label, or empty for none."),
                           CommandField("color", "string", "Six-digit color, which saves the label with this color.", required: false)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let label = args.string("label").trimmingCharacters(in: .whitespacesAndNewlines)
            let ids = args.strings("slide_ids") ?? []
            guard !ids.isEmpty else { throw StudioError("Choose at least one slide.") }
            for id in ids {
                let location = try state.session.slideLocation(id)
                let item = state.session.service.items[location.item]
                state.session.service.items[location.item].slides[location.slide].label = label.isEmpty ? item.plainLabel(of: item.slides[location.slide]) : label
            }
            if let color = try hexColor(args.optionalString("color"), label) {
                guard !label.isEmpty else { throw StudioError("Name the label to give it a color.") }
                guard label.count <= 40 else { throw StudioError("Label can be up to 40 characters.") }
                if let index = state.session.sectionsAndLabels.labels.firstIndex(where: { $0.name.matchesName(label) }) {
                    state.session.sectionsAndLabels.labels[index].color = color
                } else {
                    state.session.sectionsAndLabels.labels.append(SavedLabel(name: label, color: color))
                }
            }
            return ["ok": true]
        }
    ]
}
