import CoreGraphics

/// The three shapes of artwork.
enum CardShape {
    case poster, thumb, square
    var aspect: CGFloat { self == .poster ? 2 / 3 : self == .thumb ? 16 / 9 : 1 }
}
