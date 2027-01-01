import SwiftUI

struct FileShowScreen: View {
    @State private var show: FileShowModel
    @State private var facts = FileFacts()
    @State private var season = ""
    @State private var match: MatchRequest?
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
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
        DetailPage(title: title, backdrop: facts.backdrop(of: m), poster: cover.isEmpty || m?.custom == true && m?.posterUrl.isEmpty == false ? m?.posterUrl ?? show.item.posterUrl : cover, logo: m?.logoUrl ?? "", awaitsArt: m == nil && next.isScrapable && MetaStore.shared.isRunning, icon: .tv, refresh: { await show.load() }) { l in
            head(m, seasons.map(\.season), all, next, l)
        } content: { l in
            Story(tagline: m?.tagline ?? "", text: m?.overview ?? "", layout: l)
            if let g = m?.genres, !g.isEmpty { ChipFlow(items: g.map { x in .init(name: x) { router.search(x) } }).padding(.horizontal, l.margin) }
            if let e = show.error { ErrorLine(e).padding(.horizontal, l.margin) }
            episodes(seasons, next, l)
            if let m { PeopleShelf(people: FilePeople.of(m), layout: l) }
            StillsShelf(of: all.first.flatMap { .init(file: $0, MetaStore.shared.slot(for: $0).meta, show: true) })
            FactRows(Fact.of(folders: show.folders, m), router: router, layout: l)
        }
        .task {
            if let folder { FolderCovers.shared.want(.init(kind: folder.kind, id: folder.id), folder.path) }
            await show.load()
        }
        .task(id: next.path) { await FileDetails.shared.load([next], beside: session) }
        .task(id: (found?.key ?? "") + (m?.backdropUrl ?? "")) { if let k = found?.key { await facts.sharpen(k, m) } }
        .sheet(item: $match) { MatchSheet(request: $0) }
    }

    @ViewBuilder private func head(_ m: API.MetaView?, _ seasons: [Int], _ all: [API.MediaItem], _ next: API.MediaItem, _ l: DetailLayout) -> some View {
        let center = l.centered
        let real = seasons.count { $0 > 0 }
        FactsAndScores(isWide: l.isWide) {
            FactLine(facts: [(m?.year ?? 0) > 0 ? String(m!.year) : "", real > 0 ? L("detail.series.seasonsCount", ["count": real]) : "", L("detail.series.episodesCount", ["count": all.count])], certificate: m?.officialRating ?? "", centered: center)
            ScoreLine(scores: Score.all(own: m?.rating ?? 0, from: m.map { MatchSource.name($0.source) } ?? ""), awaits: m == nil && next.isScrapable && MetaStore.shared.isRunning, centered: center)
        }
        FileBadges(file: next, centered: center)
        let p = model.progress(of: next), going = p > 0.02 && p < Continue.done ? p : 0
        let code = MetaStore.shared.dressed(next).episodeLabel
        let length = model.entry(of: next)?.durationSec ?? 0
        ActionRow(fills: !l.isWide) {
            PlayButton(title: code.isEmpty ? L(going > 0 ? "detail.resume" : "common.play") : L(going > 0 ? "detail.series.continueEp" : "detail.series.playEp", ["code": code]),
                       detail: going > 0 && length > 0 ? Clock.left(Int(length * (1 - going))) : "", progress: going, wide: !l.isWide) { session.play(file: next, in: all) }
        } discs: {
            let seen = !all.isEmpty && all.allSatisfy { model.isWatched($0) }
            let id = all.first?.id ?? ""
            let liked = model.isFavorite(id)
            HeartButton(isOn: liked) { model.toggleFavorite(id) }
            RoundButton(.check, L(seen ? "detail.series.markAllUnwatched" : "detail.series.markAllWatched"), isOn: seen) { model.setWatched(all, !seen) }
            DetailMenu {
                MatchMenu(files: all, request: $match)
                Section {
                    let files = model.downloadable(all)
                    if !files.isEmpty { Button { model.download(files.map(MetaStore.shared.dressed)) } label: { Label(L("common.download"), icon: .download) } }
                    if let r = all.first?.folderRoute { Button { router.push(r) } label: { Label(L("menus.openFolder"), icon: .folderOpen) } }
                }
            }
        }
    }

    @ViewBuilder private func episodes(_ seasons: [(season: Int, episodes: [FileShowModel.Episode])], _ next: API.MediaItem, _ l: DetailLayout) -> some View {
        if !seasons.isEmpty {
            let start = seasons.first { $0.episodes.contains { $0.item.path == next.path } } ?? seasons[0]
            let shown = seasons.first { String($0.season) == season } ?? start
            VStack(alignment: .leading, spacing: 18) {
                if seasons.count > 1 {
                    SeasonBar(seasons: seasons.map { s in .init(id: String(s.season), name: FileShowModel.name(season: s.season), left: s.episodes.count { !model.isWatched($0.item) }) }, selection: Binding { String(shown.season) } set: { season = $0 }, layout: l)
                } else { SectionTitle(FileShowModel.name(season: shown.season)).padding(.horizontal, l.margin) }
                EpisodeList(id: String(shown.season), layout: l, isLoading: false, items: shown.episodes) { e in
                    FileEpisodeRow(episode: e, all: seasons.flatMap { $0.episodes.map(\.item) })
                }
            }
        }
    }
}

private struct FileEpisodeRow: View {
    let episode: FileShowModel.Episode
    let all: [API.MediaItem]
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(PlayerSession.self) private var session
    var body: some View {
        let f = episode.item, w = FileShowModel.words(episode)
        EpisodeRow(number: w.number, title: w.title, image: w.still, detail: [Clock.runtime(w.length), w.going > 0 && w.length > 0 ? Clock.left(Int(Double(w.length) * (1 - w.going))) : ""],
                   overview: w.overview, progress: w.going, watched: model.isWatched(f)) { session.play(file: f, in: all) } open: { router.push(.file(f)) } menu: { FileMenu(file: f) }
    }
}
