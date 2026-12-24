import CoreFoundation
import Foundation

/// Reads just enough of a JPEG or PNG to say whether it is whole and how large it is, as Screens checks before keeping
/// an image. It draws nothing.
public final class CGImageSource {
    let type: String
    let width: Int
    let height: Int
    let complete: Bool

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        func number(_ at: Int, _ count: Int) -> Int { bytes[at..<at + count].reduce(0) { $0 << 8 | Int($1) } }
        if bytes.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) {
            // PNG: chunks of a length, a name, data and a check, from IHDR to IEND.
            guard bytes.count >= 33, Array(bytes[12..<16]) == Array("IHDR".utf8) else { return nil }
            (type, width, height) = ("public.png", number(16, 4), number(20, 4))
            var at = 8, ended = false, drawn = false
            while at + 12 <= bytes.count, !ended {
                let length = number(at, 4), name = Array(bytes[at + 4..<at + 8])
                guard length <= bytes.count - at - 12 else { break }
                if name == Array("IDAT".utf8) { drawn = true }
                ended = name == Array("IEND".utf8)
                at += length + 12
            }
            complete = ended && drawn
        } else if bytes.starts(with: [0xff, 0xd8, 0xff]) {
            // JPEG: segments until the frame header, which has the size. The picture ends with an end marker.
            var at = 2, size: (Int, Int)?
            while at + 9 < bytes.count, size == nil {
                guard bytes[at] == 0xff else { return nil }
                let marker = bytes[at + 1]
                if marker == 0xff { at += 1; continue }
                if (0xc0...0xcf).contains(marker), ![0xc4, 0xc8, 0xcc].contains(marker) { size = (number(at + 7, 2), number(at + 5, 2)) }
                else if marker == 0xda || marker == 0xd9 { return nil }
                at += 2 + number(at + 2, 2)
            }
            guard let size else { return nil }
            (type, width, height) = ("public.jpeg", size.0, size.1)
            complete = bytes.count > at && bytes[max(at, 2)...].indices.dropLast().contains { bytes[$0] == 0xff && bytes[$0 + 1] == 0xd9 }
        } else { return nil }
    }
}

public enum CGImageSourceStatus { case statusComplete, statusIncomplete }

public let kCGImagePropertyPixelWidth = "PixelWidth"
public let kCGImagePropertyPixelHeight = "PixelHeight"
public let kCGImageSourceCreateThumbnailFromImageAlways = "always"
public let kCGImageSourceCreateThumbnailWithTransform = "transform"
public let kCGImageSourceThumbnailMaxPixelSize = "size"
public let kCGImageDestinationLossyCompressionQuality = "quality"
public typealias CFString = String
public typealias CFData = Data
public typealias CFURL = URL
public typealias CFDictionary = [String: Any]

public func CGImageSourceCreateWithData(_ data: Data, _ options: [String: Any]?) -> CGImageSource? { CGImageSource(data) }
public func CGImageSourceGetStatus(_ source: CGImageSource) -> CGImageSourceStatus { source.complete ? .statusComplete : .statusIncomplete }
public func CGImageSourceGetStatusAtIndex(_ source: CGImageSource, _ index: Int) -> CGImageSourceStatus { CGImageSourceGetStatus(source) }
public func CGImageSourceGetType(_ source: CGImageSource) -> String? { source.type }
public func CGImageSourceGetCount(_ source: CGImageSource) -> Int { 1 }
public func CGImageSourceCopyPropertiesAtIndex(_ source: CGImageSource, _ index: Int, _ options: [String: Any]?) -> [String: Any]? {
    [kCGImagePropertyPixelWidth: NSNumber(value: source.width), kCGImagePropertyPixelHeight: NSNumber(value: source.height)]
}

/// A drawn picture. There are none here: making one needs a computer.
public final class CGImage {}
public func CGImageSourceCreateThumbnailAtIndex(_ source: CGImageSource, _ index: Int, _ options: [String: Any]?) -> CGImage? {
    source.complete ? CGImage() : nil
}
public func CGImageSourceCreateWithURL(_ url: URL, _ options: [String: Any]?) -> CGImageSource? { nil }
public final class CGImageDestination {}
public func CGImageDestinationCreateWithData(_ data: NSMutableData, _ type: String, _ count: Int, _ options: [String: Any]?) -> CGImageDestination? { nil }
public func CGImageDestinationAddImage(_ destination: CGImageDestination, _ image: CGImage, _ options: [String: Any]?) {}
public func CGImageDestinationFinalize(_ destination: CGImageDestination) -> Bool { false }
