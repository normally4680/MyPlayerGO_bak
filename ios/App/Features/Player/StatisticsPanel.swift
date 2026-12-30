import PlayerEngine
import SwiftUI

/// What really happens, once a second; never more than the engine knows.
/// It can be moved and closes with its own button.
struct StatisticsPanel: View {
    let ui: PlayerUI
    let metrics: PlayerMetrics
    @Environment(PlayerSession.self) private var session
    @GestureState private var moving = CGSize.zero
    @State private var size = CGSize.zero

    var body: some View {
        ZStack(alignment: .topLeading) {
            if ui.showsStatistics {
                panel
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                    .offset(place(moving))
                    .gesture(DragGesture().updating($moving) { v, s, _ in s = v.translation }.onEnded { v in ui.statisticsPlace = place(v.translation); })
                    .blurFade()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func place(_ d: CGSize) -> CGSize {
        let at = ui.statisticsPlace ?? CGSize(width: metrics.leading, height: metrics.top + 54)
        return CGSize(width: min(max(at.width + d.width, 8), max(8, metrics.size.width - size.width - 8)), height: min(max(at.height + d.height, 8), max(8, metrics.size.height - size.height - 8)))
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(verbatim: L("player.stats.title")).font(.system(size: 12, weight: .semibold))
                Spacer()
                Button { withMotion(.fade) { ui.showsStatistics = false } } label: { Icon(.x, size: 15).frame(width: 32, height: 26).contentShape(.rect) }
                    .buttonStyle(PressStyle(scale: 0.88)).accessibilityLabel(L("common.close")).accessibilityIdentifier("player.statistics.close")
            }
            ForEach(Array(PlaybackFacts.statistics(session).enumerated()), id: \.offset) { row($0.element) }
        }
        .foregroundStyle(.white)
        .padding(.leading, 14).padding(.trailing, 8).padding(.top, 6).padding(.bottom, 12)
        .frame(width: min(330, metrics.size.width - 24))
        .playerBed(RoundedRectangle(cornerRadius: 20, style: .continuous), isDense: true)
        .dynamicTypeSize(.large)
        .accessibilityElement(children: .contain).accessibilityIdentifier("player.statistics")
    }

    private func row(_ l: PlaybackFacts.Line) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: l.label).foregroundStyle(.white.opacity(0.55)).fixedSize()
            Spacer(minLength: 0)
            Text(verbatim: l.value).monospacedDigit().multilineTextAlignment(.trailing).foregroundStyle(l.warns ? Color(hex: "#FFB86B") : .white)
        }
        .font(.system(size: 11, weight: .medium)).padding(.trailing, 6)
        .accessibilityElement(children: .combine)
    }
}
