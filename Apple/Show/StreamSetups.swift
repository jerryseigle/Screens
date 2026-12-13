import Foundation

/// What a service such as YouTube is told about a live stream before it starts.
struct StreamDetails: Codable, Equatable {
    enum Privacy: String, Codable, CaseIterable {
        case everyone = "public", unlisted, onlyYou = "private"
        var title: String {
            switch self {
            case .everyone: "Public"
            case .unlisted: "Unlisted"
            case .onlyYou: "Private"
            }
        }
        var detail: String {
            switch self {
            case .everyone: "Anyone can find it and watch."
            case .unlisted: "Anyone with the link can watch."
            case .onlyYou: "Only you can watch. Good for a test."
            }
        }
    }

    /// How far behind the room viewers are. A shorter wait is more likely to buffer.
    enum Latency: String, Codable, CaseIterable {
        case normal, low, ultraLow
        var title: String {
            switch self {
            case .normal: "Normal"
            case .low: "Low"
            case .ultraLow: "Ultra low"
            }
        }
    }

    /// YouTube's categories, with the numbers it knows them by.
    static let categories: [(id: String, title: String)] = [
        ("29", "Nonprofits & Activism"), ("22", "People & Blogs"), ("10", "Music"), ("27", "Education"), ("24", "Entertainment"),
        ("19", "Travel & Events"), ("25", "News & Politics"), ("17", "Sports"), ("26", "Howto & Style"), ("28", "Science & Technology"),
        ("1", "Film & Animation"), ("2", "Autos & Vehicles"), ("15", "Pets & Animals"), ("20", "Gaming"), ("23", "Comedy")
    ]
    static let titleLimit = 100
    static let descriptionLimit = 5000
    /// Typed in a title or description, this becomes the day of the stream.
    static let dateMark = "{date}"

    var title = "Sunday Service – {date}"
    var description = ""
    var privacy = Privacy.everyone
    var categoryID = "29"
    /// YouTube needs an answer from the person streaming, so nothing is chosen for them.
    var madeForKids: Bool?
    var latency = Latency.normal
    /// Viewers can pause and go back while it is live.
    var dvr = true

    init() {}

    private enum CodingKeys: String, CodingKey { case title, description, privacy, categoryID, madeForKids, latency, dvr }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let usual = StreamDetails()
        title = values.value(.title, usual.title)
        description = values.value(.description, "")
        privacy = values.value(.privacy, usual.privacy)
        categoryID = values.value(.categoryID, usual.categoryID)
        madeForKids = values.value(.madeForKids, nil)
        latency = values.value(.latency, usual.latency)
        dvr = values.value(.dvr, true)
    }

    /// The words viewers see on a given day.
    func filled(on date: Date = Date()) -> StreamDetails {
        let day = date.formatted(date: .long, time: .omitted)
        var next = self
        next.title = title.replacingOccurrences(of: Self.dateMark, with: day).trimmingCharacters(in: .whitespacesAndNewlines)
        next.description = description.replacingOccurrences(of: Self.dateMark, with: day).trimmingCharacters(in: .whitespacesAndNewlines)
        return next
    }

    /// Checks everything YouTube would refuse, before anything is made there.
    func ready(on date: Date = Date()) throws -> StreamDetails {
        let next = filled(on: date)
        guard !next.title.isEmpty else { throw StudioError("Give the stream a title.") }
        guard next.title.count <= Self.titleLimit else { throw StudioError("Shorten the title to \(Self.titleLimit) characters. It has \(next.title.count) with the date filled in.") }
        guard next.description.utf8.count <= Self.descriptionLimit else { throw StudioError("Shorten the description to \(Self.descriptionLimit) characters.") }
        guard !(next.title + next.description).contains(where: { $0 == "<" || $0 == ">" }) else { throw StudioError("YouTube doesn't allow < or > in a title or description.") }
        guard next.madeForKids != nil else { throw StudioError("Choose whether the stream is made for kids. YouTube asks for every video.") }
        return next
    }

    mutating func apply(_ args: CommandValues) throws {
        if let title = args.optionalString("title") { self.title = title }
        if let description = args.optionalString("description") { self.description = description }
        if let raw = args.optionalString("privacy"), let privacy = Privacy(rawValue: raw) { self.privacy = privacy }
        if let category = args.optionalString("category_id") {
            guard Self.categories.contains(where: { $0.id == category }) else { throw StudioError("Choose one of YouTube's categories.") }
            categoryID = category
        }
        if let kids = args.optionalFlag("made_for_kids") { madeForKids = kids }
        if let raw = args.optionalString("latency"), let latency = Latency(rawValue: raw) { self.latency = latency }
        if let dvr = args.optionalFlag("dvr") { self.dvr = dvr }
    }

    var record: JSONRecord {
        var record: JSONRecord = ["title": title, "title_today": filled().title, "description": description, "privacy": privacy.rawValue,
                                  "category_id": categoryID, "latency": latency.rawValue, "dvr": dvr]
        record["made_for_kids"] = madeForKids
        return record
    }

    static let fields = [
        CommandField("title", "string", "The title viewers see, up to 100 characters. {date} becomes the day of the stream.", required: false),
        CommandField("description", "string", "The description under the video. {date} works here too.", required: false),
        CommandField("privacy", "string", "Who can watch.", required: false, choices: Privacy.allCases.map(\.rawValue)),
        CommandField("category_id", "string", "YouTube's number for the category: " + categories.map { "\($0.id) \($0.title)" }.joined(separator: ", ") + ".", required: false, choices: categories.map(\.id)),
        CommandField("made_for_kids", "boolean", "Whether the stream is made for kids. YouTube asks this for every video, and turns off chat and comments when it is.", required: false),
        CommandField("latency", "string", "How far behind the room viewers are. Less delay is more likely to buffer.", required: false, choices: Latency.allCases.map(\.rawValue)),
        CommandField("dvr", "boolean", "Viewers can pause and go back while it is live.", required: false)
    ]
    static let schema = CommandField.structure(fields + [CommandField("title_today", "string", "The title as viewers would see it today.")])
}

/// Stream details a church uses again, such as Sunday Service or Wednesday Night.
struct StreamSetup: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var details: StreamDetails

    var record: JSONRecord { ["id": id, "name": name, "details": details.record] }
}

extension ShowCommands {
    static let streamSetupCommands: [CommandDefinition] = {
        let setupID = CommandField("setup_id", "string", "Saved stream setup from list_stream_setups.")
        return [
            CommandDefinition("list_stream_setups", "List the saved stream setups: the title, description, audience and other details YouTube is given, ready to use again.", [],
                              result: CommandField.structure([CommandField("setups", "array", "Saved setups.", items: CommandField.structure([
                                  CommandField("id", "string", "Setup ID."), CommandField("name", "string", "Its name."), CommandField("details", schema: StreamDetails.schema)
                              ]))]), readOnly: true) { state, _ in
                ["setups": state.session.showSetup.streamSetups.map(\.record)]
            },
            CommandDefinition("save_stream_setup", "Save stream details to use again, or change a saved setup. Fields left out of a new setup take Screens' usual choices.",
                              [CommandField("setup_id", "string", "Setup to change. Omit to save a new one.", required: false),
                               CommandField("name", "string", "Such as Sunday Service.", required: false)] + StreamDetails.fields,
                              result: CommandField.structure([setupID]), draftEdit: true) { state, args in
                var setups = state.session.showSetup.streamSetups
                let id = args.string("setup_id")
                let place = id.isEmpty ? nil : try setups.index(of: id, "Stream setup")
                var setup = place.map { setups[$0] } ?? StreamSetup(name: uniqueName("Stream setup", taken: setups.map(\.name)), details: StreamDetails())
                if let name = args.optionalString("name")?.trimmingCharacters(in: .whitespacesAndNewlines) {
                    try StudioValidation.name(name, "Setup name")
                    setup.name = name
                }
                try setup.details.apply(args)
                if let place { setups[place] = setup } else { setups.append(setup) }
                state.session.showSetup.streamSetups = setups
                return ["setup_id": setup.id]
            },
            CommandDefinition("delete_stream_setup", "Delete a saved stream setup. Streams already made with it stay as they are.", [setupID],
                              result: PresentationCommands.ack, draftEdit: true) { state, args in
                let index = try state.session.showSetup.streamSetups.index(of: args.string("setup_id"), "Stream setup")
                state.session.showSetup.streamSetups.remove(at: index)
                return ["ok": true]
            }
        ]
    }()
}
