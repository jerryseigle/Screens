import CryptoKit
import Foundation

/// The files of NVIDIA's speech model: where they come from, where this computer keeps them, and downloading and
/// removing them. They are too large to put inside Screens, and this way a better model needs no new Screens.
enum NemotronFiles {
    struct File: Sendable { let from: String, name: String, bytes: Int64, sha256: String }

    /// One exact version, so what was tested is what every computer gets.
    private static let home = URL(string: "https://huggingface.co/FluidInference/nemotron-speech-streaming-en-0.6b-coreml/resolve/0651794847e50f9687bcaa096c3f8ec696ac6fc4/")!
    private static let encoder = "encoder-v2/560ms/encoder_int8_v2.mlmodelc/", decoder = "nemotron_coreml_560ms/decoder_joint.mlmodelc/"
    static let files = [
        File(from: "nemotron_coreml_560ms/tokenizer.json", name: "tokenizer.json", bytes: 18_374, sha256: "a87b5b8a0e0a989fa7db3121f279ce6af70e337feb55ab553b8d0658db70b9d3"),
        File(from: decoder + "analytics/coremldata.bin", name: "decoder.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "d46ecf790a728d91b8962ec62e597980e288e66c775e45429bf734b54c658ffc"),
        File(from: decoder + "coremldata.bin", name: "decoder.mlmodelc/coremldata.bin", bytes: 514, sha256: "d9a7f7cfece967a69dca59b3fc3cc7d1ecff93ad2815ac3ba6b47e057db22172"),
        File(from: decoder + "model.mil", name: "decoder.mlmodelc/model.mil", bytes: 17_146, sha256: "517bb31cf87eb8aa80adaa8c3fee2df0fd7d7dd0c8791e615c5023886c39d572"),
        File(from: decoder + "weights/weight.bin", name: "decoder.mlmodelc/weights/weight.bin", bytes: 17_876_866, sha256: "96cac67a1352e45a2418284779dbd5efe5865159b7b92f328247e5ed31485f52"),
        File(from: encoder + "analytics/coremldata.bin", name: "encoder.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "ef51dbab5c6ce310ce1a537538a4df6b88f13ad5c45c0acaddca055503896daa"),
        File(from: encoder + "coremldata.bin", name: "encoder.mlmodelc/coremldata.bin", bytes: 608, sha256: "864a357ae2eb7d6b38ced73d5f23c908096a256516afa498c6730778767ec404"),
        File(from: encoder + "model.mil", name: "encoder.mlmodelc/model.mil", bytes: 982_983, sha256: "a41de82c2bf695dfe83c63a87eb6892c52f09321c8bbca7838f23dfcae861b17"),
        File(from: encoder + "weights/weight.bin", name: "encoder.mlmodelc/weights/weight.bin", bytes: 589_057_600, sha256: "8ced31411f7903eaec52de85e94c7847228f3e44028d8f0040800e5603943a40")
    ]
    static let bytes = files.reduce(0) { $0 + $1.bytes }
    static var size: String { "\(Int((Double(bytes) / 1_000_000).rounded())) MB" }

    static var folder: URL {
        BundleMigration.libraryFolder(in: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
            .appendingPathComponent("Speech").appendingPathComponent("nemotron-560ms")
    }

    /// The model runs on the Neural Engine, which only Apple silicon has, and it knows only English.
    static var fitsThisComputer: Bool {
        #if arch(arm64)
        true
        #else
        false
        #endif
    }
    static func knows(_ language: String) -> Bool { language.lowercased().hasPrefix("en") }

    /// Each file is checked against its fingerprint before it is put in place, so being there at full size is enough here.
    static var isComplete: Bool { files.allSatisfy(isThere) }
    private static func isThere(_ file: File) -> Bool {
        let path = folder.appendingPathComponent(file.name).path
        return (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value == file.bytes
    }

    /// Downloads what is missing. A file that already arrived is kept, so trying again goes on from there. Unless
    /// `anyConnection`, it stays off a phone's data, a hotspot and Low Data Mode.
    @MainActor static func download(anyConnection: Bool, _ progress: @escaping @MainActor (Double) -> Void) async throws {
        let missing = files.filter { !isThere($0) }
        var done = bytes - missing.reduce(0) { $0 + $1.bytes }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // They can always be downloaded again, so they stay out of the computer's backups.
        var kept = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? kept.setResourceValues(values)
        let room = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if let room, room < (bytes - done) * 2 { throw StudioError("There isn't enough room on this \(SystemWords.device). Free about \(ByteCountFormatter.string(fromByteCount: (bytes - done) * 2, countStyle: .file)) and try again.") }
        for file in missing {
            try Task.checkCancellation()
            let before = done
            let arrived = try await SpeechFileDownload().run(home.appendingPathComponent(file.from), anyConnection: anyConnection) { written in
                Task { @MainActor in progress(Double(before + min(written, file.bytes)) / Double(bytes)) }
            }
            defer { try? FileManager.default.removeItem(at: arrived) }
            guard try await fingerprint(arrived) == file.sha256 else { throw StudioError("The download was damaged on the way. Try again.") }
            let place = folder.appendingPathComponent(file.name)
            try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: place)
            try FileManager.default.moveItem(at: arrived, to: place)
            done += file.bytes
            progress(Double(done) / Double(bytes))
        }
    }

    static func remove() throws {
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.removeItem(at: folder)
    }

    private static func fingerprint(_ url: URL) async throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let part = try file.read(upToCount: 4 << 20), !part.isEmpty { hash.update(data: part) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// One file downloaded to a temporary place, saying how much has arrived.
private final class SpeechFileDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var waiting: CheckedContinuation<URL, Error>?
    private var arrived: Result<URL, Error>?
    private var progress: (@Sendable (Int64) -> Void)?
    private var task: URLSessionDownloadTask?

    func run(_ url: URL, anyConnection: Bool, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        self.progress = progress
        let connection = URLSessionConfiguration.ephemeral
        connection.allowsExpensiveNetworkAccess = anyConnection
        connection.allowsConstrainedNetworkAccess = anyConnection
        let session = URLSession(configuration: connection, delegate: self, delegateQueue: nil), task = session.downloadTask(with: url)
        self.task = task
        defer { session.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiting = $0; task.resume() }
        } onCancel: { task.cancel() }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        progress?(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The system deletes its copy when this returns.
        arrived = Result {
            guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else { throw StudioError("The download isn't available right now. Try again later.") }
            let place = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: location, to: place)
            return place
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let limited = [.expensive, .constrained].contains((error as? URLError)?.networkUnavailableReason)
        waiting?.resume(with: error.map { .failure(limited ? StudioError("This connection may charge for data. Connect to Wi-Fi, or press Try again to use it anyway.") : $0) } ?? arrived ?? .failure(StudioError("The download stopped. Try again.")))
        waiting = nil
    }
}
