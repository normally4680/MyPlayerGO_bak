import SwiftUI

/// The page of anything a media server has.
struct ServerItemScreen: View {
    let item: API.MSItem
    var body: some View {
        switch item.type {
        case "Series", "Season": ServerSeriesScreen(item)
        case "BoxSet": CollectionScreen(item)
        case "CollectionFolder", "Folder", "UserView": ServerWallScreen(item)
        case "MusicAlbum", "Playlist": AlbumScreen(item: item)
        case "MusicArtist": ArtistScreen(item: item)
        default: ServerFilmScreen(item)
        }
    }
}

/// A film, a video or an episode of a media server.
struct ServerFilmScreen: View {
    @State private var film: ServerFilmModel
    @State private var tracks = TrackChoice()
    @State private var version: String
    /// The episode the page is asked for: another one than it began with, later.
    private let wanted: API.MSItem
    @State private var way = 1
    @FocusState private var playHasFocus: Bool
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
        playHasFocus = true
    }

    var body: some View {
        let i = film.shown(version), d = film.detail, source = film.source(version)
        let facts = d.map { Fact.of(i, $0) } ?? []
        DetailPage(backdrop: i.backdropUrl.isEmpty ? (i.isEpisode ? i.thumbUrl : "") : i.backdropUrl, poster: i.posterUrl, icon: i.icon, awaitsArt: !film.isRead,
                   name: i.isEpisode && !i.seriesName.isEmpty ? i.seriesName : i.name, logo: i.logoUrl, cast: d?.people.filter { $0.type == "Actor" }.map(\.name) ?? [], play: $playHasFocus) {
            StageTitle(title: i.isEpisode && !i.seriesName.isEmpty ? i.seriesName : i.name, logo: i.logoUrl)
            Exchange(id: i.id, way: way) { words(i, d, source) }
            buttons(i, d, source)
        } content: {
            if i.isEpisode, film.siblings.count > 1 { siblings(i) }
            if let error = film.error { Trouble(text: error) { Task { await film.load() } }.padding(.horizontal, Measure.side).focusSection() }
            PeopleRail(people: d.map { People.of($0, server: i.serverId) } ?? [])
            StillsRail(of: d.map { .init($0) })
            if let c = film.collection {
                let others = film.collected.filter { $0.id != i.id }
                if !others.isEmpty { Rail(c.name, items: others.map(Tile.server) + [Tile.server(c)]) { TileCard(tile: $0) } }
            }
            if !film.similar.isEmpty { Rail(L("detail.moreLike"), items: film.similar.map(Tile.server)) { TileCard(tile: $0) } }
            LinkRow(genres: genres(i, d).map { g in (g, .library(server: i.serverId, item: .list(.genre, server: i.serverId, name: g))) }, facts: facts)
            AboutRow(facts: facts, info: source.map { MediaInfo(source: $0) })
        }
        .whenOpen(id: film.item.id) { await film.load() }
        .onChange(of: wanted.id) { exchange() }
        .onChange(of: model.history.first?.playedAt) { Task { try? await Task.sleep(for: .seconds(1)); await film.load() } }
        .onChange(of: version) { _, v in tracks = TrackChoice(); film.keep(version: v) }
    }

    private func genres(_ i: API.MSItem, _ d: API.ItemDetail?) -> [String] { d?.genres.isEmpty == false ? d!.genres : i.genres }

    @ViewBuilder private func words(_ i: API.MSItem, _ d: API.ItemDetail?, _ source: API.MSSource?) -> some View {
        if i.isEpisode {
            HStack(alignment: .firstTextBaseline, spacing: 22) {
                Text(verbatim: i.name).font(.system(size: 38, weight: .semibold)).foregroundStyle(.white)
                if !i.numberLine.isEmpty { Text(verbatim: i.numberLine).font(.tvFacts).foregroundStyle(.white.opacity(0.7)).fixedSize() }
            }
            .lineLimit(1).frame(maxWidth: 1300, alignment: .leading)
        }
        if !i.isEpisode { KindLine(kinds: [L("common.movie")] + genres(i, d).prefix(2), certificate: i.officialRating) }
        Story(title: i.name, tagline: d?.tagline ?? "", text: i.overview.isEmpty ? d?.overview ?? "" : i.overview)
        FactLine(facts: [i.isEpisode ? i.premiereDate : i.year > 0 ? String(i.year) : "", Clock.runtime(i.runtimeSec)], certificate: i.isEpisode ? i.officialRating : "",
                 scores: Score.all(own: i.rating, from: model.server(i.serverId)?.protocol ?? "", critics: d?.criticRating ?? 0),
                 features: source.map { Feature.of($0.streams, name: $0.name + " " + $0.path) } ?? [])
    }

    private func buttons(_ i: API.MSItem, _ d: API.ItemDetail?, _ source: API.MSSource?) -> some View {
        ActionRow {
            PlayButton(title: L(i.progress > 0 ? "detail.resume" : "common.play"), detail: i.progress > 0 ? Clock.left(i.runtimeSec - i.positionSec) : "", progress: i.progress) { film.play(version, in: session, tracks: tracks) }
                .focused($playHasFocus)
            Disc(.heart, L(i.favorite ? "detail.unfavorite" : "detail.favorite"), isOn: i.favorite) { MediaServers.shared.setFavorite(i, !i.favorite) }.accessibilityIdentifier("detail.favorite")
            Disc(.check, L(i.played ? "ms.markUnplayed" : "ms.markPlayed"), isOn: i.played) { MediaServers.shared.setPlayed(i, !i.played) }.accessibilityIdentifier("detail.watched")
            if i.progress > 0 || i.isEpisode && !i.seriesId.isEmpty || hasChoices(source) {
                DiscMenu(icon: .moreHorizontal, label: L("common.more")) {
                    if i.progress > 0 { Button { film.play(version, in: session, fromStart: true, tracks: tracks) } label: { Label(L("detail.fromStart"), icon: .rotateCcw) }.accessibilityIdentifier("detail.fromStart") }
                    choices(source)
                    if i.isEpisode, !i.seriesId.isEmpty { Button { goToSeries(i) } label: { Label(L("detail.goToSeries"), icon: .tv) }.accessibilityIdentifier("detail.series") }
                }
                .accessibilityIdentifier("detail.more")
            }
        }
        .motion(.layout, value: i.progress > 0)
        .motion(.fade, value: d == nil)
    }

    /// Back, when the series is the page this one was opened from.
    private func goToSeries(_ i: API.MSItem) {
        let path = router.paths[router.tab] ?? []
        if path.count > 1, case .place(.item(let s)) = path[path.count - 2], s.id == i.seriesId { router.pop() } else { router.push(.item(i.series)) }
    }

    private func hasChoices(_ source: API.MSSource?) -> Bool {
        film.sources.count > 1 || source.map { $0.sounds.count > 1 || !$0.subtitles.isEmpty || !$0.beside.isEmpty } ?? false
    }

    /// Versions, audio, subtitles; each only when there is a choice.
    @ViewBuilder private func choices(_ source: API.MSSource?) -> some View {
        let all = film.sources
        if let source {
            let names = API.MSSource.names(all), audio = source.sounds, subs = source.subtitles, beside = source.beside
            if all.count > 1 {
                SubMenu(icon: .layers, label: L("detail.version"), value: names[all.firstIndex { $0.id == source.id } ?? 0]) {
                    ForEach(Array(zip(names, all)), id: \.1.id) { n, s in MenuOption(n, s.size > 0 && !n.hasSuffix(Bytes.text(s.size)) ? Bytes.text(s.size) : MetaStore.fileName(s.path), isOn: s.id == source.id) { withMotion(.quick) { version = s.id } } }
                }
                .accessibilityIdentifier("detail.version")
            }
            if audio.count > 1 {
                SubMenu(icon: .audioLines, label: L("detail.audio"), value: tracks.audio.flatMap { audio.indices.contains($0) ? MediaNames.track(audio[$0]) : nil } ?? L("detail.auto")) {
                    MenuOption(L("detail.auto"), isOn: tracks.audio == nil) { tracks.audio = nil }
                    ForEach(Array(audio.enumerated()), id: \.offset) { n, s in MenuOption(MediaNames.track(s), MediaNames.trackDetail(s), isOn: tracks.audio == n) { tracks.audio = n } }
                }
                .accessibilityIdentifier("detail.audio")
            }
            if !subs.isEmpty || !beside.isEmpty {
                SubMenu(icon: .subtitles, label: L("detail.subtitles"), value: tracks.subtitle == .off ? L("detail.noSubtitles") : source.name(of: tracks.subtitle)) {
                    MenuOption(L("detail.auto"), isOn: tracks.subtitle == .automatic) { tracks.subtitle = .automatic }
                    MenuOption(L("detail.noSubtitles"), isOn: tracks.subtitle == .off) { tracks.subtitle = .off }
                    ForEach(Array(subs.enumerated()), id: \.offset) { n, s in MenuOption(MediaNames.track(s), MediaNames.trackDetail(s), isOn: tracks.subtitle == .track(n)) { tracks.subtitle = .track(n) } }
                    ForEach(beside, id: \.offset) { n, s in MenuOption(MediaNames.track(s), MediaNames.trackDetail(s), isOn: tracks.subtitle == .beside(n)) { tracks.subtitle = .beside(n) } }
                }
                .accessibilityIdentifier("detail.subtitles")
            }
        }
    }

    /// The other episodes of the season, at the one whose page it is.
    private func siblings(_ i: API.MSItem) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            RowTitle(i.seasonName.isEmpty ? L("ms.thisSeason") : i.seasonName)
            EpisodeRail(items: film.siblings, start: i.id) { ServerEpisodeCard(episode: $0, isCurrent: $0.id == i.id) }
        }
        .focusSection()
    }
}

struct ServerEpisodeCard: View {
    let episode: API.MSItem
    var isCurrent = false
    var isOfPage = false
    @Environment(Router.self) private var router
    var body: some View {
        let e = MediaServers.shared.live(episode)
        EpisodeCard(number: e.index, title: e.name, image: e.wideImage, detail: [Clock.runtime(e.runtimeSec), e.progress > 0 ? Clock.left(e.runtimeSec - e.positionSec) : e.premiereDate],
                    overview: e.overview, progress: e.progress, watched: e.played, isCurrent: isCurrent) { if !isCurrent { router.push(.item(e)) } } menu: { ServerMenu(item: e, opens: !isCurrent, leadsToSeries: !isOfPage) }
            .accessibilityIdentifier("episode.\(e.episodeLabel)")
    }
}
