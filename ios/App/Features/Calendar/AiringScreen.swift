import SwiftUI

/// A show of the calendar: its picture, story and episodes, and one place to
/// play it from. Another place is a press away.
struct AiringScreen: View {
    @State private var airing: AiringModel
    @State private var web: Web?
    @Environment(Router.self) private var router
    @Environment(PlayerSession.self) private var session

    private struct Web: Identifiable { let id: URL }

    init(item: API.CalendarItem) { _airing = State(initialValue: AiringModel(item)) }

    var body: some View {
        let i = airing.item, art = airing.art, show = airing.show
        DetailPage(title: i.title, backdrop: art?.backdropUrl ?? "", poster: airing.poster, logo: art?.logoUrl ?? "", isLogoSettled: art != nil || show != nil, awaitsArt: art == nil && i.tmdbId > 0, icon: .tv, refresh: { await airing.read() }) { l in
            head(l)
        } content: { l in
            Story(tagline: "", text: art?.overview ?? "", layout: l)
            if let g = art?.genres, !g.isEmpty { ChipFlow(items: g.map { x in .init(name: x) { router.search(x) } }).padding(.horizontal, l.margin) }
            if !airing.error.isEmpty, show == nil { ErrorLine(airing.error).padding(.horizontal, l.margin) }
            if show == nil && airing.error.isEmpty || !airing.episodes.isEmpty {
                VStack(alignment: .leading, spacing: 18) {
                    SectionTitle(L("calendar.episodes")).padding(.horizontal, l.margin)
                    EpisodeList(id: "all", layout: l, isLoading: show == nil, items: airing.episodes.map(Episode.init)) { row($0.value) }
                }
            }
            if let c = show?.cast { PeopleShelf(people: c.enumerated().map { n, p in PersonTile(id: "\(n)/\(p.name)", name: p.name, role: p.role, image: p.imageUrl, route: .person(server: "", id: "", name: p.name)) }, layout: l) }
        }
        .task { await airing.follow() }
        .sheet(item: $web) { SafariPage(url: $0.id).ignoresSafeArea() }
    }

    private struct Episode: Identifiable { let value: API.CalendarEpisode; var id: Int { value.ep } }

    @ViewBuilder private func head(_ l: DetailLayout) -> some View {
        let i = airing.item, center = l.centered, next = airing.next
        FactsAndScores(isWide: l.isWide) {
            FactLine(facts: [i.airs, i.eps > 0 ? L("calendar.epsTotal", ["n": i.eps]) : ""], centered: center)
            ScoreLine(scores: Score.all(own: i.score, from: "Bangumi"), awaits: false, centered: center)
        }
        ActionRow(fills: !l.isWide) {
            if let next {
                let going = !next.seen && next.progress > 0.02
                PlayButton(title: L(going ? "calendar.goOn" : "calendar.play", ["n": next.ep]), progress: going ? next.progress : 0, wide: !l.isWide) { airing.play(next, session) }
            } else {
                HStack(spacing: 9) {
                    if airing.isLooking, airing.error.isEmpty { Spinner(size: 18) }
                    Text(L(airing.isLooking && airing.error.isEmpty ? "calendar.looking" : "calendar.none")).font(.system(.callout, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .foregroundStyle(.white.opacity(0.7)).frame(maxWidth: l.isWide ? nil : .infinity, minHeight: 44).padding(.horizontal, 14)
                .background(.control, in: .capsule).accessibilityIdentifier("airing.none")
            }
        } discs: {
            if let u = airing.show.flatMap({ URL(string: $0.bangumiUrl) }) { RoundButton(.externalLink, L("calendar.onBangumi")) { web = Web(id: u) }.accessibilityIdentifier("airing.bangumi") }
        }
        if let s = airing.source { places(s) }
    }

    private func places(_ s: API.CalendarSource) -> some View {
        let label = HStack(spacing: 9) {
            if let m = ServerKind.of(s.protocol).mark, s.kind != "local" { Image(m).resizable().scaledToFit().frame(width: 19, height: 19) } else { Icon(s.kind == "local" ? .smartphone : .folder, size: 19) }
            Text(verbatim: AiringModel.name(s)).lineLimit(1)
            if airing.sources.count > 1 { Icon(.chevronDown, style: .line, size: 13).foregroundStyle(.ink3) }
        }
        .font(.system(.subheadline, weight: .medium)).foregroundStyle(.ink1).padding(.horizontal, 14).frame(minHeight: 36).background(.control, in: .capsule)
        return Group {
            if airing.sources.count > 1 {
                Menu {
                    Picker(L("calendar.source"), selection: Binding { s.key } set: { k in withMotion(.layout) { airing.picked = k } }) {
                        ForEach(airing.sources, id: \.key) { x in Text(verbatim: AiringModel.name(x) + "  " + L("calendar.sourceEps", ["n": x.episodes.count])).tag(x.key) }
                    }
                } label: { label }
                .accessibilityIdentifier("airing.source")
            } else { label }
        }
        .padding(.top, 12)
    }

    private func row(_ e: API.CalendarEpisode) -> some View {
        let here = airing.source(of: e.ep) != nil
        let play = { if here { airing.play(e, session) } }
        return EpisodeRow(number: e.ep, title: e.title.isEmpty ? L("calendar.epN", ["n": e.ep]) : e.title, image: e.stillUrl.isEmpty ? airing.art?.backdropUrl ?? "" : e.stillUrl, detail: airing.facts(e), overview: e.overview,
                          progress: e.seen ? 0 : e.progress, watched: e.seen, canPlay: here, play: play, open: play) { EmptyView() }
            .accessibilityIdentifier("airing.ep.\(e.ep)")
    }
}
