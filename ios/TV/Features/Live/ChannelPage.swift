import SwiftUI

/// A channel's programmes, from the one on now to tomorrow; the one with the
/// focus is told at the left.
struct ChannelPage: View {
    let channel: API.ChannelView
    @Environment(PlayerSession.self) private var session
    @Environment(Router.self) private var router
    @State private var shown: API.Programme?
    private let store = LiveStore.shared

    var body: some View {
        let guide = store.guide(of: channel.id), on = store.isFavorite(channel.id)
        SettingsFrame(channel.name, .icon(.tv), isLong: true) { side } rows: {
            SetSection {
                Button { session.watch(channel) } label: { row(.play, L("live.watch")) }.accessibilityIdentifier("channel.play")
                Button { store.toggleFavorite(channel) } label: { row(on ? .heartMinus : .heart, L(on ? "iptv.menu.unfavorite" : "iptv.menu.favorite")) }.accessibilityIdentifier("channel.favorite")
            }
            if let all = guide.programmes {
                let days = GuideDay.of(all, from: store.now)
                if days.isEmpty { Text(L("iptv.noGuide")).foregroundStyle(.ink3) }
                ForEach(days) { d in SetSection(d.title) { ForEach(d.programmes, id: \.start) { p in ProgrammeRow(programme: p, now: store.now, shown: $shown) { open(p) } } } }
            }
        }
        .whenOpen { await guide.load() }
        .whenOpen { await store.run() }
    }

    private func row(_ icon: IconName, _ title: String) -> some View { HStack(spacing: 24) { Icon(icon, size: 34); Text(verbatim: title); Spacer(minLength: 0) } }
    private func open(_ p: API.Programme) { if p.isOn(at: store.now) { session.watch(channel) } else { router.push(.live(.programme(channel, p))) } }

    private var side: some View {
        let p = shown ?? channel.onAir(at: store.now).now
        return VStack(alignment: .leading, spacing: 36) {
            LogoTile(address: channel.logo, radius: Measure.radius, pad: 0.2).frame(width: 340, height: 191)
            ProgrammeWords(programme: p, now: store.now, lines: 7).id(p?.start).transition(.opacity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .motion(.fade, value: p?.start)
    }
}

private struct ProgrammeRow: View {
    let programme: API.Programme
    let now: Date
    @Binding var shown: API.Programme?
    let action: () -> Void
    @FocusState private var isOn: Bool
    var body: some View {
        let on = programme.isOn(at: now)
        Button(action: action) {
            HStack(spacing: 28) {
                Text(verbatim: LiveTime.clock(programme.start)).monospacedDigit().foregroundStyle(.secondary).frame(width: 100, alignment: .leading)
                Text(verbatim: programme.title).fontWeight(on ? .semibold : .regular).lineLimit(1)
                Spacer(minLength: 0)
                if on { Text(L("live.onNow")).font(.tvDetail).foregroundStyle(.secondary) }
            }
        }
        .focused($isOn).onChange(of: isOn) { _, f in if f { shown = programme } }
        .accessibilityIdentifier(on ? "programme.now" : "programme")
    }
}

/// Title, when it is, what it is about.
struct ProgrammeWords: View {
    let programme: API.Programme?
    let now: Date
    let lines: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: programme?.title ?? L("iptv.noGuide")).font(.system(size: 44, weight: .bold)).foregroundStyle(.white.opacity(programme == nil ? 0.5 : 1)).lineLimit(2).minimumScaleFactor(0.8)
            if let p = programme {
                HStack(spacing: 24) {
                    Text(verbatim: LiveTime.day(Date(ms: max(p.start, now.ms))) + "  " + p.times)
                    Text(verbatim: p.isOn(at: now) ? L("iptv.minutesLeft", ["min": p.minutesLeft(at: now)]) : L("live.minutes", ["min": (p.stop - p.start) / 60000]))
                }
                .font(.tvFacts).monospacedDigit().foregroundStyle(.white.opacity(0.75))
                if p.isOn(at: now) { SeenLine(value: p.part(at: now)).frame(width: 420) }
                if !p.desc.isEmpty { Text(verbatim: p.desc).font(.tvBody).lineSpacing(5).foregroundStyle(.white.opacity(0.62)).lineLimit(lines).padding(.top, 4) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One programme with all that is said about it.
struct ProgrammePage: View {
    let channel: API.ChannelView
    let programme: API.Programme
    @Environment(PlayerSession.self) private var session
    @Environment(Router.self) private var router

    var body: some View {
        HStack(alignment: .center, spacing: 90) {
            LogoTile(address: channel.logo, radius: 24, pad: 0.2).frame(width: 620, height: 349)
            VStack(alignment: .leading, spacing: 30) {
                Text(verbatim: channel.name).font(.tvFacts).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                ProgrammeWords(programme: programme, now: LiveStore.shared.now, lines: 12)
                HStack(spacing: 32) {
                    Button { session.watch(channel) } label: { Label(L("live.watch"), icon: .play) }.accessibilityIdentifier("programme.watch")
                    Button { router.push(.live(.channel(channel))) } label: { Label(L("live.channelGuide"), icon: .calendarDays) }
                }
                .padding(.top, 20)
            }
        }
        .padding(.horizontal, Measure.side)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opened()
    }
}
