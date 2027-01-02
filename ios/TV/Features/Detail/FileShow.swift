import SwiftUI

/// A show made of files, from every folder it lies in.
struct FileShowScreen: View {
    @State private var show: FileShowModel
    @State private var facts = FileFacts()
    @State private var season = ""
    @FocusState private var playHasFocus: Bool
    @Environment(AppModel.self) private var model
    @Environment(PlayerSession.self) private var session

    init(_ i: API.MediaItem) { _show = State(initialValue: FileShowModel(i)) }

    var body: some View {
        let found = show.meta, m = found?.view
        let seasons = show.arranged()
        let all = seasons.flatMap { $0.episodes.map(\.item) }
        let next = model.nextEpisode(all)
        let folder = show.folders.first
        let cover = folder.flatMap { FolderCovers.shared.slot(.init(kind: $0.kind, id: $0.id), $0.path).cover?.posterUrl } ?? ""
        let title = model.settings.showScrapedTitle && m?.title.isEmpty == false ? m!.title : folder?.name ?? show.item.title
        let waits = m == nil && next.isScrapable && MetaStore.shared.isRunning
        let rows = Fact.of(folders: show.folders, m)
        DetailPage(backdrop: facts.backdrop(of: m), poster: cover.isEmpty || m?.custom == true && m?.posterUrl.isEmpty == false ? m?.posterUrl ?? show.item.posterUrl : cover, icon: .tv, awaitsArt: waits, firstTitle: seasons.count > 1 ? 96 : 71,
                   name: title, logo: m?.logoUrl ?? "", cast: m?.cast.map(\.name) ?? [], play: $playHasFocus) {
            StageTitle(title: title, logo: m?.logoUrl ?? "")
            let real = seasons.count { $0.season > 0 }
            KindLine(kinds: [L("common.series")] + (m?.genres.prefix(2) ?? []), certificate: m?.officialRating ?? "")
            if let m { Story(title: title, tagline: m.tagline, text: m.overview) } else if waits { Text(verbatim: L("detail.looking")).font(.tvBody).foregroundStyle(.white.opacity(0.66)).transition(.opacity) }
            FactLine(facts: [(m?.year ?? 0) > 0 ? String(m!.year) : "", real > 0 ? L("detail.series.seasonsCount", ["count": real]) : "", all.isEmpty ? "" : L("detail.series.episodesCount", ["count": all.count])],
                     scores: Score.all(own: m?.rating ?? 0, from: m.map { MatchSource.name($0.source) } ?? ""), features: next.features)
            buttons(all, next)
        } content: {
            if let e = show.error { Trouble(text: e) { Task { await show.load() } }.padding(.horizontal, Measure.side).focusSection() }
            if !seasons.isEmpty { episodes(seasons, next) }
            if let m { PeopleRail(people: FilePeople.all(m)) }
            StillsRail(of: all.first.flatMap { .init(file: $0, MetaStore.shared.slot(for: $0).meta, show: true) })
            LinkRow(genres: [], facts: rows)
            AboutRow(facts: rows, info: all.isEmpty ? nil : MediaInfo(file: next, details: FileDetails.shared.slot(for: next).details))
        }
        .whenOpen {
            if let folder { FolderCovers.shared.want(.init(kind: folder.kind, id: folder.id), folder.path) }
            await show.load()
        }
        .task(id: next.path) { if !next.path.isEmpty { await FileDetails.shared.load([next], beside: session) } }
        .task(id: (found?.key ?? "") + (m?.backdropUrl ?? "")) { if let k = found?.key { await facts.sharpen(k, m) } }
    }

    private func buttons(_ all: [API.MediaItem], _ next: API.MediaItem) -> some View {
        let p = model.progress(of: next), going = p > 0.02 && p < Continue.done ? p : 0
        let code = MetaStore.shared.dressed(next).episodeLabel, length = model.entry(of: next)?.durationSec ?? 0
        let seen = !all.isEmpty && all.allSatisfy { model.isWatched($0) }, id = all.first?.id ?? "", liked = model.isFavorite(id)
        return ActionRow {
            PlayButton(title: code.isEmpty ? L(going > 0 ? "detail.resume" : "common.play") : L(going > 0 ? "detail.series.continueEp" : "detail.series.playEp", ["code": code]),
                       detail: going > 0 && length > 0 ? Clock.left(Int(length * (1 - going))) : "", progress: going) { if !all.isEmpty { session.play(file: next, in: all) } }
                .focused($playHasFocus)
            Disc(.heart, L(liked ? "detail.unfavorite" : "detail.favorite"), isOn: liked) { model.toggleFavorite(id) }.accessibilityIdentifier("detail.favorite")
            watched(all, seen)
            DiscMenu(icon: .moreHorizontal, label: L("common.more")) {
                if going > 0 { Button { session.play(file: next, in: all, fromStart: true) } label: { Label(L("detail.series.fromStartEp"), icon: .rotateCcw) }.accessibilityIdentifier("detail.fromStart") }
                FileMore(files: all)
            }
            .accessibilityIdentifier("detail.more")
        }
        .motion(.layout, value: going > 0)
    }

    private func watched(_ all: [API.MediaItem], _ seen: Bool) -> some View {
        let seasons = show.arranged()
        return DiscMenu(icon: .check, label: L("detail.series.watched"), isSet: seen) {
            Button { model.setWatched(all, !seen) } label: { Label(L(seen ? "detail.series.markAllUnwatched" : "detail.series.markAllWatched"), icon: seen ? .eyeOff : .eye) }
            if seasons.count > 1, let s = seasons.first(where: { String($0.season) == season }) ?? seasons.first {
                let files = s.episodes.map(\.item), done = files.allSatisfy { model.isWatched($0) }
                Button { model.setWatched(files, !done) } label: { Text(verbatim: FileShowModel.name(season: s.season)); Text(verbatim: L(done ? "ms.markUnplayed" : "ms.markPlayed")) }
            }
        }
        .accessibilityIdentifier("detail.watched")
    }

    private func episodes(_ seasons: [(season: Int, episodes: [FileShowModel.Episode])], _ next: API.MediaItem) -> some View {
        let start = seasons.first { $0.episodes.contains { $0.item.path == next.path } } ?? seasons[0]
        let shown = seasons.first { String($0.season) == season } ?? start
        return EpisodeBlock {
            if seasons.count > 1 {
                SeasonRow(seasons: seasons.map { s in .init(id: String(s.season), name: FileShowModel.name(season: s.season), left: s.episodes.count { !model.isWatched($0.item) }) }, selection: Binding { String(shown.season) } set: { season = $0 })
            } else { RowTitle(FileShowModel.name(season: shown.season)) }
        } episodes: {
            SeasonEpisodes(id: String(shown.season), items: shown.episodes, start: shown.episodes.first { $0.item.path == next.path }?.id) { FileEpisodeCard(episode: $0, hasStories: FileShowModel.hasStories(shown.episodes)) }
        }
        .onChange(of: start.season, initial: true) { if season.isEmpty { season = String(start.season) } }
    }
}
