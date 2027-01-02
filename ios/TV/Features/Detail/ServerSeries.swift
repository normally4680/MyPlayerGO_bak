import SwiftUI

/// A series with its seasons and episodes.
struct ServerSeriesScreen: View {
    @State private var series: ServerSeriesModel
    @FocusState private var playHasFocus: Bool
    @Environment(AppModel.self) private var model
    @Environment(PlayerSession.self) private var session

    init(_ item: API.MSItem) { _series = State(initialValue: ServerSeriesModel(item)) }

    var body: some View {
        let i = MediaServers.shared.live(series.item), d = series.detail
        let facts = d.map { Fact.of(i, $0) } ?? []
        DetailPage(backdrop: i.backdropUrl, poster: i.posterUrl, icon: .tv, awaitsArt: !series.isRead && series.error == nil, firstTitle: series.seasons.count > 1 ? 96 : 71,
                   name: i.name, logo: i.logoUrl, cast: d?.people.filter { $0.type == "Actor" }.map(\.name) ?? [], play: $playHasFocus) {
            StageTitle(title: i.name, logo: i.logoUrl)
            let count = series.seasons.count { $0.index > 0 }
            KindLine(kinds: [L("common.series")] + i.genres.prefix(2), certificate: i.officialRating)
            Story(title: i.name, tagline: d?.tagline ?? "", text: i.overview)
            FactLine(facts: [i.year > 0 ? (i.status == "Continuing" ? L("ms.yearContinuing", ["year": i.year]) : String(i.year)) : "", count > 0 ? L("detail.series.seasonsCount", ["count": count]) : "", i.episodeCount > 0 ? L("detail.series.episodesCount", ["count": i.episodeCount]) : ""], scores: Score.all(own: i.rating, from: model.server(i.serverId)?.protocol ?? "", critics: d?.criticRating ?? 0), features: series.features)
            buttons(i)
        } content: {
            if let e = series.error { Trouble(text: e) { Task { await series.load() } }.padding(.horizontal, Measure.side).focusSection() }
            episodes
            PeopleRail(people: d.map { People.of($0, server: i.serverId) } ?? [])
            StillsRail(of: d.map { .init($0) })
            if !series.similar.isEmpty { Rail(L("detail.moreLike"), items: series.similar.map(Tile.server)) { TileCard(tile: $0) } }
            LinkRow(genres: i.genres.map { g in (g, .library(server: i.serverId, item: .list(.genre, server: i.serverId, name: g))) }, facts: facts)
            AboutRow(facts: facts)
        }
        .whenOpen { await series.load() }
        .onChange(of: model.history.first?.playedAt) { Task { try? await Task.sleep(for: .seconds(1)); await series.load() } }
        .onChange(of: MediaServers.shared.version) { Task { await series.load() } }
    }

    private func buttons(_ i: API.MSItem) -> some View {
        let t = series.target
        let open = series.seasons.first { $0.id == series.season }.map(MediaServers.shared.live)
        return ActionRow {
            PlayButton(title: t.map { $0.episodeLabel.isEmpty ? L($0.progress > 0 ? "detail.resume" : "common.play") : L($0.progress > 0 ? "detail.series.continueEp" : "detail.series.playEp", ["code": $0.episodeLabel]) } ?? L("common.play"),
                       detail: t.map { $0.progress > 0 ? Clock.left($0.runtimeSec - $0.positionSec) : "" } ?? "", progress: t?.progress ?? 0) { session.play(t ?? i) }
                .focused($playHasFocus)
            Disc(.heart, L(i.favorite ? "detail.unfavorite" : "detail.favorite"), isOn: i.favorite) { MediaServers.shared.setFavorite(i, !i.favorite) }.accessibilityIdentifier("detail.favorite")
            DiscMenu(icon: .check, label: L("detail.series.watched"), isSet: i.played) {
                Button { MediaServers.shared.setPlayed(i, !i.played) } label: { Label(L(i.played ? "detail.series.markAllUnwatched" : "detail.series.markAllWatched"), icon: i.played ? .eyeOff : .eye) }
                if let open, series.seasons.count > 1 {
                    let seen = (series.episodes[open.id] ?? []).map(MediaServers.shared.live), all = seen.isEmpty ? open.played : seen.allSatisfy(\.played)
                    Button { mark(open, !all) } label: { Text(verbatim: open.seasonTitle); Text(verbatim: L(all ? "ms.markUnplayed" : "ms.markPlayed")) }
                }
            }
            .accessibilityIdentifier("detail.watched")
            if let t, t.progress > 0 {
                DiscMenu(icon: .moreHorizontal, label: L("common.more")) {
                    Button { session.play(t, fromStart: true) } label: { Label(L("detail.series.fromStartEp"), icon: .rotateCcw) }.accessibilityIdentifier("detail.fromStart")
                }
                .accessibilityIdentifier("detail.more")
            }
        }
        .motion(.layout, value: (t?.progress ?? 0) > 0)
    }

    private func mark(_ season: API.MSItem, _ on: Bool) { MediaServers.shared.setPlayed(season, on) }

    @ViewBuilder private var episodes: some View {
        if !series.seasons.isEmpty {
            EpisodeBlock {
                if series.seasons.count > 1 {
                    SeasonRow(seasons: series.seasons.map { s in .init(id: s.id, name: s.seasonTitle, left: series.episodes[s.id].map { $0.count { !MediaServers.shared.live($0).played } } ?? s.unplayedCount) }, selection: $series.season)
                } else { RowTitle(series.seasons[0].seasonTitle) }
            } episodes: {
                SeasonEpisodes(id: series.season, items: series.episodes[series.season], start: series.target.flatMap { $0.seasonId == series.season ? $0.id : nil }) { ServerEpisodeCard(episode: $0, isOfPage: true) }
            }
        }
    }
}

/// The seasons over their episodes. Down from the buttons leads to the episode
/// to go on with, not to the seasons: they are one step up from there.
struct EpisodeBlock<Seasons: View, Episodes: View>: View {
    @ViewBuilder let seasons: Seasons
    @ViewBuilder let episodes: Episodes
    @FocusState private var isAmong: Bool
    @FocusState private var isAbove: Bool
    @Environment(\.isPastTheTop) private var isPast
    /// One of the two had the focus a moment ago.
    @State private var isInside = false
    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            seasons.focused($isAbove).opacity(isPast ? 1 : 0.015).motion(.fade, value: isPast)
            episodes.focused($isAmong)
        }
        .focusSection()
        // The seasons are nearer to the buttons, and the focus engine takes what is near.
        .onChange(of: isAbove) { _, on in if on, !isInside { isAmong = true } }
        .task(id: isAbove || isAmong) {
            if !(isAbove || isAmong) { try? await Task.sleep(for: .milliseconds(120)) }
            if !Task.isCancelled { isInside = isAbove || isAmong }
        }
    }
}

/// The episodes of the chosen season cross-fade as it changes; the row keeps
/// its height meanwhile.
struct SeasonEpisodes<Item: Identifiable, Card: View>: View {
    let id: String
    /// Nil while they are read.
    let items: [Item]?
    let start: Item.ID?
    @ViewBuilder let card: (Item) -> Card
    @State private var isSlow = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let items {
                if items.isEmpty { Text(verbatim: L("ms.listEmpty")).font(.tvBody).foregroundStyle(.ink2).padding(.horizontal, Measure.side) } else {
                    EpisodeRail(items: items, start: start ?? items.first?.id, card: card).id(id).transition(.opacity)
                }
            } else if isSlow {
                HStack(spacing: Measure.gap) { ForEach(0..<5, id: \.self) { _ in RoundedRectangle(cornerRadius: Measure.radius, style: .continuous).fill(.white.opacity(0.07)).frame(width: Measure.wide, height: Measure.wide / CardShape.thumb.aspect) } }
                    .padding(.horizontal, Measure.side).fixedSize().frame(width: 1920, alignment: .leading).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 330, alignment: .topLeading)
        .task(id: items == nil) { isSlow = false; guard items == nil else { return }; try? await Task.sleep(for: .milliseconds(250)); if !Task.isCancelled { withMotion(.fade) { isSlow = true } } }
    }
}

/// The films of a collection, in the order they came out.
struct CollectionScreen: View {
    @State private var set: CollectionModel
    @FocusState private var playHasFocus: Bool
    @Environment(PlayerSession.self) private var session

    init(_ i: API.MSItem) { _set = State(initialValue: CollectionModel(i)) }

    var body: some View {
        let i = MediaServers.shared.live(set.full ?? set.item), films = set.films.map(MediaServers.shared.live)
        DetailPage(backdrop: set.backdrop, poster: i.posterUrl, icon: .layers, awaitsArt: !set.hasLoaded, name: i.name, logo: i.logoUrl, play: $playHasFocus) {
            StageTitle(title: i.name, logo: i.logoUrl)
            FactLine(facts: [films.isEmpty ? "" : L("ms.libItems", ["count": films.count]), set.years])
            Story(title: i.name, text: i.overview)
            ActionRow {
                if let first = films.first(where: { !$0.played }) ?? films.first {
                    PlayButton(title: L(first.progress > 0 ? "detail.resume" : "common.play"), detail: first.name, progress: first.progress) { session.play(first) }.focused($playHasFocus)
                }
                Disc(.heart, L(i.favorite ? "detail.unfavorite" : "detail.favorite"), isOn: i.favorite) { MediaServers.shared.setFavorite(i, !i.favorite) }.accessibilityIdentifier("detail.favorite")
            }
        } content: {
            if let e = set.error { Trouble(text: e) { Task { await set.load() } }.padding(.horizontal, Measure.side).focusSection() }
            else if set.hasLoaded, films.isEmpty { Text(verbatim: L("ms.listEmpty")).font(.tvBody).foregroundStyle(.ink2).padding(.horizontal, Measure.side) }
            else { TileGrid(tiles: set.films.map(Tile.server)) }
        }
        .onChange(of: set.films.isEmpty) { _, isEmpty in if !isEmpty { playHasFocus = true } }
        .whenOpen { await set.load() }
    }
}

/// Posters in rows of six.
struct TileGrid: View {
    let tiles: [Tile]
    /// Gives the first one the focus.
    var first: FocusState<Bool>.Binding?
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Measure.gap, alignment: .top), count: 6), alignment: .leading, spacing: Measure.rows) {
            ForEach(tiles) { t in if let first, t.id == tiles.first?.id { TileCard(tile: t).focused(first) } else { TileCard(tile: t) } }
        }
            .padding(.horizontal, Measure.side).focusSection()
    }
}
