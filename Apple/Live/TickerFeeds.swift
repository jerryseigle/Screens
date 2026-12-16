import Foundation

/// Words for ticker boxes on stage screens: an RSS or Atom feed's headlines, or a text file's lines. A source is read
/// when a ticker first shows it and again while it stays on screen (a file every 10 seconds, a feed every 5 minutes);
/// nothing is read for a ticker that is not showing.
@MainActor
final class TickerFeeds {
    static let shared = TickerFeeds()

    private struct Entry {
        var words: String
        var readAt: Date
    }
    private var entries: [String: Entry] = [:]
    private var reading = Set<String>()
    static let separator = "     •     "

    func words(for rawSource: String) -> String {
        let source = rawSource.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return "" }
        let isWeb = source.lowercased().hasPrefix("http://") || source.lowercased().hasPrefix("https://")
        let age = entries[source].map { Date().timeIntervalSince($0.readAt) } ?? .infinity
        if age >= (isWeb ? 300 : 10), !reading.contains(source) { read(source, isWeb: isWeb) }
        return entries[source]?.words ?? (isWeb ? "Loading the feed…" : "")
    }

    private func read(_ source: String, isWeb: Bool) {
        guard isWeb else {
            let path = (source as NSString).expandingTildeInPath
            let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
            let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            entries[source] = Entry(words: lines.isEmpty ? "The ticker file is empty or missing." : lines.joined(separator: Self.separator), readAt: Date())
            return
        }
        guard let url = URL(string: source) else { entries[source] = Entry(words: "Check the ticker's web address.", readAt: Date()); return }
        reading.insert(source)
        Task { [weak self] in
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("ChurchPolished Screens", forHTTPHeaderField: "User-Agent")
            var data = try? await URLSession.shared.data(for: request).0
            var secure = url.scheme?.lowercased() == "https"
            // macOS refuses plain http from the internet, and nearly every feed also answers at its https address.
            if data == nil, !secure, var address = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                address.scheme = "https"
                if address.port == 80 { address.port = nil }
                if let next = address.url {
                    request.url = next
                    data = try? await URLSession.shared.data(for: request).0
                    secure = data != nil
                }
            }
            let headlines = data.map(FeedHeadlines.parse) ?? []
            guard let self else { return }
            self.reading.remove(source)
            let previous = self.entries[source]?.words
            let words = headlines.isEmpty ? (previous ?? (secure ? "The feed could not be read." : "The feed could not be read. Use its https address.")) : headlines.joined(separator: Self.separator)
            self.entries[source] = Entry(words: words, readAt: Date())
        }
    }
}

/// Reads the item titles from an RSS or Atom feed.
private final class FeedHeadlines: NSObject, XMLParserDelegate {
    private var titles: [String] = []
    private var depthInItem = 0
    private var inTitle = false
    private var text = ""

    static func parse(_ data: Data) -> [String] {
        let reader = FeedHeadlines()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.parse()
        return Array(reader.titles.prefix(30))
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        if name == "item" || name == "entry" { depthInItem += 1 }
        if depthInItem > 0, name == "title" { inTitle = true; text = "" }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { if inTitle { text += string } }

    func parser(_ parser: XMLParser, foundCDATA block: Data) { if inTitle { text += String(decoding: block, as: UTF8.self) } }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "title", inTitle {
            inTitle = false
            let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { titles.append(title) }
        }
        if name == "item" || name == "entry" { depthInItem = max(0, depthInItem - 1) }
    }
}
