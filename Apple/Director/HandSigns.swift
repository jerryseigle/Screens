import Foundation
import Vision

/// Watches one person through a camera or other video input for Director's hand signs. Pictures are read on this
/// computer and never saved or sent. It reads only while a song is up, and only one person: whoever
/// stands out most in the picture, or someone the operator clicked.
@MainActor
final class HandSigns: ObservableObject {
    static let shared = HandSigns()

    /// Where the watched person's shoulders are, from 0 to 1, for the mark on the picture. Nil while they can't be seen.
    @Published private(set) var seen: CGPoint?
    @Published private(set) var lastSign: (sign: HandSignReader.Sign, date: Date)?
    /// Settings › Director is showing the picture, so the person is found even with no song up.
    var isShown = false { didSet { if isShown != oldValue { schedule() } } }

    private weak var store: StudioStore?
    private var setup = DirectorSetup()
    private var reader = HandSignReader()
    private var timer: Timer?
    private var busy = false
    private var person: CGPoint?
    private var lastSeen = Date.distantPast
    private let queue = DispatchQueue(label: "screens.hand-signs", qos: .userInitiated)

    func register(in store: StudioStore) {
        self.store = store
        store.registerNativeTool(name: "get_hand_signs", description: "Read Director's hand signs: whether the person it watches can be seen, where they are in the picture, and the last sign made. set_director turns them on and chooses the video input. A circling hand repeats the section, and tapping the top of the head goes back to its first slide.",
                                 inputs: CommandField.structure([]),
                                 outputSchema: CommandField.structure([CommandField("watching", "boolean", "A camera is being watched now."), CommandField("sees_person", "boolean", "The person it watches can be seen."),
                                                                       CommandField("person_x", "number", "Across the picture, 0 to 1.", required: false), CommandField("person_y", "number", "Down the picture, 0 to 1.", required: false),
                                                                       CommandField("last_sign", "string", "circle or head_tap.", required: false)]), readOnly: true) { [self] _ in
            var result: JSONRecord = ["watching": timer != nil, "sees_person": seen != nil]
            result["person_x"] = seen.map { Double($0.x) }
            result["person_y"] = seen.map { Double($0.y) }
            result["last_sign"] = lastSign?.sign.rawValue
            return result
        }
    }

    func apply(_ next: DirectorSetup, in store: StudioStore?) {
        guard next != setup else { return }
        if next.handSignsInput != setup.handSignsInput || next.personX != setup.personX || next.personY != setup.personY {
            person = next.personX.flatMap { x in next.personY.map { CGPoint(x: x, y: $0) } }
            reader = HandSignReader()
            seen = nil
        }
        setup = next
        schedule()
    }

    private func schedule() {
        let input = store?.showSetup.director.handSignsInput ?? ""
        let wanted = !input.isEmpty && (setup.enabled && setup.handSigns || isShown && store?.showSetup.director.handSigns == true)
        guard wanted != (timer != nil) else { return }
        timer?.invalidate()
        timer = wanted ? Timer.scheduledTimer(withTimeInterval: 1.0 / 12, repeats: true) { [weak self] _ in Task { @MainActor in self?.look() } } : nil
        if !wanted { seen = nil }
    }

    private func look() {
        guard !busy, let store, isShown || Director.shared.isInSong,
              let input = store.showSetup.inputs.videoInputs.first(where: { $0.id == store.showSetup.director.handSignsInput }) else { return }
        let source = input.source
        guard let picture = source.kind == .camera ? VideoInputs.shared.frame(for: source.id) : LiveSources.shared.frame(for: source.fillID) else { return }
        // Out of sight for a moment is the same person. After that it looks for them again across the whole picture.
        if person != nil, Date().timeIntervalSince(lastSeen) > 2.5 { self.person = nil; reader = HandSignReader() }
        let chosen = store.showSetup.director.personX.flatMap { x in store.showSetup.director.personY.map { CGPoint(x: x, y: $0) } }
        let person = person
        busy = true
        queue.async { [weak self] in
            let pose = person.map { Self.pose(in: picture, near: $0) } ?? Self.anyone(in: picture, near: chosen)
            Task { @MainActor in
                guard let self else { return }
                self.busy = false
                self.take(pose, shape: Double(picture.width) / Double(max(1, picture.height)))
            }
        }
    }

    private func take(_ pose: HandSignReader.Pose?, shape: Double) {
        guard let pose else { if seen != nil { seen = nil }; return }
        let middle = CGPoint(x: pose.middle.x / shape, y: pose.middle.y)
        // Stay with the same person as they walk.
        person = middle
        lastSeen = Date()
        if seen.map({ hypot($0.x - middle.x, $0.y - middle.y) > 0.01 }) ?? true { seen = middle }
        guard let sign = reader.see(pose, at: Date().timeIntervalSinceReferenceDate) else { return }
        lastSign = (sign, Date())
        if setup.handSigns { Director.shared.signed(sign) }
    }

    /// The pose of whoever is nearest to where the watched person was. Only the picture around them is read, so someone
    /// small in a wide shot is seen as large as possible.
    private nonisolated static func pose(in picture: CGImage, near person: CGPoint) -> HandSignReader.Pose? {
        let shape = Double(picture.width) / Double(max(1, picture.height))
        let height = 0.8, width = min(1, height / shape * 1.2)
        let left = min(max(0, person.x - width / 2), 1 - width), top = min(max(0, person.y - height * 0.45), 1 - height)
        func away(_ pose: HandSignReader.Pose) -> Double { hypot(pose.middle.x - person.x * shape, pose.middle.y - person.y) }
        return poses(in: picture, CGRect(x: left, y: top, width: width, height: height)).min { away($0) < away($1) }.flatMap { away($0) < 0.3 ? $0 : nil }
    }

    /// Someone to watch: whoever is nearest to the place the operator clicked, or else the largest person, and of two
    /// about the same size the one nearer the middle.
    private nonisolated static func anyone(in picture: CGImage, near chosen: CGPoint?) -> HandSignReader.Pose? {
        let shape = Double(picture.width) / Double(max(1, picture.height)), found = poses(in: picture, CGRect(x: 0, y: 0, width: 1, height: 1))
        if let chosen { return found.min { hypot($0.middle.x - chosen.x * shape, $0.middle.y - chosen.y) < hypot($1.middle.x - chosen.x * shape, $1.middle.y - chosen.y) } }
        func size(_ pose: HandSignReader.Pose) -> Double {
            hypot(pose.leftShoulder.x - pose.rightShoulder.x, pose.leftShoulder.y - pose.rightShoulder.y) * (1 - 0.6 * abs(pose.middle.x / shape - 0.5))
        }
        return found.max { size($0) < size($1) }
    }

    /// Everyone in a part of the picture, given from its top left.
    private nonisolated static func poses(in picture: CGImage, _ area: CGRect) -> [HandSignReader.Pose] {
        let shape = Double(picture.width) / Double(max(1, picture.height)), left = area.minX, top = area.minY, width = area.width, height = area.height
        let request = VNDetectHumanBodyPoseRequest()
        // Vision counts up from the bottom.
        request.regionOfInterest = CGRect(x: left, y: 1 - top - height, width: width, height: height)
        try? VNImageRequestHandler(cgImage: picture, options: [:]).perform([request])
        return (request.results ?? []).compactMap { body -> HandSignReader.Pose? in
            guard let points = try? body.recognizedPoints(.all) else { return nil }
            func point(_ joint: VNHumanBodyPoseObservation.JointName) -> HandSignReader.Point? {
                guard let found = points[joint], found.confidence > 0.25 else { return nil }
                return .init(x: (left + found.location.x * width) * shape, y: 1 - (1 - top - height + found.location.y * height))
            }
            guard let leftShoulder = point(.leftShoulder), let rightShoulder = point(.rightShoulder), let head = point(.nose) ?? point(.leftEar) ?? point(.rightEar) ?? point(.neck) else { return nil }
            return .init(head: head, leftShoulder: leftShoulder, rightShoulder: rightShoulder, hands: [point(.leftWrist), point(.rightWrist)])
        }
    }
}
