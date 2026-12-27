import Combine
import CryptoKit
import Foundation

/// Every Bible Screens shows, from Screens Cloud. The King James Version is free there; the rest come from publishers. Each is bought once by the organization (or
/// free) and downloaded, kept in its own file encrypted with a key made for this Mac that is kept in the Keychain, and
/// opened into memory only while it is used. Once downloaded it works without the internet.
///
/// Which Bibles are offered, their prices and their rules come from Screens Cloud, so a new license needs no new version
/// of Screens.
@MainActor
final class BibleLibrary: ObservableObject {
    static let shared = BibleLibrary()

    /// One Bible Screens Cloud offers.
    struct Entry: Codable, Equatable, Identifiable {
        let id: String
        var name: String
        var abbreviation: String
        var language: String
        var copyright: String
        /// In cents; 0 is free.
        var price: Int
        var computers: Int
        var version: Int
        var owned: Bool
        var onThisComputer: Bool

        enum CodingKeys: String, CodingKey {
            case id, name, abbreviation, language, copyright, price, computers, version, owned
            case onThisComputer = "on_this_computer"
        }

        var priceText: String { price == 0 ? "Free" : String(format: "$%d.%02d", price / 100, price % 100) }
    }

    /// What this Mac keeps about a downloaded Bible beside its encrypted file, with the organization that owns it.
    private struct Downloaded: Codable { let id: String; let name: String; let abbreviation: String; let copyright: String; let version: Int; let church: String? }

    @Published private(set) var entries: [Entry] = []
    /// Bibles being downloaded now, by ID.
    @Published private(set) var downloading: Set<String> = []
    @Published private(set) var problem: String?
    private var stored: [String: Downloaded] = [:]
    /// The downloaded Bibles this Mac may use: only those of the organization it is signed in to, so a person in two
    /// organizations never carries one organization's Bibles into the other.
    private var downloaded: [String: Downloaded] {
        guard let church = CloudAccount.shared.church else { return [:] }
        return stored.filter { $0.value.church == church }
    }

    /// Where downloaded Bibles are kept. The checks use their own folder.
    var folder: URL = StudioStore.defaultStorageURL.deletingLastPathComponent().appendingPathComponent("Bibles", isDirectory: true)

    private init() { readDownloads() }

    private var catalogURL: URL { folder.appendingPathComponent("catalog.json") }

    private func readDownloads() {
        stored = [:]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" && file.lastPathComponent != "catalog.json" {
            if let entry = try? JSONDecoder().decode(Downloaded.self, from: Data(contentsOf: file)),
               FileManager.default.fileExists(atPath: sealedURL(entry.id).path), Keychain.get(keyAccount(entry.id)) != nil { stored[entry.id] = entry }
        }
        // The list from last time, so the menus show the Bibles while the internet is down. It holds no Bible text.
        if entries.isEmpty, let saved = try? JSONDecoder().decode([Entry].self, from: Data(contentsOf: catalogURL)) { entries = saved }
    }

    private func sealedURL(_ id: String) -> URL { folder.appendingPathComponent("\(id).screensbible") }
    private func keyAccount(_ id: String) -> String { "bible-\(id)" }

    // MARK: What can be shown

    /// A Bible by ID that can be shown now, because it is downloaded to this Mac.
    func translation(_ id: String) -> BibleTranslation? {
        downloaded[id].map { BibleTranslation(id: id, name: $0.name, abbreviation: $0.abbreviation, copyright: $0.copyright) }
    }

    func isDownloaded(_ id: String) -> Bool { downloaded[id] != nil }

    /// Every Bible that can be shown now: those downloaded to this Mac.
    var usable: [BibleTranslation] { downloaded.keys.sorted().compactMap(translation) }

    /// The Bible to read for an ID: that one when it is on this Mac, or else the first one here, or none before any
    /// Bible is downloaded.
    func inUse(_ id: String) -> BibleTranslation? { BibleTranslation(rawValue: id) ?? usable.first }

    /// Downloaded Bibles that Screens Cloud no longer lists, such as one bought before its license changed. They keep
    /// working on this Mac.
    var keptEntries: [Entry] {
        downloaded.values.filter { kept in !entries.contains { $0.id == kept.id } }.sorted { $0.name < $1.name }.map {
            Entry(id: $0.id, name: $0.name, abbreviation: $0.abbreviation, language: "", copyright: $0.copyright, price: 0, computers: 0, version: $0.version, owned: true, onThisComputer: true)
        }
    }

    // MARK: Screens Cloud

    /// Reads the list of Bibles again from Screens Cloud.
    func refresh() async throws {
        guard CloudAccount.shared.isSignedIn else { throw StudioError("Sign in to Screens Cloud in Settings › Cloud to get more Bibles.") }
        let answer = try await CloudAccount.shared.call("GET", "bibles") as? JSONRecord ?? [:]
        let list = try StudioJSON.decode([Entry].self, from: answer["bibles"] ?? [])
        forgetOtherOrganizations()
        entries = list
        problem = nil
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(list).write(to: catalogURL, options: .atomic)
        // A Bible with a newer file is downloaded again, so a fixed typo reaches every Mac.
        for entry in list where downloaded[entry.id].map({ $0.version < entry.version }) == true && entry.owned {
            try? await download(entry.id)
        }
        await downloadChosen()
    }

    private weak var store: StudioStore?
    private var choosing: AnyCancellable?
    private static let removedKey = "screens.bibles.removed"
    /// Bibles someone took off this computer, which never come back by themselves.
    private var removedHere: [String] {
        get { ScreensPreferences.current.stringArray(forKey: Self.removedKey) ?? [] }
        set { ScreensPreferences.current.set(newValue, forKey: Self.removedKey) }
    }

    /// Brings the Bible the workspace uses to this computer by itself, so one set up from somewhere else is ready here. It
    /// never buys one.
    private func downloadChosen() async {
        guard let id = store?.showSetup.bible.translation, !isDownloaded(id), !removedHere.contains(id),
              let entry = entries.first(where: { $0.id == id }), entry.owned || entry.price == 0 else { return }
        do { try await download(id) } catch { problem = error.localizedDescription }
    }

    /// Refreshes the list without stopping anything, for opening the Bible page.
    func refreshQuietly() {
        guard CloudAccount.shared.isSignedIn else { return }
        Task { do { try await refresh() } catch { problem = error.localizedDescription } }
    }

    /// Opens Stripe's payment page in the browser for a Bible that costs money. A free one, or one already bought, is
    /// added to the organization and downloaded straight away.
    func buy(_ id: String) async throws -> JSONRecord {
        let answer = try await CloudAccount.shared.call("POST", "bibles/\(id)/buy") as? JSONRecord ?? [:]
        if let address = answer["url"] as? String, let url = URL(string: address) {
            CloudAccount.open(url)
            return ["opened": address, "owned": false]
        }
        try await download(id)
        return ["owned": true, "downloaded": true]
    }

    /// Downloads a Bible the organization owns (or a free one) to this Mac, encrypted for this Mac alone.
    func download(_ id: String) async throws {
        guard !downloading.contains(id) else { return }
        downloading.insert(id)
        defer { downloading.remove(id) }
        let answer = try await CloudAccount.shared.call("POST", "bibles/\(id)/download") as? JSONRecord ?? [:]
        guard let key = (answer["key"] as? String).flatMap({ Data(base64Encoded: $0) }), key.count == 32,
              let data = (answer["data"] as? String).flatMap({ Data(base64Encoded: $0) }) else {
            throw StudioError("The Bible didn't download completely. Try again.")
        }
        // Checks that it opens before keeping it.
        _ = try Self.unseal(data, key: key)
        let entry = Downloaded(id: id, name: answer["name"] as? String ?? id, abbreviation: answer["abbreviation"] as? String ?? id.uppercased(),
                               copyright: answer["copyright"] as? String ?? "", version: answer["version"] as? Int ?? 1,
                               church: CloudAccount.shared.church)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: sealedURL(id), options: [.atomic, .completeFileProtection])
        try JSONEncoder().encode(entry).write(to: folder.appendingPathComponent("\(id).json"), options: .atomic)
        Keychain.set(keyAccount(id), key.base64EncodedString())
        stored[id] = entry
        removedHere.removeAll { $0 == id }
        Bibles.close(id)
        if let index = entries.firstIndex(where: { $0.id == id }) { entries[index].owned = true; entries[index].onThisComputer = true }
    }

    /// Takes a Bible off this Mac and gives its place back, so another computer can download it. The organization
    /// still owns it and can download it again.
    func remove(_ id: String, in store: StudioStore) async throws {
        guard downloaded[id] != nil else { throw StudioError("That Bible isn't on this Mac.") }
        _ = try await CloudAccount.shared.call("DELETE", "bibles/\(id)/computers/\(CloudAccount.shared.settings.computerID)")
        drop(id)
        removedHere.append(id)
        if let index = entries.firstIndex(where: { $0.id == id }) { entries[index].onThisComputer = false }
        // Bible slides move to another Bible on this Mac, if there is one.
        if store.showSetup.bible.translation == id, let other = usable.first { try store.perform("set_bible_setup", ["translation": other.id]) }
    }

    /// Deletes this Mac's copy of a Bible and its key.
    private func drop(_ id: String) {
        try? FileManager.default.removeItem(at: sealedURL(id))
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(id).json"))
        Keychain.set(keyAccount(id), nil)
        stored[id] = nil
        Bibles.close(id)
    }

    /// Deletes every downloaded Bible and the saved list, when this Mac signs out. Screens Cloud frees their places as
    /// it signs the computer out, and the organization still owns them.
    func forgetAll() {
        for id in stored.keys { drop(id) }
        entries = []
        problem = nil
        try? FileManager.default.removeItem(at: catalogURL)
    }

    /// Deletes Bibles of another organization this Mac was signed in to before, such as one left after its sign-in
    /// ended. Their places were freed when it was signed out there.
    private func forgetOtherOrganizations() {
        guard let church = CloudAccount.shared.church else { return }
        for (id, entry) in stored where entry.church != church { drop(id) }
    }

    // MARK: Opening

    /// Opens a downloaded Bible into memory.
    func openDownload(_ id: String) throws -> BibleFileContents {
        do {
            guard let key = Keychain.get(keyAccount(id)).flatMap({ Data(base64Encoded: $0) }), let data = try? Data(contentsOf: sealedURL(id)) else {
                throw StudioError("This Bible's key is missing.")
            }
            return try JSONDecoder().decode(BibleFileContents.self, from: Self.unseal(data, key: key))
        } catch {
            // A lost key or a damaged file costs nothing: this Mac's copy is dropped and a fresh one downloaded, which
            // uses no more of the purchase's computers.
            drop(id)
            guard CloudAccount.shared.isSignedIn else {
                throw StudioError("This Bible needs downloading again. Sign in to Screens Cloud in Settings › Cloud, then choose it in the Bible menu.")
            }
            Task { do { try await download(id) } catch { problem = error.localizedDescription } }
            throw StudioError("Downloading this Bible again. It will be ready in a moment.")
        }
    }

    /// Opens a file sealed with AES-GCM (a 12-byte nonce, the words, then the tag) and unsqueezes it.
    nonisolated static func unseal(_ data: Data, key: Data) throws -> Data {
        do {
            let box = try AES.GCM.SealedBox(combined: data)
            let squeezed = try AES.GCM.open(box, using: SymmetricKey(data: key))
            return try (squeezed as NSData).decompressed(using: .zlib) as Data
        } catch {
            throw StudioError("This Bible's file is damaged. Remove it and download it again.")
        }
    }

    // MARK: Commands

    var statusRecord: JSONRecord {
        func record(_ entry: Entry) -> JSONRecord {
            ["id": entry.id, "name": entry.name, "abbreviation": entry.abbreviation, "price": entry.price, "price_text": entry.priceText,
             "computers": entry.computers, "owned": entry.owned, "downloaded": isDownloaded(entry.id), "downloading": downloading.contains(entry.id), "copyright": entry.copyright]
        }
        var result: JSONRecord = [
            "bibles": (entries + keptEntries).map(record), "signed_in": CloudAccount.shared.isSignedIn,
        ]
        result["issue"] = problem
        return result
    }

    func register(in store: StudioStore) {
        self.store = store
        // When Screens opens, and whenever the workspace starts using another Bible.
        choosing = store.sessionChanges.map(\.showSetup.bible.translation).removeDuplicates().debounce(for: .seconds(2), scheduler: RunLoop.main).sink { [weak self] id in
            if self?.isDownloaded(id) == false { self?.refreshQuietly() }
        }
        let id = CommandField("bible_id", "string", "A Bible's ID, from get_bibles.")
        let list = CommandField.structure([
            CommandField("bibles", "array", "Bibles from Screens Cloud, with id, name, price in cents and price_text, how many computers a purchase covers, owned, downloaded and downloading.", items: ["type": "object"]),
            CommandField("signed_in", "boolean", "This Mac is signed in to Screens Cloud, which more Bibles need."),
            CommandField("issue", "string", "The last problem getting Bibles.", required: false),
        ])
        store.registerNativeTool(name: "get_bibles", description: "List the Bibles the Bible menu shows: every Bible from Screens Cloud, bought or free, and whether each is downloaded to this Mac. The King James Version is free. Choose a downloaded one with set_bible_setup translation.",
                                 inputs: CommandField.structure([]), outputSchema: list, readOnly: true) { [self] _ in statusRecord }
        store.registerNativeAsyncTool(name: "refresh_bibles", description: "Read the list of Bibles from Screens Cloud again, as opening the Bible page does.",
                                      inputs: CommandField.structure([]), outputSchema: list) { [self] _ in try await refresh(); return statusRecord }
        store.registerNativeAsyncTool(name: "buy_bible", description: "Buy a Bible for the organization, as Buy… in the Bible menu does: opens the payment page in the browser for one that costs money. A free Bible, or one already bought, is downloaded to this Mac instead. Only an owner of the organization can buy.",
                                      inputs: CommandField.structure([id]), outputSchema: CommandField.structure([
                                        CommandField("opened", "string", "The payment page that opened.", required: false),
                                        CommandField("owned", "boolean", "The organization owns it now."),
                                        CommandField("downloaded", "boolean", "It is on this Mac now.", required: false)])) { [self] args in
            try await buy(CommandValues(raw: args).string("bible_id"))
        }
        store.registerNativeAsyncTool(name: "download_bible", description: "Download a Bible the organization owns, or a free one, to this Mac, as choosing it in the Bible menu does. It works without the internet afterwards. Each purchase covers a number of computers.",
                                      inputs: CommandField.structure([id, CommandField("use", "boolean", "Use it for Bible slides once it's here. Defaults to true.", required: false)]),
                                      outputSchema: PresentationCommands.ack) { [self, weak store] args in
            let values = CommandValues(raw: args), bible = try values.string("bible_id")
            try await download(bible)
            if (args["use"] as? Bool ?? true), let store { try store.perform("set_bible_setup", ["translation": bible]) }
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "remove_bible", description: "Take a downloaded Bible off this Mac, as Remove from This Mac in the Bible menu does, giving its place back so another computer can download it. The organization still owns it.",
                                      inputs: CommandField.structure([id]), outputSchema: PresentationCommands.ack) { [self, weak store] args in
            guard let store else { throw StudioError("The service is unavailable.") }
            try await remove(CommandValues(raw: args).string("bible_id"), in: store)
            return ["ok": true]
        }
    }
}
