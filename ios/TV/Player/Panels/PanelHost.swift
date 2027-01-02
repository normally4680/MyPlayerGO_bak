import PlayerEngine
import SwiftUI

extension PlayerPanel {
    /// Those with much to read are wider.
    var width: CGFloat { switch self { case .information, .onlineSubtitles, .danmakuSearch, .danmakuEpisodes, .list, .channels, .shot: 820; default: 560 } }

    /// These put the focus on what is chosen now; the others on their first row.
    var findsItsRow: Bool { switch self { case .subtitles, .audio, .speed, .list, .channels, .translationLanguage, .danmakuEpisodes, .discTitles: true; default: false } }

    var title: String {
        switch self {
        case .subtitles: L("player.cards.subtitle")
        case .secondSubtitle: L("pl.second")
        case .subtitleStyle: L("player.subStyle.title")
        case .subtitleFont: L("player.subStyle.font")
        case .onlineSubtitles: L("onlineSubs.title")
        case .translation: L("subTrans.title")
        case .translationLanguage: L("subTrans.target")
        case .audio: L("player.cards.audio")
        case .speed: L("player.cards.speed")
        case .list: L("pl.episodes")
        case .channels: L("iptv.player.channels")
        case .danmaku: L("danmaku.title")
        case .danmakuStyle: L("danmaku.style")
        case .danmakuSearch: L("danmaku.change")
        case .danmakuEpisodes(let a): a.title
        case .danmakuServer: L("danmaku.server")
        case .more: L("common.more")
        case .sleep: L("pl.sleep")
        case .information: L("player.cards.info")
        case .discTitles: L("pl.discTitle")
        case .fel: L("pl.fel.title")
        case .shot: L("player.screenshot")
        }
    }
}

/// The open panel, a card at the lower right. The film stays in sight, and a
/// choice takes effect at once.
struct PanelHost: View {
    let remote: PlayerRemote
    /// How high the rows of each are; of one that isn't measured yet, the one before.
    @State private var heights: [PlayerPanel: CGFloat] = [:]
    @State private var height: CGFloat = 420

    private var most: CGFloat { 1080 - Controls.panel(remote) - 200 }

    var body: some View {
        ZStack {
            if let p = remote.panel {
                // One card for all of them: what leads on changes its size and what is in it.
                let h = heights[p].map { min($0, most) } ?? height
                ZStack(alignment: .topLeading) {
                    PanelPage(title: p == .list ? remote.session.queue.listTitle : p.title, width: p.width, findsItsRow: p.findsItsRow, most: most) { heights[p] = $0 } content: { content(p) }
                        .id(p)
                        .environment(remote)
                        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.07)), removal: .opacity.animation(.easeOut(duration: 0.07))))
                        .accessibilityElement(children: .contain).accessibilityIdentifier("player.panel")
                }
                .frame(width: p.width, height: PanelPage<EmptyView>.head + h, alignment: .topLeading)
                .clipShape(.rect(cornerRadius: 40, style: .continuous))
                .playerBed(.rect(cornerRadius: 40, style: .continuous))
                .transition(springing)
            }
        }
        .onChange(of: remote.panel) { old, now in
            if let old, let h = heights[old] { height = min(h, most) }
            if now == nil { heights = [:] }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .padding(.trailing, Measure.side).padding(.bottom, Controls.panel(remote))
        // Around where it stands, not only around the card: its size and its place go
        // together, and the edge at the right stays where it is.
        .animation(Motion.isReduced ? .easeOut(duration: 0.16) : .spring(duration: 0.34, bounce: 0.24), value: remote.panel == nil)
        .animation(Motion.isReduced ? nil : .spring(duration: 0.3, bounce: 0.06), value: remote.panel)
        .animation(Motion.isReduced ? nil : .spring(duration: 0.3, bounce: 0.06), value: heights)
    }

    /// Out of its button and back into it, as the system's menus.
    private var springing: AnyTransition {
        guard !Motion.isReduced, let p = remote.panels.first else { return .opacity }
        let right = 1920 - Measure.side, middle = remote.opener.flatMap { remote.places[$0] } ?? right - 33
        return .scale(scale: 0.12, anchor: .init(x: min(1, max(0, 1 - (right - middle) / p.width)), y: 1)).combined(with: .opacity)
    }

    @ViewBuilder private func content(_ p: PlayerPanel) -> some View {
        switch p {
        case .subtitles: SubtitlePanel(remote: remote)
        case .secondSubtitle: SecondSubtitlePanel(remote: remote)
        case .subtitleStyle: SubtitleStylePanel(remote: remote)
        case .subtitleFont: SubtitleFontPanel()
        case .onlineSubtitles: OnlineSubtitlePanel()
        case .translation: TranslationPanel(remote: remote)
        case .translationLanguage: TranslationLanguagePanel(remote: remote)
        case .audio: AudioPanel()
        case .speed: SpeedPanel()
        case .list: ListPanel(remote: remote)
        case .channels: ChannelPanel(remote: remote)
        case .danmaku: DanmakuPanel(remote: remote)
        case .danmakuStyle: DanmakuStylePanel()
        case .danmakuSearch: DanmakuSearchPanel(remote: remote)
        case .danmakuEpisodes(let a): DanmakuEpisodePanel(remote: remote, anime: a)
        case .danmakuServer: DanmakuServerPanel(remote: remote)
        case .more: MorePanel(remote: remote)
        case .sleep: SleepPanel(remote: remote)
        case .information: InformationPanel()
        case .discTitles: DiscTitlePanel(remote: remote)
        case .fel: FelPanel()
        case .shot: ShotPanel(remote: remote)
        }
    }
}

/// A title and rows; the card around them is the host's.
struct PanelPage<Content: View>: View {
    /// The title with what is above and below it.
    static var head: CGFloat { 62 }
    let title: String
    let width: CGFloat
    let findsItsRow: Bool
    let most: CGFloat
    let measured: (CGFloat) -> Void
    @ViewBuilder let content: Content
    @Namespace private var space
    @Environment(\.resetFocus) private var resetFocus
    @Environment(PlayerRemote.self) private var remote
    @State private var height: CGFloat = 0
    @FocusState private var isIn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: title).font(.system(size: 24, weight: .semibold)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                .padding(.horizontal, 40).padding(.top, 24).frame(height: Self.head, alignment: .top).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(spacing: 4) { content }
                    .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 18)
                    .frame(maxWidth: .infinity)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { height = $0; measured($0) }
            }
            .scrollIndicators(.hidden)
            .frame(height: height == 0 ? most : min(height, most))
        }
        .frame(width: width)
        .focusScope(space)
        .focused($isIn)
        .task {
            guard !findsItsRow, remote.cameFrom == nil else { return }
            // The button it came out of lets go of the focus a moment later.
            for _ in 0..<12 where !isIn { resetFocus(in: space); isIn = true; try? await Task.sleep(for: .milliseconds(40)) }
        }
    }
}
