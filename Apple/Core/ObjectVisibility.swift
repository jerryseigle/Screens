import Foundation

/// Show an object only when conditions are met, like ProPresenter's Visibility section. The editor always shows the
/// object so it can be edited; displays, previews and the broadcast check the conditions each time they draw.
struct ObjectVisibility: Codable, Equatable {
    enum Match: String, Codable, CaseIterable { case all, any }
    var match = Match.all
    var conditions: [VisibilityCondition]

    static let maximumConditions = 10

    var record: JSONRecord { ["match": match.rawValue, "conditions": conditions.map(\.record)] }

    static let schema: JSONRecord = {
        var schema = CommandField.structure([
            CommandField("match", "string", "Show the object when all of the conditions are met, or when any of them is.", required: false, choices: Match.allCases.map(\.rawValue)),
            CommandField("conditions", "array", "Up to \(maximumConditions) conditions. An empty list removes the rule so the object always shows.", items: VisibilityCondition.schema)
        ])
        schema["description"] = "Show the object only when conditions are met, like ProPresenter's Visibility. Displays, previews and the broadcast check them; the editor always shows the object. Send an empty conditions list to remove the rule."
        return schema
    }()

    /// Reads a rule from a command. An empty list of conditions removes the rule.
    static func parse(_ value: Any?) throws -> ObjectVisibility? {
        guard let record = value as? [String: Any] else { throw StudioError("Give visibility as an object with match and conditions.") }
        let match = try (record["match"] as? String).map { raw -> Match in
            guard let match = Match(rawValue: raw) else { throw StudioError("Choose all or any for visibility match.") }
            return match
        } ?? .all
        let conditions = try (record["conditions"] as? [[String: Any]] ?? []).map(VisibilityCondition.parse)
        guard conditions.count <= maximumConditions else { throw StudioError("An object can have at most \(maximumConditions) visibility conditions.") }
        return conditions.isEmpty ? nil : ObjectVisibility(match: match, conditions: conditions)
    }

    func validate() throws {
        guard !conditions.isEmpty, conditions.count <= Self.maximumConditions else { throw StudioError("Give an object 1 to \(Self.maximumConditions) visibility conditions.") }
        try conditions.forEach { try $0.validate() }
    }

    /// Whether the object shows on this slide with these facts about the display drawing it.
    func allows(on slide: StudioSlide, facts: VisibilityFacts) -> Bool {
        let results = conditions.map { $0.isMet(on: slide, facts: facts) }
        return match == .all ? !results.contains(false) : results.contains(true)
    }
}

struct VisibilityCondition: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        /// Another object on the slide has text or is empty, like ProPresenter's Slide Object condition.
        case objectText = "object_text"
        /// Streaming or recording is running, like its Capture Session condition.
        case broadcast
        /// The display is playing media.
        case media
        /// A camera or capture device is connected, like its Video Input condition.
        case videoInput = "video_input"
        /// The object is on one of the chosen displays.
        case display

        var states: [String] {
            switch self {
            case .objectText: ["has_text", "no_text"]
            case .broadcast: ["active", "inactive"]
            case .media: ["playing", "stopped"]
            case .videoInput: ["connected", "disconnected"]
            case .display: ["is", "is_not"]
            }
        }
    }

    var kind: Kind
    var state: String
    var objectID: String?
    var inputID: String?
    var outputIDs: [String]?

    enum CodingKeys: String, CodingKey {
        case kind = "type", state
        case objectID = "object_id", inputID = "input_id", outputIDs = "output_ids"
    }

    var record: JSONRecord {
        var result: JSONRecord = ["type": kind.rawValue, "state": state]
        result["object_id"] = objectID
        result["input_id"] = inputID
        result["output_ids"] = outputIDs
        return result
    }

    static let schema = CommandField.structure([
        CommandField("type", "string", "object_text: another object on the slide has text. broadcast: streaming or recording. media: the display is playing media. video_input: a camera or capture device is connected. display: the display drawing the slide.",
                     choices: Kind.allCases.map(\.rawValue)),
        CommandField("state", "string", "object_text: has_text or no_text. broadcast: active or inactive. media: playing or stopped. video_input: connected or disconnected. display: is or is_not.",
                     choices: Array(Set(Kind.allCases.flatMap(\.states))).sorted()),
        CommandField("object_id", "string", "For object_text: the object on the same slide or layout whose text is checked.", required: false),
        CommandField("input_id", "string", "For video_input: an input ID from list_video_inputs. Empty or omitted means any camera.", required: false),
        CommandField("output_ids", "array", "For display: display IDs from list_outputs.", required: false, items: ["type": "string"])
    ])

    static func parse(_ record: [String: Any]) throws -> VisibilityCondition {
        guard let kind = Kind(rawValue: record["type"] as? String ?? "") else { throw StudioError("Choose a visibility condition type.") }
        let condition = VisibilityCondition(kind: kind, state: record["state"] as? String ?? "",
                                            objectID: record["object_id"] as? String, inputID: record["input_id"] as? String,
                                            outputIDs: record["output_ids"] as? [String])
        try condition.validate()
        return condition
    }

    func validate() throws {
        guard kind.states.contains(state) else {
            throw StudioError("A \(kind.rawValue) condition's state must be " + kind.states.joined(separator: " or ") + ".")
        }
        if kind == .objectText, objectID?.isEmpty != false { throw StudioError("Choose the object whose text an object_text condition checks.") }
        if kind == .display, outputIDs?.isEmpty != false { throw StudioError("Choose at least one display for a display condition.") }
    }

    func isMet(on slide: StudioSlide, facts: VisibilityFacts) -> Bool {
        switch kind {
        case .objectText:
            let words = slide.objects.first { $0.id == objectID }?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (state == "has_text") == !words.isEmpty
        case .broadcast:
            return (state == "active") == facts.broadcasting
        case .media:
            return (state == "playing") == facts.mediaPlaying
        case .videoInput:
            return (state == "connected") == facts.inputConnected(inputID)
        case .display:
            let here = facts.outputID.map { outputIDs?.contains($0) == true } ?? false
            return (state == "is") == here
        }
    }
}

/// What a display knows when it draws a slide, for checking visibility conditions.
struct VisibilityFacts {
    var outputID: String?
    var broadcasting = false
    var mediaPlaying = false
    var inputConnected: (String?) -> Bool = { _ in false }
}

extension SlideObject {
    func passesVisibility(on slide: StudioSlide, facts: VisibilityFacts?) -> Bool {
        guard hidden != true else { return false }
        guard let visibility, let facts else { return true }
        return visibility.allows(on: slide, facts: facts)
    }
}
