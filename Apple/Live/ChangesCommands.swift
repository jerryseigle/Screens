import Foundation

/// The Changes list: every edit with who made it (the operator, the chatbot, or automation) and when, each one
/// able to be taken back, and several commands run as one step on the Undo list.
@MainActor
enum ChangesCommands {
    static func register(in store: StudioStore) {
        let change = CommandField.structure([
            CommandField("change_id", "string", "Position on the list: 1 is the newest edit."),
            CommandField("summary", "string", "What the edit was."),
            CommandField("source", "string", "operator, assistant, or the automation that made it."),
            CommandField("date", "string", "When, ISO 8601.", required: false),
            CommandField("areas", "array", "What it changed: service, themes or show setup.", items: ["type": "string"])
        ])
        func record(_ checkpoint: DraftCheckpoint, number: Int) -> JSONRecord {
            var areas: [String] = []
            if checkpoint.changesService { areas.append("service") }
            if checkpoint.changesThemes { areas.append("themes") }
            if checkpoint.changesShow { areas.append("show setup") }
            var result: JSONRecord = ["change_id": String(number), "summary": checkpoint.summary ?? "Edit", "source": checkpoint.source ?? "operator", "areas": areas]
            result["date"] = checkpoint.date.map { ISO8601DateFormatter().string(from: $0) }
            return result
        }
        store.registerNativeTool(name: "list_changes", description: "List recent edits, newest first, with who made each (the operator, the chatbot or automation), when, and what it touched. Edits that were undone and can be redone are listed separately.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                                    CommandField("changes", "array", "Edits, newest first.", items: change),
                                    CommandField("undone", "array", "Undone edits that Redo can bring back, next first.", items: change)
                                 ]), readOnly: true) { [weak store] _ in
            guard let store else { return ["changes": [], "undone": []] }
            return ["changes": store.changeHistory.enumerated().map { record($1, number: $0 + 1) },
                    "undone": store.undoneChanges.enumerated().map { record($1, number: $0 + 1) }]
        }
        store.registerNativeTool(name: "take_back_change", description: "Take back an edit from the Changes list, together with every edit made after it, as pressing Undo that many times does. Redo brings them back.",
                                 inputs: CommandField.structure([CommandField("change_id", "string", "Position on list_changes: 1 is the newest.")]),
                                 outputSchema: CommandField.structure([CommandField("undone", "integer", "Edits taken back.")])) { [weak store] args in
            guard let store, let number = Int(args["change_id"] as? String ?? ""), (1...store.changeHistory.count).contains(number) else {
                throw StudioError("Choose a change from list_changes.")
            }
            for _ in 0..<number { try store.perform("undo") }
            return ["undone": number]
        }
        store.registerNativeAsyncTool(name: "run_commands", description: "Run several commands in order as one step on the Undo list, such as building a whole service. With atomic (the default) a failed step takes back the edits made by the earlier ones.",
                                      inputs: CommandField.structure([
                                        CommandField("commands", "array", "Commands in order.", items: CommandField.structure([
                                            CommandField("command", "string", "Command name."), CommandField("arguments", "object", "Its inputs.", required: false)])),
                                        CommandField("atomic", "boolean", "Take everything back if one step fails. Defaults to true.", required: false)
                                      ]), outputSchema: CommandField.structure([CommandField("results", "array", "Each command's result, in order.", items: ["type": "object"])])) { [weak store] args in
            guard let store else { throw StudioError("Open Screens first.") }
            let calls = try (args["commands"] as? [JSONRecord] ?? []).map { record -> (name: String, args: JSONRecord) in
                let name = record["command"] as? String ?? ""
                guard store.hasCommand(name), !ActionCatalog.forbidden.contains(name) else { throw StudioError("Screens has no command named \(name) that can run in a batch.") }
                return (name, record["arguments"] as? JSONRecord ?? [:])
            }
            guard !calls.isEmpty, calls.count <= 200 else { throw StudioError("Give 1 to 200 commands.") }
            return ["results": try await store.performBatch(calls, atomic: args["atomic"] as? Bool ?? true)]
        }
    }
}
