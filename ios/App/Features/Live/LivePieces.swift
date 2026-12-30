import SwiftUI

/// How far a programme is: a thin line.
struct NowTrack: View {
    let part: Double
    var body: some View {
        GeometryReader { g in
            Capsule().fill(.controlPressed).overlay(alignment: .leading) { Capsule().fill(.ink1.opacity(0.78)).frame(width: max(3, g.size.width * part)) }
        }
        .frame(height: 3)
        .motion(.layout, value: part)
        .accessibilityHidden(true)
    }
}

/// The sound waves of the channel that plays.
struct PlayingMark: View {
    var size: CGFloat = 20
    let isMoving: Bool
    var body: some View {
        Image(IconName.audioLines.asset(.line)).font(.system(size: size / 1.24, weight: .semibold))
            .symbolEffect(.variableColor.iterative.reversing, options: .repeating, isActive: isMoving && !Motion.isReduced)
            .accessibilityLabel(L("live.onNow"))
    }
}

/// The tile with what lies on it: the channel that plays is marked.
struct ChannelTile: View {
    let channel: API.ChannelView
    let isPlaying: Bool
    var radius: CGFloat = Radius.thumb
    var mark: CGFloat = 22
    @Environment(PlayerSession.self) private var session
    var body: some View {
        LogoTile(address: channel.logo, radius: radius)
            .overlay {
                if isPlaying {
                    ZStack { Color.black.opacity(0.55); PlayingMark(size: mark, isMoving: session.engine.wantsToPlay).foregroundStyle(.white) }
                        .clipShape(.rect(cornerRadius: radius, style: .continuous)).transition(.opacity)
                }
            }
            .motion(.quick, value: isPlaying)
    }
}

private struct NumberText: View {
    let n: Int
    var body: some View { Text(verbatim: "\(n)").font(.system(.caption, weight: .semibold)).monospacedDigit().foregroundStyle(.ink3) }
}

/// A channel in the list: tile, number and name, what is on, what comes next.
struct LiveRow: View {
    let channel: API.ChannelView
    let page: LivePage
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accent) private var accent

    var body: some View {
        let store = page.store, playing = page.session.channelId == channel.id, (now, next) = channel.onAir(at: store.now)
        let large = type.isAccessibilitySize
        HStack(spacing: 14) {
            Button { page.play(channel) } label: {
                HStack(spacing: 14) {
                    if !large { ChannelTile(channel: channel, isPlaying: playing).frame(width: 92, height: 56) }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            if !large { NumberText(n: channel.number) }
                            Text(verbatim: channel.name).font(.system(.body, weight: .semibold)).foregroundStyle(playing ? accent.ink : .ink1).lineLimit(large ? 2 : 1)
                            if store.isFavorite(channel.id) { Icon(.heart, style: .solid, size: 14).foregroundStyle(.ink3).blurFade().accessibilityLabel(L("iptv.favorites")) }
                        }
                        if let now {
                            HStack(spacing: 8) {
                                Text(verbatim: now.title).font(.subheadline).foregroundStyle(.ink2).lineLimit(large ? 2 : 1)
                                Spacer(minLength: 0)
                                if !large { Text(L("iptv.minutesLeft", ["min": now.minutesLeft(at: store.now)])).font(.caption).monospacedDigit().foregroundStyle(.ink3).fixedSize() }
                            }
                            NowTrack(part: now.part(at: store.now)).padding(.vertical, 2)
                        } else { Text(L("iptv.noGuide")).font(.subheadline).foregroundStyle(.ink3) }
                        if let next {
                            HStack(spacing: 6) {
                                Text(verbatim: LiveTime.clock(next.start)).monospacedDigit()
                                Text(verbatim: next.title).lineLimit(1)
                            }
                            .font(.caption).foregroundStyle(.ink3)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle(scale: 0.985))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(playing ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("channel.\(channel.name)")
            if now != nil || next != nil {
                Button { page.sheet = .guide(channel) } label: { Icon(.calendarDays, style: .line, size: 21).foregroundStyle(.ink3).frame(width: 36, height: 44).contentShape(.rect) }
                    .buttonStyle(PressStyle(scale: 0.88))
                    .accessibilityLabel(L("live.channelGuide"))
                    .accessibilityIdentifier("guide.\(channel.name)")
                    .padding(.trailing, -8)
            }
        }
        .motion(.quick, value: store.isFavorite(channel.id))
    }
}

/// A channel on the wall.
struct LiveCard: View {
    let channel: API.ChannelView
    let page: LivePage
    @Environment(\.accent) private var accent

    var body: some View {
        let store = page.store, playing = page.session.channelId == channel.id, (now, next) = channel.onAir(at: store.now)
        Button { page.play(channel) } label: {
            VStack(alignment: .leading, spacing: 8) {
                ChannelTile(channel: channel, isPlaying: playing, radius: Radius.card, mark: 30).aspectRatio(16 / 9, contentMode: .fit)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        NumberText(n: channel.number)
                        Text(verbatim: channel.name).font(.system(.subheadline, weight: .semibold)).foregroundStyle(playing ? accent.ink : .ink1).lineLimit(1)
                        if store.isFavorite(channel.id) { Icon(.heart, style: .solid, size: 13).foregroundStyle(.ink3).blurFade().accessibilityLabel(L("iptv.favorites")) }
                    }
                    Text(verbatim: now?.title ?? L("iptv.noGuide")).font(.footnote).foregroundStyle(now == nil ? .ink3 : .ink2).lineLimit(1)
                    NowTrack(part: now?.part(at: store.now) ?? 0).padding(.vertical, 2).opacity(now == nil ? 0 : 1)
                    HStack(spacing: 6) {
                        if let next {
                            Text(verbatim: LiveTime.clock(next.start)).monospacedDigit()
                            Text(verbatim: next.title).lineLimit(1)
                        } else { Text(verbatim: " ") }
                    }
                    .font(.caption).foregroundStyle(.ink3)
                }
                .padding(.horizontal, 2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(playing ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("channel.\(channel.name)")
        .motion(.quick, value: store.isFavorite(channel.id))
    }
}

/// What can be done with a channel.
struct ChannelMenu: View {
    let channel: API.ChannelView
    let page: LivePage
    var body: some View {
        let on = page.store.isFavorite(channel.id)
        Button { page.play(channel) } label: { Label(L("iptv.menu.play"), icon: .play) }
        Button { page.store.toggleFavorite(channel) } label: { Label(L(on ? "iptv.menu.unfavorite" : "iptv.menu.favorite"), icon: on ? .heartMinus : .heartPlus) }
        Button { page.sheet = .guide(channel) } label: { Label(L("live.channelGuide"), icon: .calendarDays) }
        Button {
            UIPasteboard.general.string = channel.url
            Toast.show(L("iptv.toast.urlCopied"), icon: .check)
        } label: { Label(L("iptv.menu.copyUrl"), icon: .link) }
        if let s = page.store.sources.first(where: { $0.id == channel.sourceId }) {
            Section { Button { page.sheet = .edit(s) } label: { Label(L("iptv.menu.editSource"), icon: .pencil) } }
        }
    }
}
