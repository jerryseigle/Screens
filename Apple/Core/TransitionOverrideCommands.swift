import Foundation

private enum TransitionTarget {
    case presentation(Int)
    case slide(item: Int, slide: Int)
    case asset(Int)

    init(_ args: CommandValues, in session: StudioSession, channel: TransitionChannel) throws {
        let id = args.string("target_id")
        switch args.string("scope") {
        case "presentation":
            self = .presentation(try session.itemIndex(id))
        case "slide":
            let position = try session.slideLocation(id)
            self = .slide(item: position.item, slide: position.slide)
        case "asset":
            guard channel == .media else { throw StudioError("A library asset accepts a Media transition.") }
            guard let index = session.service.media.firstIndex(where: { $0.id == id }) else {
                throw StudioError("Media asset not found: \(id).")
            }
            self = .asset(index)
        default: throw StudioError("Choose a presentation, slide, or library asset.")
        }
    }

    func record(for channel: TransitionChannel, in service: ServicePlan) -> JSONRecord {
        let selected: TransitionSpec?
        var inherited: TransitionSpec?
        switch self {
        case let .presentation(i): selected = service.items[i].transitionOverrides?[channel]
        case let .asset(i): selected = service.media[i].transition
        case let .slide(i, j):
            let item = service.items[i]
            let slide = item.slides[j]
            selected = slide.transitionOverrides?[channel]
            let asset = service.media.first { $0.id == slide.backgroundMediaID }
            inherited = slide.inheritedTransition(for: channel, in: item, asset: asset)
        }
        var result: JSONRecord = ["inherits": selected == nil]
        result["override"] = selected?.record
        result["inherited"] = inherited?.record
        return result
    }

    func set(_ spec: TransitionSpec?, for channel: TransitionChannel, in service: inout ServicePlan) {
        func replacing(_ previous: CueTransitionOverrides?) -> CueTransitionOverrides? {
            var overrides = previous ?? CueTransitionOverrides()
            overrides[channel] = spec
            return overrides.nonempty
        }
        switch self {
        case let .presentation(i):
            service.items[i].transitionOverrides = replacing(service.items[i].transitionOverrides)
        case let .slide(i, j):
            service.items[i].slides[j].transitionOverrides = replacing(service.items[i].slides[j].transitionOverrides)
        case let .asset(i): service.media[i].transition = spec
        }
    }
}

extension PresentationCommands {
    static let transitionSpecFields = [
        CommandField("kind", "string", "Transition effect.", choices: CueTransition.allCases.map(\.rawValue)),
        CommandField("duration", "number", "Duration in seconds. Cut is instantaneous.",
                     min: TransitionSpec.durations.lowerBound, max: TransitionSpec.durations.upperBound),
        CommandField("direction", "string", "Origin for a directional effect. Omit for that effect’s default.", required: false,
                     choices: TransitionDirection.allCases.map(\.rawValue))
    ]
    static let transitionSpecSchema = CommandField.structure(transitionSpecFields)
    static let transitionOverridesField = CommandField("transitionOverrides", schema: CommandField.structure([
        CommandField("slide", schema: transitionSpecSchema, required: false),
        CommandField("media", schema: transitionSpecSchema, required: false)
    ]), required: false)

    private static let transitionTargetFields = [
        CommandField("scope", "string", "Where to store this choice.", choices: ["presentation", "slide", "asset"]),
        CommandField("target_id", "string", "Stable presentation, slide, or imported media asset ID."),
        CommandField("channel", "string", "Choose slide or media. Assets accept media only.", choices: TransitionChannel.allCases.map(\.rawValue))
    ]
    private static let overrideResult = CommandField.structure([
        CommandField("inherits", "boolean", "True if there is no explicit choice at this target."),
        CommandField("override", schema: transitionSpecSchema, required: false),
        CommandField("inherited", schema: transitionSpecSchema.merging(["description": "Choice from the enclosing presentation or assigned asset. If omitted, use the channel default from list_transitions."]) { _, new in new }, required: false)
    ])
    static let transitionOverrideCommands = [
        CommandDefinition("get_transition_override", "Read the local and inherited transition for a presentation, slide, or media asset. Slide Media inherits the assigned asset, then presentation, then app default.",
                          transitionTargetFields, result: overrideResult, readOnly: true) { state, args in
            let channel = try transitionChannel(args)
            let target = try TransitionTarget(args, in: state.session, channel: channel)
            return target.record(for: channel, in: state.session.service)
        },
        CommandDefinition("set_transition_override", "Choose a transition for future takes, without changing live displays. Supply kind and duration for an override, or inherit:true to remove it. Slide and Media are independent.",
                          transitionTargetFields + transitionSpecFields.map { CommandField($0.name, schema: $0.schema, required: false) } + [
                            CommandField("inherit", "boolean", "Use the enclosing setting. Provide no kind or duration when true.", required: false)
                          ], result: overrideResult, draftEdit: true) { state, args in
            let channel = try transitionChannel(args)
            let target = try TransitionTarget(args, in: state.session, channel: channel)
            let spec: TransitionSpec?
            if args.flag("inherit") {
                guard args.raw["kind"] == nil, args.raw["duration"] == nil, args.raw["direction"] == nil else {
                    throw StudioError("Choose Inherit on its own, or an effect and duration.")
                }
                spec = nil
            } else {
                spec = try transitionSpec(args.raw)
            }
            target.set(spec, for: channel, in: &state.session.service)
            return target.record(for: channel, in: state.session.service)
        }
    ]

    static func transitionSpec(_ args: JSONRecord) throws -> TransitionSpec {
        guard let kind = args["kind"] as? String, let effect = CueTransition(rawValue: kind), let duration = args["duration"] as? NSNumber else {
            throw StudioError("Supply both a transition effect and its duration.")
        }
        let direction = (args["direction"] as? String).flatMap(TransitionDirection.init(rawValue:))
        let spec = TransitionSpec(kind: effect, duration: duration.doubleValue, direction: direction)
        try spec.validate()
        return spec
    }

    private static func transitionChannel(_ args: CommandValues) throws -> TransitionChannel {
        guard let channel = TransitionChannel(rawValue: args.string("channel")) else {
            throw StudioError("Choose the Slide or Media channel.")
        }
        return channel
    }
}
