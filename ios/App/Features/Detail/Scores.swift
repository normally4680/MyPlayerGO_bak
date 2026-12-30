import SwiftUI

/// Year and length, and the ratings: below each other on a phone, side by side
/// where there is room.
struct FactsAndScores<C: View>: View {
    let isWide: Bool
    @ViewBuilder let content: C
    var body: some View {
        let l = isWide ? AnyLayout(HStackLayout(spacing: 22)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        l { content }
    }
}

/// The ratings in a line, each behind its source's mark.
struct ScoreLine: View {
    let scores: [Score]
    /// More may come: the line keeps its place.
    let awaits: Bool
    let centered: Bool

    var body: some View {
        ZStack(alignment: centered ? .center : .leading) {
            Color.clear.frame(width: 1, height: scores.isEmpty && !awaits ? 0 : 22)
            Lines(spacing: 18, lineSpacing: 8, centered: centered) {
                ForEach(scores) { s in
                    HStack(spacing: 6) {
                        ScoreMark(source: s.source)
                        Text(verbatim: s.value).font(.system(.callout, design: .rounded, weight: .semibold)).monospacedDigit()
                    }
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(minHeight: 22)
                    .transition(.opacity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(s.source + " " + s.value)
                }
            }
            .accessibilityIdentifier("detail.scores")
        }
    }
}
