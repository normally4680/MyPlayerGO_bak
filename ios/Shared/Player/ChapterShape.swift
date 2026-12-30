import PlayerEngine
import SwiftUI

/// The line, cut at the chapters.
struct ChapterShape: Shape {
    let starts: [Double]
    let width: CGFloat
    /// Half of the gap between two.
    var cut: CGFloat = 1.25
    func path(in r: CGRect) -> Path {
        var p = Path(), from: CGFloat = 0
        for (i, x) in (starts + [1]).enumerated() {
            let to = x * r.width - (i < starts.count ? cut : 0)
            let piece = CGRect(x: from, y: r.minY, width: max(1, to - from), height: r.height)
            let ends = starts.isEmpty ? r.height / 2 : min(r.height / 2, 2.5)
            p.addRoundedRect(in: piece, cornerSize: CGSize(width: ends, height: ends))
            from = x * r.width + cut
        }
        return p
    }
}

extension ChapterShape {
    /// Where the chapters begin, as shares of the film; none when they would be only dust.
    static func starts(_ chapters: [Chapter], total: Double, width: CGFloat) -> [Double] {
        guard chapters.count > 1, total > 0, CGFloat(chapters.count) * 9 < width else { return [] }
        return chapters.map { $0.start / total }.filter { $0 > 0.004 && $0 < 0.996 }
    }
}
