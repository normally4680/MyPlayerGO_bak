import SwiftUI

/// A show of the calendar: its picture, story and episodes, and one place to
/// play it from.
struct AiringScreen: View {
    @State private var airing: AiringModel
    @State private var showsCode = false
    @FocusState private var playHasFocus: Bool
    @Environment(PlayerSession.self) private var session

    init(item: API.CalendarItem) { _airing = State(initialValue: AiringModel(item)) }

    private struct Episode: Identifiable { let value: API.CalendarEpisode; var id: Int { value.ep } }

    var body: some View {
        let i = airing.item, art = airing.art, next = airing.next
        DetailPage(backdrop: art?.backdropUrl ?? "", poster: airing.poster, icon: .tv, awaitsArt: art == nil && i.tmdbId > 0, play: $playHasFocus) {
            StageTitle(title: i.title, logo: art?.logoUrl ?? "")
            FactLine(facts: [i.airs, i.eps > 0 ? L("calendar.epsTotal", ["n": i.eps]) : ""] + (art?.genres.prefix(2) ?? []), scores: Score.all(own: i.score, from: "Bangumi"))
            Story(title: i.title, text: art?.overview ?? "")
            if next == nil {
                HStack(spacing: 16) {
                    if airing.isLooking, airing.error.isEmpty { ProgressView() }
                    Text(L(airing.isLooking && airing.error.isEmpty ? "calendar.looking" : "calendar.none")).font(.tvBody)
                }
                .foregroundStyle(.white.opacity(0.66)).transition(.opacity).accessibilityIdentifier("airing.none")
            }
            ActionRow {
                if let next {
                    let going = !next.seen && next.progress > 0.02
                    PlayButton(title: L(going ? "calendar.goOn" : "calendar.play", ["n": next.ep]), progress: going ? next.progress : 0) { airing.play(next, session) }.focused($playHasFocus)
                }
                if airing.sources.count > 1, let s = airing.source {
                    DiscMenu(icon: .server, label: L("calendar.source"), value: AiringModel.name(s)) {
                        Picker(L("calendar.source"), selection: Binding { s.key } set: { k in withMotion(.layout) { airing.picked = k } }) {
                            ForEach(airing.sources, id: \.key) { x in Text(verbatim: AiringModel.name(x) + "  " + L("calendar.sourceEps", ["n": x.episodes.count])).tag(x.key) }
                        }
                        .pickerStyle(.inline).labelsHidden()
                    }
                    .accessibilityIdentifier("airing.source")
                }
                // A television has no browser: for the phone's camera.
                if next == nil { code.focused($playHasFocus) } else { code }
            }
            .motion(.layout, value: next == nil)
        } content: {
            if !airing.error.isEmpty, airing.show == nil { Trouble(text: airing.error) { Task { await airing.read() } }.padding(.horizontal, Measure.side).focusSection() }
            else if airing.show == nil || !airing.episodes.isEmpty {
                VStack(alignment: .leading, spacing: 30) {
                    Text(L("calendar.episodes")).font(.tvRow).foregroundStyle(.white).padding(.horizontal, Measure.side)
                    SeasonEpisodes(id: "all", items: airing.show == nil ? nil : airing.episodes.map(Episode.init), start: next?.ep) { card($0.value) }
                }
            }
            if let c = airing.show?.cast { PeopleRail(people: c.enumerated().map { n, p in PersonTile(id: "\(n)/\(p.name)", name: p.name, role: p.role, image: p.imageUrl, route: .person(server: "", id: "", name: p.name)) }) }
        }
        .onChange(of: next?.ep) { old, _ in if old == nil { playHasFocus = true } }
        .whenOpen { await airing.follow() }
        .fullScreenCover(isPresented: $showsCode) {
            ZStack { Color.canvas.ignoresSafeArea(); PhoneCode(address: airing.show?.bangumiUrl ?? "", size: 420).focusable().focusEffectDisabled() }
        }
    }

    private var code: some View { Disc(.qrCode, L("calendar.onBangumi")) { showsCode = airing.show != nil }.accessibilityIdentifier("airing.bangumi") }

    private func card(_ e: API.CalendarEpisode) -> some View {
        let here = airing.source(of: e.ep) != nil
        return EpisodeCard(number: e.ep, title: e.title.isEmpty ? L("calendar.epN", ["n": e.ep]) : e.title, image: e.stillUrl.isEmpty ? airing.art?.backdropUrl ?? "" : e.stillUrl, detail: airing.facts(e), overview: e.overview,
                           progress: e.seen ? 0 : e.progress, watched: e.seen, isAway: !here, hasStories: airing.episodes.contains { !$0.overview.isEmpty }) { if here { airing.play(e, session) } } menu: { EmptyView() }
            .accessibilityIdentifier("airing.ep.\(e.ep)")
    }
}
