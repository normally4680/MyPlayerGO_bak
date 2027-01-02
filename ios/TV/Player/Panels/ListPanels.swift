import PlayerEngine
import SwiftUI

/// The other episodes or files, with how far they were seen.
struct ListPanel: View {
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session
    @Environment(AppModel.self) private var model
    @FocusState private var focus: Int?

    var body: some View {
        let q = session.queue
        PanelScroller(to: q.index, focus: $focus) {
            ForEach(Array(q.items.enumerated()), id: \.offset) { n, i in
                let on = n == q.index, seen = on ? 0 : model.seen(i)
                Button { guard !on else { remote.closePanels(); return }; remote.closePanels(); remote.hide(); session.play(fromQueue: i) } label: {
                    HStack(spacing: 24) {
                        if !q.isPlain {
                            RemoteImage(i.backdropUrl.isEmpty ? i.posterUrl : i.backdropUrl, icon: .tv, adapts: true).frame(width: 176, height: 99).clipShape(.rect(cornerRadius: 12, style: .continuous))
                                .overlay(alignment: .bottom) { if seen > 0 { SeenLine(value: seen).padding(10) } }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: i.rawName ?? i.listTitle).font(.system(size: 28, weight: on ? .semibold : .medium)).lineLimit(2)
                            if !i.listDetail.isEmpty { Text(verbatim: i.listDetail).font(.tvDetail).monospacedDigit().opacity(0.62) }
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        // Files without pictures have it at the end of their line.
                        if q.isPlain, seen > 0 { Capsule().opacity(0.25).overlay(alignment: .leading) { Capsule().frame(width: 130 * seen) }.frame(width: 130, height: 6) }
                        if on { Icon(.audioLines, size: 32) } else if i.watched || model.isWatched(i) { Icon(.check, size: 30).opacity(0.6).accessibilityElement().accessibilityLabel(L("kit.watched")) }
                    }
                }
                .buttonStyle(PanelRowStyle()).focused($focus, equals: n).id(n)
                .accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityIdentifier("player.list.\(n)")
            }
        }
    }
}

/// Opens at the one that plays.
struct PanelScroller<ID: Hashable, Content: View>: View {
    let to: ID
    var focus: FocusState<ID?>.Binding
    @ViewBuilder let content: Content
    var body: some View {
        ScrollViewReader { r in
            LazyVStack(spacing: 4) { content }.task {
                // A row far down isn't made before it was scrolled to.
                for _ in 0..<6 {
                    r.scrollTo(to, anchor: .center)
                    focus.wrappedValue = to
                    try? await Task.sleep(for: .milliseconds(80))
                    if focus.wrappedValue == to || Task.isCancelled { return }
                }
            }
        }
    }
}

/// The channels of the list being watched, with what is on.
struct ChannelPanel: View {
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session
    @State private var list: [API.ChannelView]?
    @FocusState private var focus: String?

    var body: some View {
        let now = session.request?.channelId ?? ""
        ZStack {
            if let list {
                PanelScroller(to: now, focus: $focus) {
                    ForEach(list) { c in
                        Button { remote.closePanels(); if c.id != now { session.playChannel(c.asChannel, group: "\u{0}keep"); remote.show() } } label: { ChannelRow(channel: c, isOn: c.id == now) }
                            .buttonStyle(PanelRowStyle()).focused($focus, equals: c.id).id(c.id)
                            .accessibilityElement(children: .combine).accessibilityAddTraits(c.id == now ? [.isButton, .isSelected] : .isButton).accessibilityIdentifier("player.channel.\(c.number)")
                    }
                }
                .transition(.opacity)
            } else { PanelNote(text: L("player.loading"), isBusy: true) }
        }
        .task { let l = (try? await Backend.shared.iptvContextChannels()) ?? []; withMotion(.layout) { list = l } }
    }
}

private struct ChannelRow: View {
    let channel: API.ChannelView
    let isOn: Bool
    var body: some View {
        HStack(spacing: 22) {
            Text(verbatim: "\(channel.number)").font(.system(size: 25, weight: .semibold)).monospacedDigit().opacity(0.55).frame(width: 56, alignment: .trailing)
            RemoteImage(channel.logo, icon: .tv, mode: .fit).padding(8).frame(width: 104, height: 62).background(Color(white: 0.2), in: .rect(cornerRadius: 12)).clipShape(.rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: channel.name).font(.system(size: 28, weight: .semibold)).lineLimit(1)
                Text(verbatim: channel.now?.title ?? L("iptv.noGuide")).font(.tvDetail).opacity(0.62).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let p = channel.now { OnAirLine(programme: p).frame(width: 90) }
            if isOn { Icon(.audioLines, size: 30) }
        }
    }
}

/// How far a programme is, in the colour around it.
struct OnAirLine: View {
    let programme: API.Programme
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { t in
            let ms = t.date.timeIntervalSince1970 * 1000, all = Double(programme.stop - programme.start), part = all > 0 ? min(1, max(0, (ms - Double(programme.start)) / all)) : 0
            GeometryReader { g in Capsule().opacity(0.25).overlay(alignment: .leading) { Capsule().frame(width: g.size.width * part) } }.frame(height: 5)
        }
        .accessibilityHidden(true)
    }
}

struct DiscTitlePanel: View {
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session
    @FocusState private var focus: Int?
    var body: some View {
        let e = session.engine
        ForEach(e.discTitles) { t in
            PanelChoice(title: t.listTitle, details: [PlayerText.time(t.duration)], isOn: t.id == e.selectedDiscTitle) { e.selectDiscTitle(t.id); remote.closePanels() }.focused($focus, equals: t.id).accessibilityIdentifier("player.disc.\(t.id)")
        }
        .onAppear { focus = e.selectedDiscTitle }
    }
}
