import Foundation

/// Finds the verse someone is reading from the words alone, in every Bible on the computer at once, so a reader's
/// translation needn't be the one on screen. Built once and then only read, so it can be used from any thread.
final class VerseFinder: Sendable {
    struct Verse: Sendable, Equatable { let bible: String; let code: String; let chapter: Int; let verse: Int }
    struct Found: Equatable {
        let code: String
        let chapter: Int
        let verse: Int
        /// Matched words, weighted by how rare each is.
        let evidence: Double
        /// How far it is ahead of the next best passage. Near zero, two passages share the words.
        let lead: Double
        var key: String { "\(code) \(chapter):\(verse)" }
    }

    private let verses: [Verse]
    private let words: [[UInt32]]
    private let numbers: [String: UInt32]
    /// Verses holding each word, by the word's number.
    private let places: [[UInt32]]
    private let weights: [Double]

    /// `bibles` gives each Bible's ID and, for each book, its code and its chapters of verses.
    init(_ bibles: [(id: String, books: [(code: String, chapters: [[String]])])]) {
        var verses: [Verse] = [], words: [[UInt32]] = [], numbers: [String: UInt32] = [:], places: [[UInt32]] = []
        for bible in bibles {
            for book in bible.books {
                for (chapter, texts) in book.chapters.enumerated() {
                    for (verse, text) in texts.enumerated() where !text.isEmpty {
                        let index = UInt32(verses.count)
                        verses.append(Verse(bible: bible.id, code: book.code, chapter: chapter + 1, verse: verse + 1))
                        words.append(HeardWords.normalized(text).map { word in
                            let key = HeardWords.stem(word)
                            let number = numbers[key] ?? { let next = UInt32(places.count); numbers[key] = next; places.append([]); return next }()
                            if places[Int(number)].last != index { places[Int(number)].append(index) }
                            return number
                        })
                    }
                }
            }
        }
        let count = Double(max(1, verses.count))
        self.verses = verses; self.words = words; self.numbers = numbers; self.places = places
        weights = places.map { min(3, max(0.15, log10(count / Double(max(1, $0.count))))) }
    }

    /// The likeliest passages for the last words heard, best first. `chapter` is one already open or just named, which
    /// breaks a tie between passages that share the words.
    func find(_ heard: [String], near: (code: String, chapter: Int)? = nil, limit: Int = 5) -> [Found] {
        let said = HeardWords.normalized(Array(heard.suffix(16))).suffix(16).map { numbers[HeardWords.stem($0)] }
        guard said.compactMap({ $0 }).count >= 3 else { return [] }
        // Verses holding the rarer words, scored by those alone, then only the best are read in order.
        var scores: [UInt32: Double] = [:]
        for word in Set(said.compactMap { $0 }) where places[Int(word)].count < 6000 {
            for verse in places[Int(word)] { scores[verse, default: 0] += weights[Int(word)] }
        }
        let candidates = scores.sorted { $0.value > $1.value }.prefix(60)
        var best: [String: (verse: Verse, evidence: Double)] = [:]
        for (index, _) in candidates {
            let verse = verses[Int(index)]
            var evidence = inOrder(Array(said), words[Int(index)])
            if let near, near.code == verse.code { evidence += near.chapter == verse.chapter ? 1.2 : 0.3 }
            let key = "\(verse.code) \(verse.chapter):\(verse.verse)"
            if evidence > best[key]?.evidence ?? 0 { best[key] = (verse, evidence) }
        }
        let ranked = best.values.sorted { $0.evidence > $1.evidence }
        return ranked.prefix(limit).enumerated().map { place, found in
            Found(code: found.verse.code, chapter: found.verse.chapter, verse: found.verse.verse, evidence: found.evidence,
                  lead: place == 0 ? found.evidence - (ranked.dropFirst().first?.evidence ?? 0) : 0)
        }
    }

    /// Words in the same order in both, allowing gaps.
    private func inOrder(_ heard: [UInt32?], _ verse: [UInt32]) -> Double {
        var above = [Double](repeating: 0, count: verse.count + 1), best = 0.0
        for word in heard {
            var row = [Double](repeating: 0, count: verse.count + 1)
            for index in verse.indices {
                let along = word == verse[index] ? above[index] + weights[Int(verse[index])] : 0
                row[index + 1] = max(along, above[index + 1] - 0.3, row[index] - 0.3, 0)
                best = max(best, row[index + 1])
            }
            above = row
        }
        return best
    }
}

/// Well-known people, stories and sayings, and where they are. A subject is only a guess, so these are offered as a list
/// to choose from and never shown by themselves.
enum ScriptureTopics {
    /// Words that must all be said, then the passage and what it is.
    static let known: [(words: String, reference: String, about: String)] = [
        ("creation", "Genesis 1:1", "The creation"), ("adam eve", "Genesis 2:7", "Adam and Eve"), ("serpent garden", "Genesis 3:1", "The serpent in the garden"),
        ("cain abel", "Genesis 4:4", "Cain and Abel's offerings"), ("noah ark", "Genesis 6:14", "Noah's ark"), ("rainbow covenant", "Genesis 9:13", "The rainbow"), ("tower babel", "Genesis 11:4", "The tower of Babel"),
        ("abraham isaac", "Genesis 22:2", "Abraham offers Isaac"), ("jacob ladder", "Genesis 28:12", "Jacob's ladder"), ("jacob wrestled", "Genesis 32:24", "Jacob wrestles"), ("joseph coat", "Genesis 37:3", "Joseph's coat"),
        ("joseph brothers evil good", "Genesis 50:20", "You meant evil, God meant good"), ("moses burning bush", "Exodus 3:2", "The burning bush"), ("passover blood", "Exodus 12:13", "The Passover"),
        ("red sea", "Exodus 14:21", "Crossing the Red Sea"), ("manna", "Exodus 16:15", "Manna from heaven"), ("ten commandments", "Exodus 20:3", "The Ten Commandments"), ("golden calf", "Exodus 32:4", "The golden calf"),
        ("walls jericho", "Joshua 6:20", "The walls of Jericho"), ("choose serve house", "Joshua 24:15", "As for me and my house"), ("gideon", "Judges 7:7", "Gideon's three hundred"), ("samson delilah", "Judges 16:19", "Samson and Delilah"),
        ("ruth boaz", "Ruth 1:16", "Where you go I will go"), ("david goliath", "1 Samuel 17:45", "David and Goliath"), ("david bathsheba", "2 Samuel 11:2", "David and Bathsheba"),
        ("solomon wisdom", "1 Kings 3:9", "Solomon asks for wisdom"), ("elijah carmel", "1 Kings 18:38", "Elijah on Mount Carmel"), ("still small voice", "1 Kings 19:12", "The still small voice"), ("elijah chariot", "2 Kings 2:11", "The chariot of fire"),
        ("naaman", "2 Kings 5:14", "Naaman is healed"), ("humble themselves pray", "2 Chronicles 7:14", "If my people humble themselves"), ("nehemiah wall", "Nehemiah 2:17", "Rebuilding the wall"), ("esther time", "Esther 4:14", "For such a time as this"),
        ("lord shepherd", "Psalm 23:1", "The Lord is my shepherd"), ("clean heart", "Psalm 51:10", "Create in me a clean heart"), ("secret place", "Psalm 91:1", "The secret place"), ("trust lord heart", "Proverbs 3:5", "Trust in the Lord"),
        ("virtuous woman", "Proverbs 31:10", "The virtuous woman"), ("wings eagles", "Isaiah 40:31", "Wings as eagles"), ("wounded transgressions", "Isaiah 53:5", "Wounded for our transgressions"),
        ("plans future hope", "Jeremiah 29:11", "Plans for a future and a hope"), ("potter clay", "Jeremiah 18:6", "The potter and the clay"), ("dry bones", "Ezekiel 37:4", "The valley of dry bones"),
        ("fiery furnace", "Daniel 3:25", "The fiery furnace"), ("daniel lions", "Daniel 6:22", "Daniel in the lions' den"), ("jonah whale", "Jonah 1:17", "Jonah and the great fish"), ("jonah fish", "Jonah 1:17", "Jonah and the great fish"),
        ("tithe storehouse", "Malachi 3:10", "Bring the tithe"), ("wise men star", "Matthew 2:2", "The wise men"), ("beatitudes", "Matthew 5:3", "The Beatitudes"), ("salt earth", "Matthew 5:13", "Salt of the earth"), ("lords prayer", "Matthew 6:9", "The Lord's Prayer"),
        ("mustard seed", "Matthew 17:20", "Faith as a mustard seed"), ("walked water peter", "Matthew 14:29", "Peter walks on water"), ("ten virgins", "Matthew 25:1", "The ten virgins"), ("talents servant", "Matthew 25:14", "The talents"),
        ("great commission", "Matthew 28:19", "The Great Commission"), ("sower seed", "Mark 4:3", "The sower"), ("peace be still", "Mark 4:39", "Peace, be still"), ("jairus", "Mark 5:22", "Jairus's daughter"), ("issue blood", "Mark 5:25", "The woman with the issue of blood"),
        ("manger", "Luke 2:7", "The birth of Jesus"), ("good samaritan", "Luke 10:33", "The good Samaritan"), ("mary martha", "Luke 10:41", "Mary and Martha"), ("prodigal son", "Luke 15:20", "The prodigal son"), ("lost sheep", "Luke 15:4", "The lost sheep"),
        ("zacchaeus", "Luke 19:5", "Zacchaeus"), ("road emmaus", "Luke 24:15", "The road to Emmaus"), ("water wine", "John 2:9", "Water into wine"), ("nicodemus", "John 3:3", "Nicodemus"), ("woman well", "John 4:14", "The woman at the well"),
        ("five loaves", "John 6:9", "Feeding the five thousand"), ("good shepherd", "John 10:11", "The good shepherd"), ("lazarus", "John 11:43", "Lazarus is raised"), ("washed feet", "John 13:5", "Jesus washes their feet"), ("vine branches", "John 15:5", "The vine and the branches"),
        ("doubting thomas", "John 20:27", "Thomas believes"), ("pentecost", "Acts 2:1", "The day of Pentecost"), ("road damascus", "Acts 9:3", "Saul on the road to Damascus"), ("paul silas", "Acts 16:25", "Paul and Silas in prison"),
        ("more conquerors", "Romans 8:37", "More than conquerors"), ("living sacrifice", "Romans 12:1", "A living sacrifice"), ("body many members", "1 Corinthians 12:12", "One body, many members"), ("love patient kind", "1 Corinthians 13:4", "Love is patient"), ("fruit spirit", "Galatians 5:22", "The fruit of the Spirit"),
        ("armor god", "Ephesians 6:11", "The armor of God"), ("hall faith", "Hebrews 11:1", "The hall of faith"), ("new jerusalem", "Revelation 21:2", "The new Jerusalem")
    ]

    static func find(in heard: [String], limit: Int = 4) -> [(reference: String, about: String)] {
        let said = Set(HeardWords.normalized(heard).map(HeardWords.stem))
        return known.compactMap { topic -> (reference: String, about: String, words: Int)? in
            let words = topic.words.split(separator: " ").map { HeardWords.stem(String($0)) }
            return words.allSatisfy(said.contains) ? (topic.reference, topic.about, words.count) : nil
        }.sorted { $0.words > $1.words }.prefix(limit).map { ($0.reference, $0.about) }
    }
}
