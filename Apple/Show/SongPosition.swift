import Foundation

/// One pass through a song section in the order the song plays: the arrangement's entries when one is chosen, or
/// each run of slides in the same section as written. A chorus sung three times is three passes. Playback, stage
/// screens and a section timeline all read the song through these, so they always agree.
struct SectionPass: Equatable {
    /// The song section, or nil for slides that belong to no section.
    let sectionID: String?
    /// Which pass through this section this is: 2 for the second chorus.
    let pass: Int
    /// The slides in this pass, as indices into the presentation's slides, with the occurrence of each.
    let entries: [(slideIndex: Int, occurrence: Int)]

    static func == (left: SectionPass, right: SectionPass) -> Bool {
        left.sectionID == right.sectionID && left.pass == right.pass
            && left.entries.map(\.slideIndex) == right.entries.map(\.slideIndex) && left.entries.map(\.occurrence) == right.entries.map(\.occurrence)
    }
}

extension ServiceItem {
    /// The song's section passes in play order. With an arrangement, slides outside any section still play at the
    /// end, so nothing disappears.
    var sectionPasses: [SectionPass] {
        var passes: [SectionPass] = []
        var passCounts: [String: Int] = [:]
        func add(_ sectionID: String?, _ entries: [(Int, Int)]) {
            guard !entries.isEmpty else { return }
            let key = sectionID ?? ""
            passCounts[key, default: 0] += 1
            passes.append(SectionPass(sectionID: sectionID, pass: passCounts[key]!, entries: entries))
        }
        /// Consecutive slides in the same section make one pass.
        func addRuns(_ indices: [Int]) {
            var run: [(Int, Int)] = []
            var runSection: String?
            for index in indices {
                let section = knownSection(slides[index])
                if !run.isEmpty, section != runSection { add(runSection, run); run = [] }
                runSection = section
                run.append((index, 1))
            }
            add(runSection, run)
        }
        guard let id = arrangementID, let arrangement = arrangements?.first(where: { $0.id == id }), !arrangement.sectionIDs.isEmpty else {
            addRuns(Array(slides.indices))
            return passes
        }
        var counts: [Int: Int] = [:]
        for section in arrangement.sectionIDs {
            var entries: [(Int, Int)] = []
            for index in slides.indices where slides[index].groupID == section {
                counts[index, default: 0] += 1
                entries.append((index, counts[index]!))
            }
            add(section, entries)
        }
        addRuns(slides.indices.filter { counts[$0] == nil && knownSection(slides[$0]) == nil })
        return passes
    }

    /// Slides in play order with the occurrence of each: the chosen arrangement, or the slides as written.
    var playOrder: [(slideIndex: Int, occurrence: Int)] { sectionPasses.flatMap(\.entries) }

    func section(of slide: StudioSlide) -> SongSection? { sections?.first { $0.id == slide.groupID } }

    /// The arrangement that plays, when one is chosen.
    var chosenArrangement: SongArrangement? { arrangements?.first { $0.id == arrangementID } }

    /// Where a slide sits in this presentation's play order. A slide played outside the arrangement (a section
    /// called on purpose) is placed by the slides as written.
    func position(of slideID: String, occurrence: Int?) -> SongPosition? {
        let passes = sectionPasses
        for (passIndex, pass) in passes.enumerated() {
            if let entry = pass.entries.firstIndex(where: { slides[$0.slideIndex].id == slideID && $0.occurrence == (occurrence ?? 1) }) {
                return SongPosition(item: self, passes: passes, passIndex: passIndex, entryIndex: entry)
            }
        }
        for (passIndex, pass) in passes.enumerated() {
            if let entry = pass.entries.firstIndex(where: { slides[$0.slideIndex].id == slideID }) {
                return SongPosition(item: self, passes: passes, passIndex: passIndex, entryIndex: entry)
            }
        }
        guard let index = slides.firstIndex(where: { $0.id == slideID }) else { return nil }
        let pass = SectionPass(sectionID: knownSection(slides[index]), pass: 1, entries: [(index, 1)])
        return SongPosition(item: self, passes: [pass], passIndex: 0, entryIndex: 0, outsidePlayOrder: true)
    }

    private func knownSection(_ slide: StudioSlide) -> String? {
        guard let id = slide.groupID, sections?.contains(where: { $0.id == id }) == true else { return nil }
        return id
    }
}

/// Where the live slide is in its presentation: the song section it belongs to, that section's place in the
/// arrangement, and the slide's place among all the slides that play.
struct SongPosition {
    let item: ServiceItem
    let passes: [SectionPass]
    let passIndex: Int
    let entryIndex: Int
    var outsidePlayOrder = false

    private var pass: SectionPass { passes[passIndex] }
    var slide: StudioSlide { item.slides[pass.entries[entryIndex].slideIndex] }

    /// The song section, such as Chorus.
    var section: SongSection? { pass.sectionID.flatMap { id in item.sections?.first { $0.id == id } } }
    /// The section after this pass, such as Verse 2 while the first chorus plays.
    var nextSection: SongSection? {
        guard passes.indices.contains(passIndex + 1) else { return nil }
        return passes[passIndex + 1].sectionID.flatMap { id in item.sections?.first { $0.id == id } }
    }
    /// The next pass's name, or the next slide's label when it belongs to no section.
    var nextSectionName: String? {
        guard passes.indices.contains(passIndex + 1) else { return nil }
        let next = passes[passIndex + 1]
        return nextSection?.name ?? next.entries.first.map { item.slides[$0.slideIndex].label }
    }
    /// Which pass through the section this is: 2 for the second chorus.
    var sectionPass: Int { pass.pass }
    /// This pass's place among the song's passes, counting from 1.
    var sectionNumber: Int { passIndex + 1 }
    var sectionCount: Int { passes.count }

    /// The slide's place among the slides that play, counting from 1, and how many play in all.
    var slideNumber: Int { passes.prefix(passIndex).reduce(0) { $0 + $1.entries.count } + entryIndex + 1 }
    var slideCount: Int { passes.reduce(0) { $0 + $1.entries.count } }
    var slidesRemaining: Int { max(0, slideCount - slideNumber) }

    var record: JSONRecord {
        var result: JSONRecord = ["item_id": item.id, "slide_id": slide.id, "slide_number": slideNumber, "slide_count": slideCount,
                                  "slides_remaining": slidesRemaining, "section_number": sectionNumber, "section_count": sectionCount,
                                  "section_pass": sectionPass, "outside_play_order": outsidePlayOrder]
        result["section_id"] = section?.id
        result["section"] = section?.name
        result["next_section"] = nextSectionName
        result["arrangement_id"] = item.chosenArrangement?.id
        result["arrangement"] = item.chosenArrangement?.name
        return result
    }
}

extension StudioSession {
    /// Where a display's live slide sits in its presentation, following the shared service position so a repeated
    /// chorus is placed in the right pass.
    func songPosition(of cue: LiveCue) -> SongPosition? {
        guard let item = service.items.first(where: { $0.id == cue.itemID }) else { return nil }
        let occurrence = servicePlayback?.slideID == cue.slide.id ? servicePlayback?.occurrence : nil
        return item.position(of: cue.slide.id, occurrence: occurrence)
    }
}
