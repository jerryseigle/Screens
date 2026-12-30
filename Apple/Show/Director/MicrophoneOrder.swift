import Foundation

/// What a microphone Director hears is for. Each channel followed has one, chosen beside it on Settings › Director.
/// The control room's is only a name for now: nothing listens to it (Jerry, December 2026). It will be run by the
/// computer's own AI with commands of its own, which are still to be described, so nothing here may give it a meaning.
enum MicrophoneRole: String, Codable, CaseIterable, Identifiable {
    case lead, background, control

    var id: String { rawValue }
    var title: String {
        switch self {
        case .lead: "Leading"
        case .background: "Background singers / Choir"
        case .control: "Control room"
        }
    }
}

/// Whose microphone Director follows, decided by Jerry (December 2026). The background singers come first, because the
/// congregation sings their part. Then the leading microphones. docs/director-how-it-works.md says why.
///
/// It goes by how loud each kind of microphone is and by the words heard on it, so it is plain code with nothing to set.
struct MicrophoneOrder {
    enum Verdict { case follow, ignore }

    private struct Talk {
        var floor: Float = -60, average: Float = -90
        /// Seconds of voice, which run down while it is quiet.
        var run = 0.0
        var isTalking = false
        var lastLoud = Date.distantPast, lastWords = Date.distantPast
        /// It was loud and no words came, so it isn't someone talking or singing words. It gets another turn after this.
        var passedOverUntil = Date.distantPast
    }

    /// The kinds of microphone there are.
    var hears: Set<MicrophoneRole> = [.lead]
    private var talk: [MicrophoneRole: Talk] = [:]
    private var turnOf: MicrophoneRole?
    private var turnBegan = Date.distantPast

    // MARK: How loud

    /// Below this nobody is talking into the microphone.
    private static let quietest: Float = -45
    private static let aboveNoise: Float = 12
    /// A voice this much quieter than the leader's, in the background singers' microphones, is the leader heard across the stage.
    private static let bleed: Float = 18

    /// The peak of a moment of sound, in decibels below full scale.
    mutating func level(_ role: MicrophoneRole, _ decibels: Float, seconds: Double, at now: Date) {
        var one = talk[role] ?? Talk()
        if one.isTalking, now.timeIntervalSince(one.lastLoud) > 1.2 { one.isTalking = false; one.run = 0 }
        // The noise of the room is the quietest it gets, and creeps up slowly so a noisier room is learned.
        one.floor = decibels < one.floor ? max(-90, decibels) : min(-42, one.floor + Float(seconds))
        if decibels >= max(Self.quietest, one.floor + Self.aboveNoise) {
            // How loud the voice is, and not the breaths in it, or a choir taking a breath would look like the leader's bleed.
            if one.run == 0, !one.isTalking { one.average = decibels } else { one.average += (decibels - one.average) * Float(min(1, seconds / 0.5)) }
            one.run = min(1, one.run + seconds)
            one.lastLoud = now
        } else { one.run = max(0, one.run - seconds / 2) }
        // A knock is over sooner than this, and a word isn't.
        if !one.isTalking, one.run >= 0.2 { one.isTalking = true }
        talk[role] = one
    }

    /// The background singers' microphones only pick up the leader.
    private var isBleed: Bool {
        guard let lead = talk[.lead], lead.isTalking, let background = talk[.background] else { return false }
        return background.average < lead.average - (turnOf == .background ? Self.bleed + 6 : Self.bleed)
    }

    // MARK: One feed

    /// Whose sound goes to an engine that is given only one microphone's worth, which is one paid for by the minute.
    mutating func turn(at now: Date) -> MicrophoneRole {
        let next = whose(at: now)
        if next != turnOf { turnOf = next; turnBegan = now }
        // Humming or a click track has no words in it, so it gives way to a leader who may have some.
        if next == .background, hears.contains(.lead), talk[.lead]?.isTalking == true,
           now.timeIntervalSince(max(turnBegan, talk[next]?.lastWords ?? .distantPast)) > 5 {
            talk[next, default: Talk()].passedOverUntil = now.addingTimeInterval(10)
        }
        return next
    }

    private func whose(at now: Date) -> MicrophoneRole {
        guard hears.contains(.background) else { return .lead }
        guard hears.contains(.lead) else { return .background }
        return talk[.background].map { $0.isTalking && $0.passedOverUntil < now } ?? false && !isBleed ? .background : .lead
    }

    // MARK: Words

    /// Words were heard on a microphone of this kind.
    mutating func words(_ fresh: Int, from role: MicrophoneRole, at now: Date) -> Verdict {
        if fresh > 0 { talk[role, default: Talk()].lastWords = now }
        let singing = talk[.background].map { now.timeIntervalSince($0.lastWords) < 3 } ?? false
        let backgroundLeads = hears.contains(.background) && singing && !isBleed
        return !hears.contains(.lead) || (role == .background) == backgroundLeads ? .follow : .ignore
    }
}
