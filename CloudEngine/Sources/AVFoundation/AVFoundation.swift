import Foundation

/// Video is played by computers, which check it again when it reaches them. Here a file only has to look like an MP4 or
/// MOV, which begin with a box named ftyp, or in old movies moov, mdat, wide or free.
public final class AVURLAsset {
    public enum MediaType { case video }
    public struct Duration { public let seconds: Double }
    public let isPlayable: Bool
    public let duration: Duration

    public init(url: URL) {
        let start = (try? FileHandle(forReadingFrom: url).read(upToCount: 12)) ?? Data()
        let name = start.count == 12 ? String(decoding: start[4..<8], as: UTF8.self) : ""
        isPlayable = ["ftyp", "moov", "mdat", "wide", "free"].contains(name)
        duration = Duration(seconds: isPlayable ? 1 : 0)
    }

    public func tracks(withMediaType type: MediaType) -> [Int] { isPlayable ? [0] : [] }
}
