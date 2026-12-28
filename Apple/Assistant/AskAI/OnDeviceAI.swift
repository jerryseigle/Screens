import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The model that comes with macOS, iPadOS and iOS. It needs no account and downloads nothing of ours, and it has room
/// for a short request rather than a long conversation.
@MainActor
enum OnDeviceAI {
    typealias Handle = @MainActor (AskAICall) async -> (text: String, ok: Bool)

    static var isReady: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26, iOS 26, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }

    /// Why it can't be used now, in words for the page.
    static var problem: String? {
        #if canImport(FoundationModels)
        if #available(macOS 26, iOS 26, *) {
            guard case .unavailable(let reason) = SystemLanguageModel.default.availability else { return nil }
            return switch reason {
            case .deviceNotEligible: "This \(SystemWords.device) can't run Apple Intelligence."
            case .appleIntelligenceNotEnabled: "Turn on Apple Intelligence in \(SystemWords.settingsApp) first."
            case .modelNotReady: "\(SystemWords.system) is still getting Apple Intelligence ready."
            @unknown default: "Apple Intelligence isn't available now."
            }
        }
        #endif
        return "This needs a newer version of \(SystemWords.system)."
    }

    static func answer(_ request: String, instructions: String, handle: @escaping Handle) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26, iOS 26, *) {
            if let problem { throw StudioError(problem) }
            let session = LanguageModelSession(tools: [DoInScreens(handle: handle), FindCommands(handle: handle)], instructions: instructions)
            do { return try await session.respond(to: request).content } catch let error as LanguageModelSession.GenerationError {
                if case .exceededContextWindowSize = error { throw StudioError("That is too much for this \(SystemWords.device)'s own AI. Ask for less at a time, or choose another AI in Settings › AI.") }
                throw StudioError("This \(SystemWords.device)'s own AI couldn't do that. Say it another way, or choose another AI in Settings › AI.")
            }
        }
        #endif
        throw StudioError(problem ?? "This \(SystemWords.device)'s own AI isn't available.")
    }
}

extension OnDeviceAI {
    /// Sessions that have already read their instructions, by those instructions.
    private static var waiting: [String: Any] = [:]

    #if canImport(FoundationModels)
    @available(macOS 26, iOS 26, *)
    private static func following(_ instructions: String, _ examples: [(said: String, answer: String)]) -> LanguageModelSession {
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        guard !examples.isEmpty else { return LanguageModelSession(model: model, instructions: instructions) }
        var entries: [Transcript.Entry] = [.instructions(.init(segments: [.text(.init(content: instructions))], toolDefinitions: []))]
        for example in examples {
            entries.append(.prompt(.init(segments: [.text(.init(content: example.said))])))
            entries.append(.response(.init(assetIDs: [], segments: [.text(.init(content: example.answer))])))
        }
        return LanguageModelSession(model: model, transcript: Transcript(entries: entries))
    }
    #endif

    /// A few words of plain text, for following a song and understanding talk. `examples` are questions it is shown as
    /// already answered, always the same ones with the same instructions.
    static func write(_ question: String, instructions: String, examples: [(said: String, answer: String)] = [], limit: Int) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26, iOS 26, *) {
            if let problem { throw StudioError(problem) }
            do {
                // Each question starts afresh. The next one is likely to have the same instructions, so it is read in ahead.
                let session = waiting.removeValue(forKey: instructions) as? LanguageModelSession ?? following(instructions, examples)
                defer {
                    if waiting.count > 6 { waiting = [:] }
                    let next = following(instructions, examples)
                    next.prewarm()
                    waiting[instructions] = next
                }
                return try await session.respond(to: question, options: GenerationOptions(sampling: .greedy, maximumResponseTokens: limit)).content
            } catch let error as LanguageModelSession.GenerationError {
                if case .guardrailViolation = error { return "" }
                if case .refusal = error { return "" }
                throw StudioError("This \(SystemWords.device)'s own AI couldn't keep up.")
            }
        }
        #endif
        throw StudioError(problem ?? "This \(SystemWords.device)'s own AI isn't available.")
    }

    /// What a leader said in the middle of a song: its kind and the part named, from the parts this song has.
    static func songCall(_ question: String, parts: [String], instructions: String) async throws -> (kind: String, part: String) {
        #if canImport(FoundationModels)
        if #available(macOS 26, iOS 26, *) {
            if let problem { throw StudioError(problem) }
            do {
                let kind = DynamicGenerationSchema(name: "Kind", anyOf: DirectorMind.songKinds), part = DynamicGenerationSchema(name: "Part", anyOf: parts)
                let call = DynamicGenerationSchema(name: "Call", properties: [.init(name: "kind", description: "What the words are.", schema: kind), .init(name: "part", description: "The part named, or none.", schema: part)])
                let schema = try GenerationSchema(root: call, dependencies: [])
                let answer = try await LanguageModelSession(instructions: instructions).respond(to: question, schema: schema, options: GenerationOptions(sampling: .greedy)).content
                return (try answer.value(String.self, forProperty: "kind"), try answer.value(String.self, forProperty: "part"))
            } catch let error as LanguageModelSession.GenerationError {
                if case .guardrailViolation = error { return ("", "none") }
                if case .refusal = error { return ("", "none") }
                throw StudioError("This \(SystemWords.device)'s own AI couldn't read that.")
            }
        }
        #endif
        throw StudioError(problem ?? "This \(SystemWords.device)'s own AI isn't available.")
    }
}

#if canImport(FoundationModels)
@available(macOS 26, iOS 26, *)
private struct DoInScreens: Tool {
    let name = "do_in_screens"
    let description = "Run one Screens command and read its result."
    let handle: OnDeviceAI.Handle

    @Generable struct Arguments {
        @Guide(description: "The command's name.") var command: String
        @Guide(description: "Its inputs as a JSON object. Use {} for none.") var input_json: String
    }

    func call(arguments: Arguments) async throws -> String {
        await handle(AskAICall(id: "", name: name, input: ["steps": [["command": arguments.command, "input_json": arguments.input_json] as JSONRecord]])).text
    }
}

@available(macOS 26, iOS 26, *)
private struct FindCommands: Tool {
    let name = "find_commands"
    let description = "Look up Screens commands by what they do."
    let handle: OnDeviceAI.Handle

    @Generable struct Arguments {
        @Guide(description: "What you want to do, in a few words.") var query: String
    }

    func call(arguments: Arguments) async throws -> String {
        String(await handle(AskAICall(id: "", name: name, input: ["query": arguments.query])).text.prefix(2_500))
    }
}
#endif
