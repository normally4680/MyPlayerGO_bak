import SwiftUI

/// All channels of the list against the time; above it what has the focus.
struct GuideTable: View {
    @Binding var flow: Flow?
    @Environment(PlayerSession.self) private var session
    @Environment(Router.self) private var router
    @State private var shown: GuideGrid.Spot?
    private let store = LiveStore.shared

    var body: some View {
        let spot = shown ?? store.shown.first.map { GuideGrid.Spot(channel: $0, programme: $0.onAir(at: store.now).now) }
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 44) {
                if let s = spot {
                    LogoTile(address: s.channel.logo, radius: Measure.radius, pad: 0.2).frame(width: 320, height: 180).id(s.channel.id).transition(.opacity)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: "\(s.channel.number)  \(s.channel.name)").font(.tvFacts).monospacedDigit().foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                        ProgrammeWords(programme: s.programme, now: store.now, lines: 1).id(s).transition(.opacity)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).frame(height: 206, alignment: .top)
            .padding(.horizontal, Measure.side)
            .motion(.quick, value: spot)
            .accessibilityElement(children: .combine).accessibilityIdentifier("guide.shown")
            GuideGrid(channels: store.shown, list: store.list, now: store.now, playing: session.channelId, isCovered: session.isPresented, favorites: store.favoriteSet, guide: store.guide(of:),
                      focused: { shown = $0 },
                      chosen: { s in if let p = s.programme, !p.isOn(at: store.now) { router.push(.live(.programme(s.channel, p))) } else { session.watch(s.channel) } },
                      menu: menu)
        }
        .onChange(of: store.list) { shown = nil }
    }

    private func menu(_ s: GuideGrid.Spot) -> [UIAction] {
        let c = s.channel, on = store.isFavorite(c.id)
        func item(_ key: String, _ icon: IconName, _ go: @escaping () -> Void) -> UIAction { UIAction(title: L(key), image: UIImage(named: icon.asset())) { _ in go() } }
        var all = [item("iptv.menu.play", .play) { session.watch(c) }]
        if let p = s.programme { all.append(item("sources.details", .info) { router.push(.live(.programme(c, p))) }) }
        all.append(item(on ? "iptv.menu.unfavorite" : "iptv.menu.favorite", on ? .heartMinus : .heartPlus) { store.toggleFavorite(c) })
        all.append(item("live.channelGuide", .calendarDays) { router.push(.live(.channel(c))) })
        if let src = store.sources.first(where: { $0.id == c.sourceId }) { all.append(item("iptv.menu.editSource", .pencil) { flow = .playlist(src) }) }
        return all
    }
}
