import Foundation

/// An AI that can answer Ask AI. The chatbot connections (local and through Screens Cloud) are separate and need none of these.
enum AskAIService: String, CaseIterable, Identifiable {
    case chatgpt, onDevice = "on_device", anthropic, openai, gemini, grok, local
    /// The AI that comes with Premium for Director (DirectorPremium). It is never a choice of its own: the switch chooses it.
    case premium
    /// The ones a person can choose.
    static let allCases: [AskAIService] = [.chatgpt, .onDevice, .anthropic, .openai, .gemini, .grok, .local]
    var id: Self { self }

    var title: String {
        switch self {
        case .chatgpt: "ChatGPT plan"
        case .onDevice: "Apple Intelligence"
        case .anthropic: "Anthropic Claude"
        case .openai: "OpenAI"
        case .gemini: "Google Gemini"
        case .grok: "xAI Grok"
        case .local: "Model on this network"
        case .premium: "Premium"
        }
    }

    var detail: String {
        switch self {
        case .chatgpt: "Sign in with ChatGPT and use the plan you already pay for. No key."
        case .onDevice: "This \(SystemWords.device)'s own AI. No account, no key and nothing leaves this \(SystemWords.device). Best for short requests."
        case .anthropic, .openai, .gemini, .grok: "Uses your own API key, which the service bills."
        case .premium: "Comes with Premium for Director. No key and nothing to set up."
        case .local: "An AI app such as Ollama or LM Studio, on this computer or another one here."
        }
    }

    var takesKey: Bool { ![.chatgpt, .onDevice, .premium].contains(self) }
    var keyPage: URL? {
        switch self {
        case .anthropic: URL(string: "https://platform.claude.com/settings/keys")
        case .openai: URL(string: "https://platform.openai.com/api-keys")
        case .gemini: URL(string: "https://aistudio.google.com/apikey")
        case .grok: URL(string: "https://console.x.ai")
        default: nil
        }
    }

    private var keyName: String { "ask-ai-key-" + rawValue }
    /// Its key, or the one already saved for making images with the same service.
    var key: String? {
        guard takesKey else { return nil }
        return Keychain.get(keyName) ?? Graphics.Provider(rawValue: rawValue).flatMap { Keychain.get($0.keyName) }
    }
    /// The key was saved for Ask AI and Director, rather than found in Pictures.
    var hasOwnKey: Bool { takesKey && Keychain.has(keyName) }
    func save(key: String) { Keychain.set(keyName, key.trimmingCharacters(in: .whitespacesAndNewlines)) }

    /// Whether it can take a whole service at once. The computer's own can't, and what a church runs on its own network is
    /// usually small too, so those are asked in small steps.
    var readsWholeService: Bool { self != .onDevice && self != .local }

    /// The model that answers soonest, for Director, which can't wait. The service's usual one when it has none.
    func quick(among models: [AskAIModel]) -> String? {
        let names = models.map(\.id).filter { id in !["image", "video", "tts", "live", "audio"].contains { id.contains($0) } }
        let quick: String? = switch self {
        case .anthropic: "claude-haiku-5-5"
        // As often right as the newer one with Director's questions (December 2026), a third sooner, and seldom late.
        case .openai, .chatgpt: names.first { $0 == "gpt-5.6-luna" } ?? names.first { $0.contains("luna") } ?? names.first { $0.contains("mini") }
        case .gemini: names.filter { $0.contains("flash-lite") }.sorted().last
        case .grok: names.filter { $0.contains("fast") || $0.contains("mini") }.sorted().last
        case .local, .onDevice, .premium: nil
        }
        return quick ?? usual(among: models)
    }

    /// Which model answers when the operator hasn't chosen one, from the ones the service lists.
    func usual(among models: [AskAIModel]) -> String? {
        switch self {
        case .anthropic: "claude-opus-5-6"
        case .openai: models.first { $0.id == "gpt-6.2-sol" }?.id ?? "gpt-6.2-sol"
        case .gemini: models.map(\.id).filter { id in id.contains("flash") && !["lite", "image", "tts", "live", "audio"].contains { id.contains($0) } }.sorted().last
        case .grok: models.map(\.id).filter { !$0.contains("image") && !$0.contains("video") }.sorted().last
        case .chatgpt, .local: models.first?.id
        case .onDevice, .premium: nil
        }
    }
}

struct AskAIModel: Equatable, Identifiable {
    let id: String
    let title: String
}

/// One thing the model asked Screens to do.
struct AskAICall {
    let id: String
    let name: String
    let input: JSONRecord
}

/// What a model answered. `raw` goes back to it word for word with the next request.
struct AskAIReply {
    var text = ""
    var calls: [AskAICall] = []
    var raw: [JSONRecord] = []
}

/// Speaks a service's own form of request. The conversation is kept in that form, only ever added to.
struct AskAIConnection {
    let service: AskAIService
    let model: String
    let address: String
    /// The key, or the signed-in person's pass.
    let pass: String?
    /// For Director, which needs a few words at once: the model doesn't think first, and what it is told is kept by the
    /// service between questions, so a whole service isn't read again each time.
    var isQuick = false

    /// Models that turned down answering with no thinking at all, which a ChatGPT plan may do where an API key doesn't.
    @MainActor private static var mustThink: Set<String> = []

    private var speaksResponses: Bool { service == .chatgpt || service == .openai }

    static func base(_ service: AskAIService, address: String) -> String {
        switch service {
        case .anthropic: "https://api.anthropic.com/v1"
        case .chatgpt, .openai, .onDevice, .premium: "https://api.openai.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"
        case .grok: "https://api.x.ai/v1"
        case .local: address
        }
    }

    // MARK: The conversation

    func said(_ text: String) -> JSONRecord { ["role": "user", "content": text] }

    func results(_ results: [(call: AskAICall, text: String, ok: Bool)]) -> [JSONRecord] {
        if service == .anthropic {
            return [["role": "user", "content": results.map { ["type": "tool_result", "tool_use_id": $0.call.id, "content": $0.text, "is_error": !$0.ok] as JSONRecord }]]
        }
        if speaksResponses { return results.map { ["type": "function_call_output", "call_id": $0.call.id, "output": $0.text] } }
        return results.map { ["role": "tool", "tool_call_id": $0.call.id, "content": $0.text] }
    }

    // MARK: Asking

    /// `tools` are name, description and JSON schema. `heard` gets the answer's text as it grows, where the service sends it early.
    func reply(to conversation: [JSONRecord], instructions: String, tools: [JSONRecord], heard: @escaping @MainActor (String) -> Void) async throws -> AskAIReply {
        if service == .anthropic { return try await askAnthropic(conversation, instructions, tools) }
        if speaksResponses { return try await askResponses(conversation, instructions, tools, heard) }
        return try await askChat(conversation, instructions, tools)
    }

    private func request(_ path: String, _ body: JSONRecord? = nil) throws -> URLRequest {
        guard let url = URL(string: Self.base(service, address: address) + path) else { throw StudioError("The address of the model isn't right.") }
        // An answer for Director that takes longer than this is about something that has gone by.
        var request = URLRequest(url: url, timeoutInterval: isQuick ? 12 : 90)
        if service == .anthropic {
            request.setValue(pass, forHTTPHeaderField: "x-api-key")
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        } else if let pass { request.setValue("Bearer " + pass, forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    private func send(_ request: URLRequest) async throws -> JSONRecord {
        let (data, response) = try await connect { try await URLSession.shared.data(for: request) }
        let json = try? JSONSerialization.jsonObject(with: data) as? JSONRecord
        try check(response, json)
        guard let json else { throw StudioError("\(service.title) sent an answer Screens couldn't read.") }
        return json
    }

    private func connect<T>(_ work: () async throws -> T) async throws -> T {
        do { return try await work() } catch let error as URLError where error.code != .cancelled {
            throw StudioError(service == .local ? "No model answered at \(address). Open the app that runs it, then try again." : "\(service.title) couldn't be reached. Check the internet connection.")
        }
    }

    private func check(_ response: URLResponse, _ json: JSONRecord?) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard !(200..<300).contains(status) else { return }
        let error = json?["error"] as? JSONRecord
        let code = error?["code"] as? String ?? error?["type"] as? String ?? "", said = error?["message"] as? String
        if service == .chatgpt {
            if code == "subscription_sharing_usage_limit_exceeded" || status == 429 { throw StudioError("Your ChatGPT plan's limit is used up for now. Choose Manage usage to see when it starts again.") }
            if code.contains("not_eligible") { throw StudioError("This ChatGPT plan can't be used in other apps.") }
            if status == 401 { throw StudioError("Sign in to ChatGPT again.") }
        }
        switch status {
        case 401, 403: throw StudioError("\(service.title) didn't accept the key. Check it in Settings › AI." + (said.map { " It said: " + $0 } ?? ""))
        case 404: throw StudioError("\(service.title) doesn't have the model \(model). Choose another in Settings › AI.")
        case 429: throw StudioError("\(service.title) says too much was asked for now, or the account has no credit left.")
        case 500...: throw StudioError("\(service.title) is busy. Try again in a moment.")
        default: throw StudioError("\(service.title) couldn't answer: " + (said ?? "it returned \(status)") + ".")
        }
    }

    private func askAnthropic(_ conversation: [JSONRecord], _ instructions: String, _ tools: [JSONRecord]) async throws -> AskAIReply {
        // The oldest Haiku doesn't take an effort. Everything newer answers sooner with a low one.
        var body: JSONRecord = ["model": model, "max_tokens": 16000, "system": instructions, "messages": conversation, "cache_control": ["type": "ephemeral"]]
        if !tools.isEmpty { body["tools"] = tools.map { ["name": $0["name"]!, "description": $0["description"]!, "input_schema": $0["schema"]!] as JSONRecord } }
        if !model.contains("haiku-4") { body["output_config"] = ["effort": "low"] }
        if isQuick {
            body["cache_control"] = nil
            body["system"] = [["type": "text", "text": instructions, "cache_control": ["type": "ephemeral"]] as JSONRecord]
            if model.contains("haiku-5") { body["thinking"] = ["type": "disabled"] }
        }
        let json = try await send(request("/messages", body))
        guard json["stop_reason"] as? String != "refusal" else { throw StudioError("Claude declined that request. Try saying it another way.") }
        let blocks = json["content"] as? [JSONRecord] ?? []
        var reply = AskAIReply(raw: [["role": "assistant", "content": blocks]])
        reply.text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
        // A call cut short by the length limit must not run.
        if json["stop_reason"] as? String == "tool_use" {
            reply.calls = blocks.filter { $0["type"] as? String == "tool_use" }.compactMap { block in
                guard let id = block["id"] as? String, let name = block["name"] as? String else { return nil }
                return AskAICall(id: id, name: name, input: block["input"] as? JSONRecord ?? [:])
            }
        } else if json["stop_reason"] as? String == "max_tokens" { throw StudioError("The answer was too long to finish. Ask for a smaller part of it.") }
        return reply
    }

    private func askChat(_ conversation: [JSONRecord], _ instructions: String, _ tools: [JSONRecord]) async throws -> AskAIReply {
        let system: JSONRecord = ["role": "system", "content": instructions]
        var body: JSONRecord = ["model": model, "messages": [system] + conversation]
        // Some services refuse an empty list.
        if !tools.isEmpty { body["tools"] = tools.map { ["type": "function", "function": ["name": $0["name"]!, "description": $0["description"]!, "parameters": $0["schema"]!] as JSONRecord] as JSONRecord } }
        let json = try await send(request("/chat/completions", body))
        guard let message = ((json["choices"] as? [JSONRecord])?.first?["message"]) as? JSONRecord else { throw StudioError("\(service.title) sent an empty answer.") }
        var reply = AskAIReply(raw: [message])
        reply.text = message["content"] as? String ?? ""
        reply.calls = (message["tool_calls"] as? [JSONRecord] ?? []).compactMap { call in
            guard let id = call["id"] as? String, let function = call["function"] as? JSONRecord, let name = function["name"] as? String else { return nil }
            return AskAICall(id: id, name: name, input: Self.input(function["arguments"]))
        }
        return reply
    }

    private func askResponses(_ conversation: [JSONRecord], _ instructions: String, _ tools: [JSONRecord], _ heard: @escaping @MainActor (String) -> Void) async throws -> AskAIReply {
        let functions = tools.map { ["type": "function", "name": $0["name"]!, "description": $0["description"]!, "parameters": $0["schema"]!, "strict": false] as JSONRecord }
        var body: JSONRecord = ["model": model, "instructions": instructions, "input": conversation, "store": false, "stream": true, "include": ["reasoning.encrypted_content"]]
        // A ChatGPT plan takes an app's own commands only inside a named group.
        if !tools.isEmpty { body["tools"] = service == .chatgpt ? [["type": "namespace", "name": "screens", "description": "Runs the Screens presentation app.", "tools": functions] as JSONRecord] : functions }
        if model.hasPrefix("gpt-5") || model.hasPrefix("gpt-6") {
            // Only the small models answer with no thinking at all.
            let mustThink = await Self.mustThink.contains(service.rawValue + model)
            body["reasoning"] = ["effort": isQuick && !mustThink && ["luna", "mini", "nano"].contains(where: model.contains) ? "none" : "low"]
        }
        let asking = try request("/responses", body)
        let (bytes, response) = try await connect { try await URLSession.shared.bytes(for: asking) }
        if !(200..<300).contains((response as? HTTPURLResponse)?.statusCode ?? 0) {
            var data = Data()
            for try await byte in bytes.prefix(100_000) { data.append(byte) }
            let json = try? JSONSerialization.jsonObject(with: data) as? JSONRecord
            let said = ((json?["error"] as? JSONRecord)?["message"] as? String ?? json?["detail"] as? String ?? "").lowercased()
            if (response as? HTTPURLResponse)?.statusCode == 400, (body["reasoning"] as? JSONRecord)?["effort"] as? String == "none", said.contains("reasoning") || said.contains("effort") {
                _ = await MainActor.run { Self.mustThink.insert(service.rawValue + model) }
                return try await askResponses(conversation, instructions, tools, heard)
            }
            try check(response, json)
        }
        var reply = AskAIReply(), finished = false
        for try await line in bytes.lines where line.hasPrefix("data:") {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? JSONRecord else { continue }
            switch event["type"] as? String {
            case "response.output_text.delta":
                reply.text += event["delta"] as? String ?? ""
                await heard(reply.text)
            case "response.output_item.done":
                guard let item = event["item"] as? JSONRecord else { continue }
                reply.raw.append(item)
                if item["type"] as? String == "function_call", let id = item["call_id"] as? String, let name = item["name"] as? String {
                    reply.calls.append(AskAICall(id: id, name: name, input: Self.input(item["arguments"])))
                }
            case "response.completed": finished = true
            case "response.failed", "response.incomplete", "error":
                let failure = (event["response"] as? JSONRecord)?["error"] as? JSONRecord ?? event["error"] as? JSONRecord
                throw StudioError("\(service.title) stopped before it finished" + ((failure?["message"] as? String).map { ": " + $0 } ?? "."))
            default: continue
            }
        }
        // A stream cut off part way may hold a command that isn't whole.
        guard finished else { throw StudioError("The connection to \(service.title) closed before it finished.") }
        return reply
    }

    private static func input(_ arguments: Any?) -> JSONRecord {
        if let record = arguments as? JSONRecord { return record }
        return (arguments as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? JSONRecord } ?? [:]
    }

    // MARK: Models

    func models() async throws -> [AskAIModel] {
        let json = try await send(request("/models" + (service == .anthropic ? "?limit=100" : "")))
        if service == .chatgpt {
            return (json["models"] as? [JSONRecord] ?? []).filter { $0["visibility"] as? String == "list" }.compactMap { row in
                (row["slug"] as? String).map { AskAIModel(id: $0, title: row["display_name"] as? String ?? $0) }
            }
        }
        let rows = (json["data"] as? [JSONRecord] ?? []).compactMap { row in
            (row["id"] as? String).map { id in AskAIModel(id: id.replacingOccurrences(of: "models/", with: ""), title: row["display_name"] as? String ?? id.replacingOccurrences(of: "models/", with: "")) }
        }
        // OpenAI and Google list every model they have, including ones that can't hold a conversation.
        let others = ["image", "audio", "tts", "transcribe", "embedding", "moderation", "realtime", "whisper", "dall", "sora", "live", "veo", "imagen", "aqa", "babbage", "davinci", "computer-use", "robotics"]
        let kept = service == .openai || service == .gemini ? rows.filter { row in !others.contains { row.id.contains($0) } } : rows
        return service == .anthropic || service == .local ? kept : kept.sorted { $0.id > $1.id }
    }
}
