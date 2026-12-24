import Foundation
@_exported import UIKit

/// Fonts belong to the computer that shows the slides. Here there are none to list.
public func CTFontManagerCopyAvailableFontFamilyNames() -> [Any] { [] }

public typealias CFString = String
public typealias CFDictionary = [String: Any]
public let kCTFontWeightTrait = "weight"
public let kCTFontFamilyNameAttribute = "family"
public let kCTFontTraitsAttribute = "traits"
public func CTFontDescriptorCreateWithAttributes(_ attributes: CFDictionary) -> CFDictionary { attributes }
public func CTFontCreateWithFontDescriptor(_ descriptor: CFDictionary, _ size: Double, _ matrix: Int?) -> UIFont { .systemFont(ofSize: size, weight: .regular) }

public struct CFRange { public init() {} }
public func CTFramesetterCreateWithAttributedString(_ text: NSAttributedString) -> NSAttributedString { text }

/// The size of words in one font wrapped to a width, line by line as Core Text wraps them.
public func CTFramesetterSuggestFrameSizeWithConstraints(_ text: NSAttributedString, _ range: CFRange, _ attributes: CFDictionary?,
                                                         _ limit: CGSize, _ fit: Int?) -> CGSize {
    guard text.length > 0, let font = text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont else { return .zero }
    let kern = text.attribute(.kern, at: 0, effectiveRange: nil) as? Double ?? 0
    let spacing = (text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSMutableParagraphStyle)?.lineSpacing ?? 0
    let space = font.width(of: " ") + kern
    var lines = 0, widest = 0.0
    for paragraph in text.string.split(separator: "\n", omittingEmptySubsequences: false) {
        var line = 0.0
        lines += 1
        for word in paragraph.split(separator: " ", omittingEmptySubsequences: false) {
            let width = word.unicodeScalars.reduce(0) { $0 + font.width(of: $1) + kern }
            if line > 0, line + width > limit.width { lines += 1; line = 0 }
            line += width
            widest = max(widest, line)
            line += space
        }
    }
    let height = font.ascent.rounded() + font.descent.rounded()
    let tail = font.descent > font.descent.rounded() ? 1.0 : 0
    return CGSize(width: widest, height: Double(lines) * height + Double(lines - 1) * spacing + tail)
}
