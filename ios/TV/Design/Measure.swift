import SwiftUI

/// Points on a screen of 1920 × 1080; what every page lines up with.
enum Measure {
    /// The page's margin at the sides, where titles, words and first cards begin.
    static let side: CGFloat = 80
    /// Between the cards of a row, and between rows.
    static let gap: CGFloat = 40, rows: CGFloat = 56
    /// Below the last row.
    static let bottom: CGFloat = 90
    static let radius: CGFloat = 16

    /// The width of a card: six posters or covers, five wide ones side by side, the next one looking in.
    static func width(_ s: CardShape) -> CGFloat { switch s { case .poster, .square: 260; case .thumb: 320 } }
    /// Episodes and stills on a page about one work: four side by side.
    static let wide: CGFloat = 410
}

/// From three metres away: larger than the system's lists, few sizes.
extension Font {
    static let tvTitle = Font.system(size: 76, weight: .bold)
    static let tvPage = Font.system(size: 56, weight: .bold)
    static let tvRow = Font.system(size: 31, weight: .semibold)
    static let tvBody = Font.system(size: 29, weight: .regular)
    static let tvFacts = Font.system(size: 27, weight: .medium)
    static let tvCard = Font.system(size: 25, weight: .medium)
    static let tvDetail = Font.system(size: 23, weight: .regular)
}
