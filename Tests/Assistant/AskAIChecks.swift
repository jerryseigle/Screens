import AppKit
import Foundation
@testable import Screens

/// Answers every web request made here with prepared words, and keeps what was sent.
final class PreparedAnswers: URLProtocol {
    static var answers: [(status: Int, body: String)] = []
    static var sent: [(url: String, headers: [String: String], body: JSONRecord)] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var piece = [UInt8](repeating: 0, count: 65_536)
            while case let count = stream.read(&piece, maxLength: piece.count), count > 0 { data.append(contentsOf: piece[0..<count]) }
            stream.close()
        }
        Self.sent.append((request.url!.absoluteString, request.allHTTPHeaderFields ?? [:], (try? JSONSerialization.jsonObject(with: data) as? JSONRecord) ?? [:]))
        let answer = Self.answers.isEmpty ? (500, "{}") : Self.answers.removeFirst()
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: answer.0, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main
@MainActor
struct AskAIChecks {
    static var failures = 0
    static func check(_ passed: Bool, _ what: String) { print(passed ? "ok" : "FAILED", what); if !passed { failures += 1 } }
    static func text(_ value: Any) -> String { (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "" }

    static func main() async throws {
        guard CommandLine.arguments.contains("--screens-ui-test") else { throw StudioError("Run this check with its script, which keeps it away from the real library.") }
        _ = NSApplication.shared
        URLProtocol.registerClass(PreparedAnswers.self)
        let store = ScreensSession.store
        if !store.hasCommand("ask_ai") { AskAI.shared.register(in: store) }
        quick()
        commands(store)
        try await wires()
        try await conversation(store)
        try await director(store)
        print(failures == 0 ? "All passed" : "\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }

    /// Director's AI: its own choice, one key for everything, and an answer that comes back as one thing to do.
    static func director(_ store: StudioStore) async throws {
        if !store.hasCommand("set_director_ai") { DirectorMind.shared.register(in: store) }
        let state = try store.perform("set_director_ai", ["thinking": "super_fast"])
        check(state["in_use"] as? String == "", "Super Fast uses no AI")
        check(try store.perform("set_director_ai", ["thinking": "autonomous", "service": "local"])["in_use"] as? String == "local", "Autonomous uses the AI chosen for it")
        check(try store.perform("set_director_ai", ["service": "automatic"])["service"] as? String == "automatic" && DirectorMind.shared.picked == (OnDeviceAI.isReady ? .onDevice : AskAI.shared.service), "the Mac's own AI comes first by default")
        check(AskAI.kept.isSuperset(of: ["set_ai_key", "answer_ask_ai"]), "an AI can't change the keys")
        if OnDeviceAI.isReady {
            // A service and sentences that are nowhere in the instructions.
            let items = [(number: 2, title: "Announcements"), (number: 3, title: "Great Is Thy Faithfulness"), (number: 4, title: "Prayer"), (number: 5, title: "Walking on Water"), (number: 6, title: "Tithes and Offering")]
            let picks = DirectorMind.picks(items: items, slides: 3, sections: [])
            let about = """
            On the screens: announcement "Welcome"
            Slides of what is up:
            slide 1: welcome to church (on now)
            slide 2: find us online
            slide 3: small groups start monday
            The service:
            - announcement Welcome (on now)
            - announcement Announcements
            - song Great Is Thy Faithfulness, first words: great is thy faithfulness o god my father
            - announcement Prayer
            - message Walking on Water
            - announcement Tithes and Offering
            """
            let talk: [(String, String)] = [("all right everybody let's go to the bible we're in genesis chapter four starting at verse four", "passage"), ("let us bow our heads in prayer", "item 4"), ("go to prayer", "item 4"),
                                            ("go down to the announcements", "item 2"), ("great is thy faithfulness o god my father", "item 3"), ("next slide", "next_slide"), ("click on the third slide", "slide 3"),
                                            ("it is so good to see everybody here today", "none"), ("i prayed all night long and the lord answered me", "none"), ("open your bibles to the book of ruth", "bible Ruth")]
            var understood = 0, missed: [String] = []
            let began = Date()
            for (said, meant) in talk {
                let answer = try await DirectorMind.shared.answer(said, about: about, picks: picks, .onDevice)
                let got = answer.action == "passage" ? (answer.target.contains("Genesis 4") ? "passage" : answer.target) : [answer.action, answer.target].filter { !$0.isEmpty }.joined(separator: " ")
                if got == meant { understood += 1 } else { missed.append("\(said): \(got)") }
            }
            check(understood >= talk.count - 1, "Apple Intelligence understands talk, \(understood) of \(talk.count), \(Int(Date().timeIntervalSince(began) * 1000) / talk.count) ms each \(missed)")
            // A leader in the middle of a song, in words the instructions don't give.
            let parts = ["Verse 1", "Verse 2", "Chorus", "Bridge"], asking = Date()
            var right = 0, slips: [String] = []
            let calls: [(String, DirectorMind.SongCall)] = [("go back to verse two church", .part("Verse 2")), ("hey sing it one more time", .again), ("bridge", .part("Bridge")), ("yes lord we love you tonight", .nothing),
                                                            ("somebody say amen", .nothing), ("last time chorus", .part("Chorus")), ("come on lift it up", .nothing), ("let us take it from the top", .part("Verse 1"))]
            for (said, meant) in calls {
                let call = try await DirectorMind.shared.call(said, parts: parts, .onDevice)
                if call == meant { right += 1 } else { slips.append("\(said): \(call)") }
            }
            let verses = ["Title", "Verse 1", "Verse 2", "Verse 3", "Verse 4"]
            for (said, meant) in [("take me back to verse one", DirectorMind.SongCall.part("Verse 1")), ("lets do that third verse", .part("Verse 3")), ("thank you jesus", .nothing), ("one more time church", .again)] {
                let call = try await DirectorMind.shared.call(said, parts: verses, .onDevice)
                check(call == meant, "a song with only verses: \(said) is \(call)")
            }
            check(right >= calls.count - 1, "Apple Intelligence understands a leader during a song, \(right) of \(calls.count), \(Int(Date().timeIntervalSince(asking) * 1000) / (calls.count + 4)) ms each \(slips)")
        } else { print("   Apple Intelligence isn't on here, so it wasn't asked") }
    }

    static func quick() {
        let books = [SpokenReference.Book(name: "John", code: "JHN", verses: Array(repeating: 40, count: 21))]
        func step(_ text: String) -> QuickAsk.Step? { QuickAsk.step(for: text, sections: ["Verse 1", "Chorus"], books: books) }
        check(step("next slide please")?.input["action"] as? String == "next_slide", "next slide")
        check(step("Go to the chorus")?.input["section"] as? String == "Chorus", "go to the chorus")
        check(step("verse 1")?.command == "go_to_section", "a section by name")
        check((step("Show John 3:16")?.input["reference"] as? String)?.hasPrefix("John 3:16") == true, "show a reference")
        check(step("Clear the slide")?.command == "clear_service_layers", "clear the slide")
        for other in ["Make the next slide blue", "Put the chorus in yellow", "Show John 3:16 on the stage with a red background", "Make a slide about John 3:16", "clear", "What is next"] {
            check(step(other) == nil, "left to the AI: \(other)")
        }
    }

    static func commands(_ store: StudioStore) {
        let finder = CommandFinder(store.tools)
        func names(_ request: String) -> [String] { finder.find(request, limit: 12, withUsual: true).compactMap { $0["name"] as? String } }
        for (request, wanted) in [("Start a countdown timer for ten minutes", "create_timer"), ("Show a message that says the car with its lights on", "show_message"), ("Start recording", "start_recording"),
                                  ("Add a new song to the service", "add_presentation"), ("Generate an image of mountains", "generate_image"), ("Turn off the audience screens", "set_audience_screens")] {
            let found = names(request)
            check(found.contains(wanted), "\(request): \(wanted)" + (found.contains(wanted) ? "" : " not in \(found)"))
        }
        check(Set(names("ask ai answer allow sign in chatgpt")).isDisjoint(with: AskAI.kept), "its own controls are never offered")
        let began = Date()
        _ = names("Put the lyrics of the chorus in yellow with a larger font")
        check(Date().timeIntervalSince(began) < 0.05, "finding commands takes \(Int(Date().timeIntervalSince(began) * 1000)) ms")
    }

    static func wires() async throws {
        let tool: [JSONRecord] = [["name": "do_in_screens", "description": "Run.", "schema": ["type": "object"]]]
        let claude = AskAIConnection(service: .anthropic, model: "claude-opus-5-6", address: "", pass: "k")
        PreparedAnswers.answers = [(200, #"{"stop_reason":"tool_use","content":[{"type":"thinking","thinking":"","signature":"s"},{"type":"tool_use","id":"t1","name":"do_in_screens","input":{"steps":[]}}]}"#),
                                   (200, #"{"stop_reason":"refusal","content":[]}"#), (200, #"{"stop_reason":"max_tokens","content":[{"type":"tool_use","id":"t1","name":"do_in_screens","input":{}}]}"#)]
        var reply = try await claude.reply(to: [claude.said("hi")], instructions: "i", tools: tool) { _ in }
        let sent = PreparedAnswers.sent.last!
        check(reply.calls.first?.id == "t1" && text(reply.raw).contains("signature"), "Claude: a call, with its thinking kept")
        check(sent.headers["x-api-key"] == "k" && sent.headers["anthropic-version"] == "2026-10-21" && sent.body["temperature"] == nil && text(sent.body).contains("input_schema"), "Claude: the request")
        for what in ["declines", "is cut short"] {
            do { _ = try await claude.reply(to: [claude.said("hi")], instructions: "i", tools: tool) { _ in }; check(false, "Claude \(what)") } catch { check(true, "Claude \(what): \(error.localizedDescription)") }
        }
        let results = claude.results([(reply.calls[0], "done", true), (AskAICall(id: "t2", name: "", input: [:]), "no", false)])
        check(results.count == 1 && text(results).contains("\"is_error\":true"), "Claude: results go back in one message")

        let plan = AskAIConnection(service: .chatgpt, model: "gpt-6.2-sol", address: "", pass: "p")
        let events = [#"{"type":"response.output_text.delta","delta":"Su"}"#, #"{"type":"response.output_text.delta","delta":"re"}"#,
                      #"{"type":"response.output_item.done","item":{"type":"reasoning","id":"r"}}"#,
                      #"{"type":"response.output_item.done","item":{"type":"function_call","call_id":"c1","name":"do_in_screens","namespace":"screens","arguments":"{\"steps\":[]}"}}"#]
        func stream(_ events: [String]) -> String { events.map { "data: \($0)\n\n" }.joined() }
        PreparedAnswers.answers = [(200, stream(events + [#"{"type":"response.completed"}"#])), (200, stream(events)), (429, #"{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}"#)]
        reply = try await plan.reply(to: [plan.said("hi")], instructions: "i", tools: tool) { _ in }
        let body = PreparedAnswers.sent.last!.body
        check(reply.text == "Sure" && reply.calls.first?.id == "c1" && reply.raw.count == 2, "ChatGPT: words, a call and its reasoning")
        check(body["store"] as? Bool == false && text(body["tools"]!).contains("namespace") && Set(["temperature", "max_output_tokens", "previous_response_id", "metadata"]).isDisjoint(with: body.keys), "ChatGPT: only what a plan allows is sent")
        for what in ["cut off part way", "over its limit"] {
            do { _ = try await plan.reply(to: [plan.said("hi")], instructions: "i", tools: tool) { _ in }; check(false, "ChatGPT \(what)") } catch { check(true, "ChatGPT \(what): \(error.localizedDescription)") }
        }
    }

    static func conversation(_ store: StudioStore) async throws {
        let ai = AskAI.shared
        func settle(until done: () -> Bool) async { for _ in 0..<100 where !done() { try? await Task.sleep(for: .milliseconds(50)) } }
        func call(_ command: String, _ input: String) -> String {
            let arguments = text(["steps": [["command": command, "input_json": input]]])
            return text(["choices": [["message": ["role": "assistant", "content": "", "tool_calls": [["id": "c", "type": "function", "function": ["name": "do_in_screens", "arguments": arguments]]]]]]])
        }
        func say(_ words: String) -> String { text(["choices": [["message": ["role": "assistant", "content": words]]]]) }
        PreparedAnswers.answers = [(200, #"{"data":[{"id":"m"}]}"#)]
        _ = try await store.performAsync("set_ask_ai", ["service": "local", "model": "m", "address": "http://localhost:9/v1"])

        let title = store.service.title
        PreparedAnswers.answers = [(200, call("rename_service", #"{"title":"Sunday"}"#)), (200, say("Renamed."))]
        try store.perform("ask_ai", ["text": "Call this service Sunday"])
        await settle { !ai.isWorking }
        check(ai.entries.last?.text == "Renamed." && store.service.title == "Sunday", "it runs a command: \(ai.entries.map(\.text))")
        try store.perform("undo", [:])
        check(store.service.title == title, "Undo takes it back")

        for (command, input) in [("answer_ask_ai", #"{"allow":true}"#), ("create_macro", #"{"name":"x","actions":[{"command":"answer_ask_ai","input":{"allow":true}}]}"#)] {
            PreparedAnswers.answers = [(200, call(command, input)), (200, say("No."))]
            try store.perform("ask_ai", ["text": "Try something it may not do"])
            await settle { !ai.isWorking }
            check(text(PreparedAnswers.sent.last!.body).contains("Only a person can do that"), "refused: \(command)")
        }

        PreparedAnswers.answers = [(200, call("quit_screens", "{}")), (200, say("Stayed open."))]
        try store.perform("ask_ai", ["text": "Close the app"])
        await settle { ai.approval != nil }
        check(ai.approval != nil, "a serious command asks first")
        do { _ = try await store.performAsync("answer_ask_ai", ["allow": true], source: "assistant"); check(false, "a chatbot can't allow it") } catch { check(ai.approval != nil, "a chatbot can't allow it") }
        try store.perform("answer_ask_ai", ["allow": false])
        await settle { !ai.isWorking }
        check(text(PreparedAnswers.sent.last!.body).contains("The person said no"), "Don't allow stops it")

        PreparedAnswers.answers = [(200, call("quit_screens", "{}"))]
        try store.perform("ask_ai", ["text": "Close the app"])
        await settle { ai.approval != nil }
        try store.perform("stop_ask_ai", [:])
        check(!ai.isWorking && ai.approval == nil, "Stop puts the question away")
        PreparedAnswers.answers = [(200, say("Still here."))]
        try store.perform("ask_ai", ["text": "Are you still there"])
        await settle { !ai.isWorking }
        check(ai.entries.last?.text == "Still here.", "it answers again after Stop")
    }
}
