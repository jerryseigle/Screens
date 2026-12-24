import Foundation

/// One version's changes, in plain words.
struct ReleaseNotes: Equatable, Identifiable {
    let version: String
    var changes: [String]

    var id: String { version }

    /// Reads the one format used everywhere: "## 1.1.0" starts a version and "- …" is one change. WhatsNew.txt in the
    /// app, the updates list on Screens Cloud and the release on GitHub all carry this same text.
    static func parse(_ text: String) -> [ReleaseNotes] {
        var releases: [ReleaseNotes] = []
        for line in text.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("## ") {
                releases.append(ReleaseNotes(version: String(line.dropFirst(3)), changes: []))
            } else if line.hasPrefix("- "), !releases.isEmpty {
                releases[releases.count - 1].changes.append(String(line.dropFirst(2)))
            }
        }
        return releases
    }

    /// What this copy of Screens came with, newest first, without versions that aren't out yet.
    static func bundled(upTo version: String = AboutScreens.version) -> [ReleaseNotes] {
        guard let url = Bundle.main.url(forResource: "WhatsNew", withExtension: "txt"), let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return parse(text).filter { !isVersion($0.version, newerThan: version) }
    }

    static func isVersion(_ one: String, newerThan other: String) -> Bool {
        one.compare(other, options: .numeric) == .orderedDescending
    }

    var record: JSONRecord { ["version": version, "changes": changes] }
}
