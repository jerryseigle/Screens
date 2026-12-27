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
    private static func following(_ instructions: String) -> LanguageModelSession {
        LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations), instructions: instructions)
    }
    #endif

    /// A few words of plain text, for following a song. The words are the church's own slides, so it only works with text
    /// it was given.
    static func write(_ question: String, instructions: String, limit: Int) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26, iOS 26, *) {
            if let problem { throw StudioError(problem) }
            do {
                // Each question starts afresh. The next one is likely to have the same instructions, so it is read in ahead.
                let session = waiting.removeValue(forKey: instructions) as? LanguageModelSession ?? following(instructions)
                defer {
                    if waiting.count > 3 { waiting = [:] }
                    let next = following(instructions)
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

    /// One pick for Director from a list, made without commands, so it comes back as soon as it can.
    static func choose(_ said: String, from labels: [String], instructions: String) async throws -> (pick: String, reference: String, sure: Bool) {
        #if canImport(FoundationModels)
        if #available(macOS 26, iOS 26, *) {
            if let problem { throw StudioError(problem) }
            do {
                let pick = DynamicGenerationSchema(name: "Pick", anyOf: labels)
                let answer = DynamicGenerationSchema(name: "Answer", properties: [
                    .init(name: "pick", description: "What goes on the screen now.", schema: pick),
                    .init(name: "reference", description: "The Bible book, chapter and verses, as Romans 8:28-30. Empty unless a Bible pick.", schema: .init(type: String.self)),
                    .init(name: "sure", description: "They clearly want it now.", schema: .init(type: Bool.self))
                ])
                let schema = try GenerationSchema(root: answer, dependencies: [])
                let content = try await LanguageModelSession(instructions: instructions).respond(to: "\"\(said)\"", schema: schema, options: GenerationOptions(sampling: .greedy)).content
                return (try content.value(String.self, forProperty: "pick"), try content.value(String.self, forProperty: "reference"), try content.value(Bool.self, forProperty: "sure"))
            } catch let error as LanguageModelSession.GenerationError {
                // It declines some talk outright. There is nothing to show for it.
                if case .guardrailViolation = error { return ("", "", false) }
                if case .refusal = error { return ("", "", false) }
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
