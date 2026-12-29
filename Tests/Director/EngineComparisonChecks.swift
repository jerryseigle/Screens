import AppKit
@testable import Screens

/// Checks that Director itself runs the comparison of the engines while a song is up. The words are given by hand, so
/// no microphone is opened. The scoring alone is checked in DirectorRulesChecks.
@main @MainActor struct EngineComparisonChecks {
    static func main() async throws {
        guard CommandLine.arguments.contains("--screens-ui-test") else { throw StudioError("Run this check with its script, which keeps it away from the real library.") }
        _ = NSApplication.shared
        let store = ScreensSession.configured(StudioStore(storageURL: nil))
        if !store.hasCommand("get_director") { Director.shared.register(in: store) }
        try store.perform("set_director", ["enabled": true, "compare_engines": true])
        Director.shared.apply()
        let comparison = EngineComparison.shared
        comparison.allHear(1, [.elevenLabs, .nemotron, .live])
        let song = store.service.items.first { $0.kind == .song && $0.slides.count > 1 && HeardWords.normalized($0.slides[0].text).count >= 6 }!
        try store.perform("take_service_slide", ["slide_id": song.slides[0].id])
        Director.shared.sync()
        let line = HeardWords.normalized(song.slides[0].text)
        comparison.hear(.nemotron, SpeechHeard(tail: line, count: line.count, ages: nil), voice: 1)
        comparison.hear(.live, SpeechHeard(tail: ["wrong"] + line.dropFirst(), count: line.count, ages: nil), voice: 1)
        try await Task.sleep(for: .seconds(1))
        comparison.hear(.live, SpeechHeard(tail: line, count: line.count, ages: nil), voice: 1)
        try await Task.sleep(for: .seconds(1))
        try store.perform("take_service_slide", ["slide_id": song.slides[1].id])
        Director.shared.sync()
        try await Task.sleep(for: .seconds(7))
        let written = DirectorLog.shared.lines.filter { $0.kind == .compared }.map(\.text)
        var failed = 0
        func check(_ isRight: Bool, _ what: String) { print(isRight ? "ok   " : "WRONG", what); if !isRight { failed += 1 } }
        check(written.contains { $0.contains("first gave") }, "Director writes each sentence as it was first given")
        check(written.contains { $0.contains("changed “wrong") }, "and each change")
        check(written.contains { $0.contains("ended with") }, "and how a changed sentence ended")
        check(written.contains { $0.contains("right at first and") }, "and a slide's score after it goes down")
        let live = comparison.score.totals[.live], nvidia = comparison.score.totals[.nemotron]
        check(comparison.score.totals[.elevenLabs]?.of == line.count && comparison.score.totals[.elevenLabs]?.right.atFirst == 0, "an engine that heard nothing is scored too")
        check(nvidia?.right.atFirst == line.count && live?.right.atFirst == line.count - 1 && live?.right.atLast == line.count, "with the words as first given and in the end")
        if failed > 0 { written.forEach { print("     ", $0) } }
        exit(failed == 0 ? 0 : 1)
    }
}
