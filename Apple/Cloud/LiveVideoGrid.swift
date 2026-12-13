import CoreGraphics
import Foundation
import ImageIO

/// Where each video input sits in the one small picture sent to a Mac that is running this one. Both Macs work it out
/// from the same list, so the watching Mac can cut each input back out. Sending one picture costs the same however
/// many cameras there are.
enum LiveVideoGrid {
    static let size = CGSize(width: 1280, height: 720)
    static let picturesPerSecond = 10.0
    /// An input's newest picture. The checks use their own, so they need no camera.
    @MainActor static var frame: (VideoInput) -> CGImage? = {
        $0.source.kind == .camera ? VideoInputs.shared.frame(for: $0.source.id) : LiveSources.shared.frame(for: $0.source.fillID)
    }

    /// Each input's place, from the top left. An enlarged input takes most of the picture, with the rest along its
    /// right side and bottom.
    static func places(_ inputs: [String], enlarged: String?) -> [String: CGRect] {
        guard !inputs.isEmpty else { return [:] }
        var places: [String: CGRect] = [:]
        if let enlarged, inputs.contains(enlarged), inputs.count > 1 {
            places[enlarged] = CGRect(x: 0, y: 0, width: 960, height: 540)
            let small = CGSize(width: 320, height: 180)
            let corners = (0..<3).map { CGPoint(x: 960, y: 180 * $0) } + (0..<4).map { CGPoint(x: 320 * $0, y: 540) }
            // With more than eight inputs, those without room show their name until this one is made small again.
            for (input, corner) in zip(inputs.filter { $0 != enlarged }, corners) { places[input] = CGRect(origin: corner, size: small) }
            return places
        }
        let columns = Int(Double(inputs.count).squareRoot().rounded(.up))
        let cell = CGSize(width: (size.width / CGFloat(columns)).rounded(.down), height: (size.height / CGFloat(columns)).rounded(.down))
        for (index, input) in inputs.enumerated() {
            places[input] = CGRect(x: CGFloat(index % columns) * cell.width, y: CGFloat(index / columns) * cell.height, width: cell.width, height: cell.height)
        }
        return places
    }

    /// Draws every input's newest picture in its place, whole, as a small JPEG.
    @MainActor static func picture(of inputs: [VideoInput], enlarged: String?) -> Data? {
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .low
        let places = places(inputs.map(\.id), enlarged: enlarged)
        for input in inputs {
            guard let place = places[input.id], let frame = frame(input),
                  frame.width > 0, frame.height > 0 else { continue }
            let scale = min(place.width / CGFloat(frame.width), place.height / CGFloat(frame.height))
            let drawn = CGSize(width: CGFloat(frame.width) * scale, height: CGFloat(frame.height) * scale)
            // The picture is drawn from the bottom up; places are from the top down.
            context.draw(frame, in: CGRect(x: place.midX - drawn.width / 2, y: size.height - place.midY - drawn.height / 2, width: drawn.width, height: drawn.height))
        }
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// One input cut back out of a received picture, which may have arrived smaller than it was sent.
    static func cut(_ input: String, from picture: CGImage, inputs: [String], enlarged: String?) -> CGImage? {
        guard let place = places(inputs, enlarged: enlarged)[input] else { return nil }
        let x = CGFloat(picture.width) / size.width, y = CGFloat(picture.height) / size.height
        return picture.cropping(to: CGRect(x: place.minX * x, y: place.minY * y, width: place.width * x, height: place.height * y))
    }
}
