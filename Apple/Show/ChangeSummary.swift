import Foundation

/// Words for one edit on the Changes list, such as "Create timer: Walk in" or "Edit slide: Verse 1".
enum ChangeSummary {
    static func describe(_ command: String, _ args: JSONRecord) -> String {
        if command == "set_up_computer", let id = args["computer_id"] as? String, let inside = args["command"] as? String {
            return ComputerSetups.name(id) + ": " + describe(inside, args["arguments"] as? JSONRecord ?? [:])
        }
        let title = command.replacingOccurrences(of: "_", with: " ").capitalizedFirst
        for key in ["name", "title", "label", "text", "template", "section", "key"] {
            if let value = args[key] as? String, !value.isEmpty {
                let short = value.count > 40 ? String(value.prefix(39)) + "…" : value
                return title + ": " + short.replacingOccurrences(of: "\n", with: " ")
            }
        }
        return title
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
