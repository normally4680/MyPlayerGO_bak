import SwiftUI

/// A film, a video or an episode of a media server.
struct ServerFilmScreen: View {
    @State private var film: ServerFilmModel
    @State private var tracks = TrackChoice()
    @State private var version: String
    /// The episode the page is asked for: another one than it began with, later.
    private let wanted: API.MSItem
    @State private var way = 1
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(PlayerSession.self) private var session

    init(_ item: API.MSItem) {
        _film = State(initialValue: ServerFilmModel(item))
        _version = State(initialValue: ServerFilmModel.version(of: item))
        wanted = item
    }
    /// The season's row stays as it is, only its mark moves on.
    private func exchange() {
        guard wanted.id != film.item.id else { return }
        let old = film.item
        way = (wanted.parentIndex, wanted.index) < (old.parentIndex, old.index) ? -1 : 1
        let new = ServerFilmModel(wanted)
        if wanted.seasonId == old.seasonId { new.take(siblings: film.siblings) }
        withAnimation(Motion.isReduced ? .easeOut(duration: 0.18) : .smooth(duration: 0.42)) { film = new; tracks = TrackChoice(); version = ServerFilmModel.version(of: wanted) }
    }

    private var sources: [API.MSSource] { film.sources }
    private var source: API.MSSource? { film.source(version) }
    private func owner(_ s: API.MSSource?) -> API.MSItem { film.owner(s) }

    var body: some View {
        let i = film.shown(version), d = film.detail
        DetailPage(title: i.isEpisode && !i.seriesName.isEmpty ? i.seriesName : i.name, backdrop: i.backdropUrl.isEmpty ? (i.isEpisode ? i.thumbUrl : "") : i.backdropUrl, poster: i.posterUrl, logo: i.logoUrl, isLogoSettled: film.isRead, awaitsArt: !film.isRead, icon: i.icon,
                   subject: i.id, refresh: { await film.load() }) { l in
            Exchange(id: i.id, way: way, alignment: l.centered ? .top : .topLeading) { head(i, d, l) }
        } content: { l in
            Exchange(id: i.id, way: way, alignment: .topLeading, spacing: 32) { Story(tagline: d?.tagline ?? "", text: i.overview.isEmpty ? d?.overview ?? "" : i.overview, layout: l) }
            let genres = d?.genres.isEmpty == false ? d!.genres : i.genres
            if !genres.isEmpty { ChipFlow(items: genres.map { g in .init(name: g) { router.push(.library(server: i.serverId, item: .list(.genre, server: i.serverId, name: g))) } }).padding(.horizontal, l.margin) }
            if i.isEpisode, film.siblings.count > 1 {
                SeasonShelf(title: i.seasonName.isEmpty ? L("ms.thisSeason") : i.seasonName, episodes: film.siblings, current: i.id)
            }
            if let error = film.error { ErrorLine(error).padding(.horizontal, l.margin) }
            PeopleShelf(people: d.map { People.of($0, server: i.serverId) } ?? [], layout: l)
            StillsShelf(of: d.map { .init($0) })
            if let c = film.collection { Shelf(c.name, items: film.collected.filter { $0.id != i.id }, more: { router.push(.item(c)) }) { ServerCard(item: $0, space: "collection") } }
            if !film.similar.isEmpty { Shelf(L("detail.moreLike"), items: film.similar) { ServerCard(item: $0, space: "similar") } }
            if let d { FactRows(Fact.of(i, d), router: router, layout: l) }
            if let source { MediaInfoSection(MediaInfo(source: source), layout: l, target: .item(owner(source), version: source.id)) }
        }
        .task(id: film.item.id) { await film.load() }
        .onChange(of: wanted.id) { exchange() }
        .onChange(of: model.history.first?.playedAt) { Task { try? await Task.sleep(for: .seconds(1)); await film.load() } }
        .onChange(of: version) { _, v in tracks = TrackChoice(); film.keep(version: v) }
    }

    @ViewBuilder private func head(_ i: API.MSItem, _ d: API.ItemDetail?, _ l: DetailLayout) -> some View {
        let center = l.centered
        if i.isEpisode {
            VStack(alignment: center ? .center : .leading, spacing: 3) {
                Text(verbatim: i.name).font(.system(.title3, weight: .semibold)).foregroundStyle(.white).multilineTextAlignment(center ? .center : .leading)
                if !i.numberLine.isEmpty { Text(verbatim: i.numberLine).font(.system(.subheadline, weight: .medium)).foregroundStyle(.white.opacity(0.7)) }
            }
        }
        FactsAndScores(isWide: l.isWide) {
            FactLine(facts: [i.isEpisode ? i.premiereDate : i.year > 0 ? String(i.year) : "", !l.isWide && i.progress > 0 ? Clock.left(i.runtimeSec - i.positionSec) : Clock.runtime(i.runtimeSec)], certificate: i.officialRating, centered: center)
            ScoreLine(scores: Score.all(own: i.rating, from: model.server(i.serverId)?.protocol ?? "", critics: d?.criticRating ?? 0), awaits: awaits, centered: center)
        }
        let f = source.map { Feature.of($0.streams, name: $0.name + " " + $0.path) } ?? []
        SpecRow(hasBadges: !f.isEmpty, hasChoices: hasChoices, isWide: l.isWide) {
            if !f.isEmpty { Lines(spacing: 6, lineSpacing: 6) { ForEach(f) { Badge($0) } }.foregroundStyle(.white).transition(.opacity) }
        } choices: { choices }
        ActionRow(fills: !l.isWide) {
            PlayButton(title: L(i.progress > 0 ? "detail.resume" : "common.play"), detail: i.progress > 0 ? Clock.left(i.runtimeSec - i.positionSec) : "", progress: i.progress, wide: !l.isWide) { play(i) }
        } discs: {
            HeartButton(isOn: i.favorite) { MediaServers.shared.setFavorite(i, !i.favorite) }
            RoundButton(.check, L(i.played ? "ms.markUnplayed" : "ms.markPlayed"), isOn: i.played) { MediaServers.shared.setPlayed(i, !i.played) }.accessibilityIdentifier("detail.watched")
            if let m = film.download(version), model.canDownload(m) { DownloadDisc(item: m) }
            DetailMenu {
                if i.progress > 0 { Button { play(i, fromStart: true) } label: { Label(L("detail.fromStart"), icon: .rotateCcw) } }
                if i.isEpisode { Button { router.push(.item(i.series)) } label: { Label(L("detail.goToSeries"), icon: .tv) } }
                if let m = owner(source).playItem { Button { Task { await Tickets.shared.offer(TicketSource.of(m)) } } label: { Label(L("ticket.make"), icon: .ticket) } }
                InfoButton(.item(owner(source), version: source?.id ?? ""))
                Button { UIPasteboard.general.string = i.isEpisode ? i.cardTitle : i.name; Toast.show(L("common.copied"), icon: .check) } label: { Label(L("detail.copyName"), icon: .copy) }
                ForEach(d?.externalLinks ?? [], id: \.self) { link in
                    if let u = URL(string: link.url) { Link(destination: u) { Label(link.name, icon: .externalLink) } }
                }
            }
        }
        if let m = film.download(version), model.canDownload(m) { DownloadNote(item: m) }
    }

    private func play(_ i: API.MSItem, fromStart: Bool = false) { film.play(version, in: session, fromStart: fromStart, tracks: tracks) }

    private var audio: [API.MSStream] { source?.sounds ?? [] }
    private var subs: [API.MSStream] { source?.subtitles ?? [] }
    private var beside: [(offset: Int, element: API.MSStream)] { source?.beside ?? [] }
    private var hasChoices: Bool { sources.count > 1 || audio.count > 1 || !subs.isEmpty || !beside.isEmpty }

    /// Versions, audio, subtitles; each only when there is a choice.
    @ViewBuilder private var choices: some View {
        let audio = audio, subs = subs, beside = beside
        let names = API.MSSource.names(sources)
        if sources.count > 1, let source {
            ChoiceIcon(icon: .layers, label: L("detail.version"), value: names[sources.firstIndex { $0.id == source.id } ?? 0], isSet: !version.isEmpty && source.id == version) {
                ForEach(Array(zip(names, sources)), id: \.1.id) { n, s in MenuOption(n, s.size > 0 && !n.hasSuffix(Bytes.text(s.size)) ? Bytes.text(s.size) : MetaStore.fileName(s.path), isOn: s.id == source.id) { withMotion(.quick) { version = s.id } } }
            }
            .accessibilityIdentifier("detail.version")
        }
        if audio.count > 1 {
            ChoiceIcon(icon: .audioLines, label: L("detail.audio"), value: tracks.audio.map { MediaNames.track(audio[$0]) } ?? L("detail.auto"), isSet: tracks.audio != nil) {
                MenuOption(L("detail.auto"), isOn: tracks.audio == nil) { tracks.audio = nil }
                ForEach(Array(audio.enumerated()), id: \.offset) { n, s in MenuOption(MediaNames.track(s), MediaNames.trackDetail(s), isOn: tracks.audio == n) { tracks.audio = n } }
            }
            .accessibilityIdentifier("detail.audio")
        }
        if !subs.isEmpty || !beside.isEmpty {
            ChoiceIcon(icon: .subtitles, label: L("detail.subtitles"), value: source?.name(of: tracks.subtitle) ?? "", isSet: tracks.subtitle != .automatic) {
                MenuOption(L("detail.auto"), isOn: tracks.subtitle == .automatic) { tracks.subtitle = .automatic }
                MenuOption(L("detail.noSubtitles"), isOn: tracks.subtitle == .off) { tracks.subtitle = .off }
                ForEach(Array(subs.enumerated()), id: \.offset) { n, s in MenuOption(MediaNames.track(s), MediaNames.trackDetail(s), isOn: tracks.subtitle == .track(n)) { tracks.subtitle = .track(n) } }
                ForEach(beside, id: \.offset) { n, s in MenuOption(MediaNames.track(s), MediaNames.trackDetail(s), isOn: tracks.subtitle == .beside(n)) { tracks.subtitle = .beside(n) } }
            }
            .accessibilityIdentifier("detail.subtitles")
        }
    }

    /// The details are on their way: their place is kept, so that nothing moves as they come.
    private var awaits: Bool { film.detail == nil && film.error == nil }
}

/// The other episodes of a season, at the one whose page it is.
struct SeasonShelf: View {
    let title: String
    let episodes: [API.MSItem]
    let current: String
    var body: some View {
        ScrollViewReader { r in
            Shelf(title, .thumb, items: episodes) { e in
                ServerCard(item: e, shape: .thumb, space: "season", amongEpisodes: true).opacity(e.id == current ? 0.5 : 1)
            }
            .onAppear { r.scrollTo(current, anchor: .center) }
        }
    }
}
