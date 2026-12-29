import Foundation

/// The words About ChurchPolished Screens shows. The window, its commands and get_operator_window read them from here.
enum AboutScreens {
    static let summary = "Live presentation software for churches."
    static let detail = "Plan worship services and manage what appears on sanctuary screens, stage displays, and livestreams."
    static let creator = "Jerry Seigle"
    static let copyright = "© 2026 Jerry Seigle and contributors"
    static let licenseName = "Screens Source-Available License 1.0"
    static let notice = "Shared versions must keep the original copyright and license notices."

    static var name: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? ProcessInfo.processInfo.processName
    }
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }
    /// "beta 1" in a beta, set by Scripts/release-mac.sh, or "internal test" in a copy built by Scripts/build-mac.sh.
    /// Empty in a finished version.
    static var beta: String { Bundle.main.object(forInfoDictionaryKey: "ScreensBeta") as? String ?? "" }
    /// A beta, an internal test, or a build being worked on. Only these have logs and the sound engine comparison, and a
    /// finished version neither shows nor runs them.
    static var isForTesting: Bool {
        #if DEBUG
        true
        #else
        !beta.isEmpty
        #endif
    }
    private static var fullVersion: String { beta.isEmpty ? version : "\(version) \(beta)" }
    static var versionLine: String { build.isEmpty ? "Version \(fullVersion)" : "Version \(fullVersion) (\(build))" }
    /// What Copy Version puts on the clipboard, so a volunteer can paste it into a support request.
    static var versionReport: String { "\(name) \(fullVersion)" + (build.isEmpty ? "" : " (\(build))") }

    /// The credits as plain text, in the order the window shows them.
    static var credits: String {
        [summary + " " + detail, "Created by \(creator)", copyright, licenseName, notice].joined(separator: "\n")
    }
}

/// A document that About ChurchPolished Screens can expand to show.
enum AboutSection: String, CaseIterable, Identifiable {
    case license, acknowledgments

    var id: String { rawValue }
    var title: String {
        switch self {
        case .license: "License"
        case .acknowledgments: "Acknowledgments"
        }
    }
    var symbol: String {
        switch self {
        case .license: "doc.text"
        case .acknowledgments: "heart.text.square"
        }
    }
    var resource: String {
        switch self {
        case .license: "Screens-License"
        case .acknowledgments: "ThirdPartyNotices"
        }
    }

    func url(in bundle: Bundle = .main) throws -> URL {
        guard let url = bundle.url(forResource: resource, withExtension: "txt") else {
            throw StudioError("The \(title.lowercased()) text is missing from this copy of Screens.")
        }
        return url
    }

    func text(in bundle: Bundle = .main) throws -> String { try String(contentsOf: url(in: bundle), encoding: .utf8) }
}

/// One paragraph of a license or notice, rewrapped to fit the window.
struct AboutParagraph: Equatable, Identifiable {
    let id: Int
    let text: String
    let isHeading: Bool

    /// License files are wrapped near 75 columns. Lines that reach the wrap width continue the paragraph;
    /// shorter lines end it, which keeps headings, copyright lines and bullet starts on their own.
    static func reflow(_ source: String) -> [AboutParagraph] {
        let blocks = source.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
            .map { $0.split(separator: "\n", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) } }
            .filter { !$0.isEmpty }
        var paragraphs: [AboutParagraph] = []
        for lines in blocks {
            var current = ""
            var first = true
            func finish() {
                guard !current.isEmpty else { return }
                let heading = first && current.count <= 40 && !current.hasPrefix("Copyright")
                    && !(current.last.map { ".,:;".contains($0) } ?? false)
                paragraphs.append(AboutParagraph(id: paragraphs.count, text: current, isHeading: heading))
                current = ""
                first = false
            }
            for line in lines {
                let line = line.hasPrefix("* ") ? "•" + line.dropFirst() : line
                current += current.isEmpty ? line : " " + line
                if line.count < 55 { finish() }
            }
            finish()
        }
        return paragraphs
    }
}
