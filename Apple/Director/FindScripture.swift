import Foundation

/// Find Scripture: a helper for a volunteer who missed a reference, or doesn't know one. It listens, finds the passage
/// and opens it on the Bible page, ready for the volunteer to show. It works with the rest of Director turned off.
struct ScriptureFinding: Equatable {
    struct Choice: Equatable, Identifiable {
        let reference: String
        /// Why it is offered, such as "Cain and Abel's offerings".
        let why: String
        var id: String { reference }
    }
    let began: Date
    var listens = true
    /// Where it has got to, following the reader until the passage is shown.
    var found: String?
    var why = ""
    var choices: [Choice] = []

    var record: JSONRecord {
        var result: JSONRecord = ["listening": listens, "choices": choices.map { ["reference": $0.reference, "why": $0.why] }, "why": why]
        result["found"] = found
        return result
    }
}

extension Director {
    func registerFinding(in store: StudioStore, state: JSONRecord) {
        store.registerNativeTool(name: "find_scripture", description: "Find the passage being talked about or read, as the Find Scripture button on the Bible page does: a reference said in the last minute, a verse from its words in any Bible on this computer, or the likeliest few. It opens the passage on the Bible page ready to show and changes no display. start listens until it has an answer, stop ends it, and choose opens one of the choices from get_director.",
                                 inputs: CommandField.structure([CommandField("action", "string", "Defaults to start, or stop while it listens.", required: false, choices: ["start", "stop", "choose"]),
                                                                 CommandField("reference", "string", "The choice to open, with choose.", required: false)]), outputSchema: state) { [self] args in
            switch args["action"] as? String ?? (finding?.listens == true ? "stop" : "start") {
            case "stop": stopFinding()
            case "choose":
                guard let reference = args["reference"] as? String else { throw StudioError("Say which passage to open.") }
                try open(reference, why: finding?.choices.first { $0.reference == reference }?.why ?? "chosen", keepListening: false)
            default: try startFinding()
            }
            return record
        }
    }

    private func startFinding() throws {
        guard let store else { return }
        guard !knownBooks().isEmpty else { throw StudioError("Download a Bible from the Bible menu first.") }
        finding = ScriptureFinding(began: Date())
        try store.perform("open_workspace_view", ["view": "bible"])
        prepareVerses()
        apply()
        // What was already said comes first, so a missed reference needs no waiting.
        for transcript in transcripts.values { look(in: transcript) }
        let began = finding?.began
        Task { [weak self] in
            // Nobody has to remember to turn it off.
            try? await Task.sleep(for: .seconds(120))
            if let self, self.finding?.began == began { self.stopFinding() }
        }
    }

    func stopFinding() {
        guard finding != nil else { return }
        finding?.listens = false
        if finding?.choices.isEmpty == true { finding = nil }
        apply()
    }

    /// Looks for a passage in what has been heard, the surest way first.
    func look(in transcript: HeardTranscript) {
        guard let finding, finding.listens, let store else { return }
        // Once it is on the screens the volunteer has it, and Director carries on if it is on.
        if finding.found != nil, ThisMac.$only.withValue(true, operation: { ScriptureBrowser.shared.liveSlideID(in: store) }) != nil { return stopFinding() }
        let words = transcript.words.map(\.text)
        if let reference = SpokenReference.all(in: words, books: knownBooks()).last, reference.text != finding.found,
           // More of it may be coming, such as the verse after the chapter.
           finding.found == nil || transcript.words.last.map({ $0.at > finding.began }) == true, finding.why != "being read" {
            try? open(reference.text, why: "the reference was said", keepListening: true)
        }
        guard let verses else { return }
        let near = finding.found.flatMap { SpokenReference.all(in: HeardWords.split($0), books: knownBooks()).first }.map { (code: $0.book.code, chapter: $0.chapter) }
        // The newest words first, then further back, for a verse that was read before the button was pressed.
        var pieces = [Array(words.suffix(14))]
        if finding.found == nil { pieces += stride(from: words.count - 22, through: 0, by: -10).map { Array(words[$0..<min(words.count, $0 + 14)]) } }
        Task { [weak self] in
            let (best, others) = await Task.detached(priority: .userInitiated) { () -> (VerseFinder.Found?, [VerseFinder.Found]) in
                var others: [VerseFinder.Found] = []
                for piece in pieces {
                    let found = verses.find(piece, near: near, limit: 3)
                    if let top = found.first, top.evidence > (near?.code == top.code && near?.chapter == top.chapter ? 5 : 6.5), top.lead > 1.2 { return (top, found) }
                    others += found.filter { $0.evidence > 4.2 }
                }
                return (nil, others.sorted { $0.evidence > $1.evidence })
            }.value
            self?.looked(best, others, words: words)
        }
    }

    private func looked(_ best: VerseFinder.Found?, _ others: [VerseFinder.Found], words: [String]) {
        guard let now = finding, now.listens else { return }
        if let best, let text = name(best) {
            if text != now.found { try? open(text, why: "being read", keepListening: true) }
            return
        }
        guard now.found == nil else { return }
        // Only guesses, so they are a list to choose from.
        var choices = ScriptureTopics.find(in: words).map { ScriptureFinding.Choice(reference: $0.reference, why: $0.about) }
        for found in others.prefix(3) { if let text = name(found), !choices.contains(where: { $0.reference == text }) { choices.append(.init(reference: text, why: "Some of its words were said")) } }
        choices = Array(choices.prefix(5))
        if choices != now.choices { finding?.choices = choices }
    }

    private func name(_ found: VerseFinder.Found) -> String? {
        guard let book = knownBooks().first(where: { $0.code == found.code }), book.verses.indices.contains(found.chapter - 1), found.verse <= book.verses[found.chapter - 1] else { return nil }
        return SpokenReference(book: book, chapter: found.chapter, verse: found.verse, words: 0..<0).text
    }

    /// Opens a passage on the Bible page, ready to show.
    private func open(_ reference: String, why: String, keepListening: Bool) throws {
        guard let store else { return }
        try store.perform("set_scripture_browser", ["action": "preview", "reference": reference])
        if finding == nil { finding = ScriptureFinding(began: Date()) }
        finding?.found = reference
        finding?.why = why
        finding?.choices = []
        if !keepListening { finding = nil; apply() }
    }
}
