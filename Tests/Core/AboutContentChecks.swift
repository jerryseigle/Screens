import Foundation

/// Build with Apple/Core/*.swift and Apple/Application/AboutContent.swift. Checks that the license and
/// notices shown in About ChurchPolished Screens keep every word while rewrapping into readable paragraphs.
@main
struct AboutContentChecks {
    static func check(_ condition: Bool, _ detail: String) {
        if !condition { fatalError(detail) }
    }

    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map { $0 == "*" ? "•" : String($0) }
    }

    static func main() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let resources = root.appendingPathComponent("Apple/Resources")
        for name in ["Screens-License", "ThirdPartyNotices"] {
            let source = try String(contentsOf: resources.appendingPathComponent(name + ".txt"), encoding: .utf8)
            let paragraphs = AboutParagraph.reflow(source)
            check(words(paragraphs.map(\.text).joined(separator: " ")) == words(source), "\(name) lost or reordered words when rewrapped.")
            check(paragraphs.allSatisfy { !$0.text.contains("\n") }, "\(name) kept a hard line break inside a paragraph.")
            check(paragraphs.map(\.id) == Array(paragraphs.indices), "\(name) paragraph IDs are not sequential.")
        }

        let license = AboutParagraph.reflow(try String(contentsOf: resources.appendingPathComponent("Screens-License.txt"), encoding: .utf8))
        check(license.first == AboutParagraph(id: 0, text: "Screens Source-Available License 1.0", isHeading: true), "The license title should lead as a heading.")
        check(license.contains { $0.text == "1. Scope" && $0.isHeading }, "Numbered sections should be headings.")
        check(license.contains { $0.text.hasPrefix("Copyright (c) 2026") && !$0.isHeading }, "Copyright lines are not headings.")
        check(license.contains { $0.text.hasPrefix("This license applies to the original Screens code and materials published with this license.") },
              "Wrapped lines should join into one paragraph.")

        let notices = AboutParagraph.reflow(try String(contentsOf: resources.appendingPathComponent("ThirdPartyNotices.txt"), encoding: .utf8))
        check(notices.filter(\.isHeading).map(\.text) == ["HaishinKit and RTMPHaishinKit", "Logboard"], "Each component should get one heading.")
        check(notices.contains { $0.text == "BSD 3-Clause License" && !$0.isHeading }, "A component's license name stays on its own line.")
        check(notices.contains { $0.text.hasPrefix("• Redistributions of source code must retain") }, "Bullets should rewrap and use a bullet mark.")

        check(AboutSection.allCases.map(\.rawValue) == ["license", "acknowledgments"], "The About sections changed order.")
        check(AboutScreens.credits.contains(AboutScreens.notice) && AboutScreens.credits.contains("Created by Jerry Seigle"), "Credits lost a line.")
        print("About content keeps every word of the license and notices and rewraps them into headings and paragraphs.")
    }
}
