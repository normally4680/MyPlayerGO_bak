import SwiftUI

/// Views in lines like words, in the middle or leading.
struct Lines: Layout {
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 8
    var centered = false

    nonisolated func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let r = rows(proposal.width ?? .infinity, subviews)
        return CGSize(width: r.map(\.width).max() ?? 0, height: r.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(0, r.count - 1)))
    }
    nonisolated func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for r in rows(bounds.width, subviews) {
            var x = bounds.minX + (centered ? (bounds.width - r.width) / 2 : 0)
            for i in r.items {
                let s = subviews[i].sizeThatFits(.unspecified), w = min(s.width, bounds.width)
                subviews[i].place(at: CGPoint(x: x, y: y + (r.height - s.height) / 2), proposal: ProposedViewSize(width: w, height: nil))
                x += w + spacing
            }
            y += r.height + lineSpacing
        }
    }
    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }
    private nonisolated func rows(_ width: CGFloat, _ views: Subviews) -> [Row] {
        var out: [Row] = [], row = Row()
        for i in views.indices {
            let s = views[i].sizeThatFits(.unspecified), w = min(s.width, width)
            if !row.items.isEmpty, row.width + spacing + w > width + 0.5 { out.append(row); row = Row() }
            row.width += (row.items.isEmpty ? 0 : spacing) + w
            row.height = max(row.height, s.height)
            row.items.append(i)
        }
        if !row.items.isEmpty { out.append(row) }
        return out
    }
}
