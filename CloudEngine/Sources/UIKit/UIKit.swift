import Foundation

/// How wide the system font's letters are, for deciding how many verses fit on a slide. Nothing is drawn here, so this is
/// all a font is. Fonts a church installed aren't known here, and count as the system font.
public struct UIFont {
    public enum Weight: Int { case regular, medium, semibold, bold, heavy }
    public let size: Double
    public let weight: Weight

    public static func systemFont(ofSize size: Double, weight: Weight) -> UIFont { UIFont(size: size, weight: weight) }

    public var ascent: Double { size * 0.966796875 }
    public var descent: Double { size * 0.2109375 }

    public func width(of letter: Unicode.Scalar) -> Double {
        let widths = Self.widths[weight.rawValue]
        let index = (32..<127).contains(letter.value) ? Int(letter.value) - 32 : Self.others.firstIndex(of: letter).map { $0 + 95 }
        // Any other letter counts as an n, and one that isn't Latin as a full square.
        return Double(index.map { widths[$0] } ?? (letter.value < 0x2000 ? widths[78] : 1000)) * size / 1000
    }

    private static let others: [Unicode.Scalar] = ["’", "‘", "“", "”", "—", "–", "…", "¶"]
    /// In thousandths of the size: the characters from space to ~, then `others`. Measured on macOS 27.
    private static let widths: [[Int]] = [
        /// Regular
        [205, 267, 403, 604, 604, 808, 669, 254, 322, 322, 400, 604, 215, 429, 215, 279, 606, 443, 566, 592, 604, 585, 617, 547, 600, 617,
         215, 215, 604, 604, 604, 489, 875, 635, 604, 686, 679, 552, 528, 707, 699, 225, 495, 601, 524, 831, 699, 731, 578, 731, 599, 593,
         581, 696, 631, 924, 635, 612, 617, 322, 279, 322, 604, 527, 500, 502, 554, 501, 554, 512, 304, 549, 539, 206, 205, 485, 204, 803,
         527, 531, 549, 549, 308, 465, 301, 527, 483, 715, 468, 486, 468, 322, 216, 322, 604, 215, 215, 364, 364, 831, 527, 592, 566],
        /// Medium
        [202, 285, 422, 617, 620, 838, 681, 260, 344, 344, 418, 620, 224, 433, 224, 288, 625, 457, 580, 606, 620, 600, 630, 556, 618, 630,
         224, 224, 620, 620, 620, 506, 879, 656, 617, 696, 686, 560, 535, 714, 710, 239, 518, 620, 531, 842, 705, 739, 592, 739, 614, 607,
         589, 700, 648, 939, 653, 632, 622, 344, 288, 344, 620, 545, 500, 519, 569, 517, 569, 528, 323, 565, 556, 219, 218, 505, 218, 825,
         545, 546, 565, 565, 329, 483, 321, 545, 499, 743, 490, 506, 481, 344, 225, 344, 620, 224, 224, 386, 386, 842, 545, 624, 596],
        /// Semibold
        [200, 298, 436, 626, 631, 860, 690, 264, 360, 360, 431, 631, 231, 436, 231, 294, 638, 467, 589, 616, 632, 610, 639, 563, 631, 639,
         231, 231, 631, 631, 631, 517, 883, 671, 627, 703, 692, 565, 541, 719, 718, 250, 535, 634, 536, 850, 709, 745, 603, 745, 625, 617,
         594, 703, 661, 950, 667, 646, 626, 360, 294, 360, 631, 558, 500, 531, 581, 529, 580, 539, 337, 577, 568, 228, 227, 519, 228, 841,
         558, 557, 577, 577, 343, 497, 335, 558, 512, 763, 506, 520, 491, 360, 232, 360, 631, 231, 231, 403, 403, 850, 558, 648, 617],
        /// Bold
        [198, 316, 456, 638, 647, 890, 702, 270, 382, 382, 449, 647, 241, 441, 241, 303, 656, 480, 603, 630, 647, 625, 652, 572, 649, 652,
         241, 241, 647, 647, 647, 534, 887, 692, 640, 712, 700, 573, 548, 727, 729, 265, 558, 653, 543, 861, 714, 752, 617, 752, 640, 631,
         602, 708, 678, 965, 685, 665, 631, 382, 303, 382, 647, 576, 500, 547, 597, 545, 595, 555, 356, 593, 584, 241, 240, 538, 242, 863,
         576, 573, 593, 593, 364, 515, 355, 576, 528, 790, 528, 539, 505, 382, 242, 382, 647, 241, 241, 426, 426, 861, 576, 680, 646],
        /// Heavy
        [194, 343, 483, 657, 670, 934, 719, 279, 414, 414, 475, 670, 255, 447, 255, 315, 682, 500, 623, 650, 670, 646, 671, 585, 675, 671,
         255, 255, 670, 670, 670, 557, 894, 722, 658, 726, 711, 584, 559, 738, 746, 286, 591, 681, 553, 877, 722, 764, 639, 763, 662, 651,
         612, 714, 703, 987, 712, 693, 638, 414, 315, 414, 670, 602, 500, 571, 620, 568, 618, 578, 383, 617, 608, 259, 259, 566, 262, 895,
         602, 595, 617, 616, 393, 541, 384, 602, 552, 830, 559, 567, 525, 414, 256, 414, 670, 255, 255, 458, 458, 877, 602, 728, 688]
    ]
}

public final class NSMutableParagraphStyle {
    public var lineSpacing = 0.0
    public init() {}
}

extension NSAttributedString.Key {
    public static let font = NSAttributedString.Key("NSFont")
    public static let paragraphStyle = NSAttributedString.Key("NSParagraphStyle")
    public static let kern = NSAttributedString.Key("NSKern")
}
