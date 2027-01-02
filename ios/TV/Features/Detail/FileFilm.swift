import PlayerEngine
import SwiftUI

/// `.file` leads here: a film, an episode, or a show.
struct FileItemScreen: View {
    let item: API.MediaItem
    var isPicked = false
    var body: some View {
        if item.kind == Work.showKind { FileShowScreen(item) }
        else if !item.remoteId.isEmpty { ServerFilmScreen(item.serverItem) }
        else { FileFilmScreen(item: item, isPicked: isPicked) }
    }
}

/// A film (every version of it), or one episode, made of files.
struct FileFilmScreen: View {
    let item: API.MediaItem
    @State private var facts = FileFacts()
    @State private var picked: String?
    @State private var tracks = TrackChoice()
    @State private var shown: API.MediaItem?
    @State private var way = 1
    @FocusState private var playHasFocus: Bool
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(PlayerSession.self) private var session

    init(item: API.MediaItem, isPicked: Bool = false) {
        self.item = item
        _picked = State(initialValue: isPicked ? item.path : nil)
    }

    /// Another episode came into the page.
    private func exchange() {
        let all = LibraryStore.shared.work(of: item)?.files ?? [], old = shown ?? item
        way = (all.firstIndex { $0.path == item.path } ?? 0) < (all.firstIndex { $0.path == old.path } ?? 0) ? -1 : 1
        withAnimation(Motion.isReduced ? .easeOut(duration: 0.18) : .smooth(duration: 0.42)) { shown = item; picked = nil; tracks = TrackChoice() }
        playHasFocus = true
    }

    var body: some View {
        page(shown ?? item).onAppear { if shown == nil { shown = item } }.onChange(of: item.path) { exchange() }
    }

    private func page(_ item: API.MediaItem) -> some View {
        let work = LibraryStore.shared.work(of: item)
        let versions = work.map { $0.isShow ? [item] : $0.files } ?? [item]
        let file = versions.first { $0.path == picked } ?? model.going(versions) ?? versions.first { $0.path == item.path } ?? item
        let slot = MetaStore.shared.slot(for: file)
        let m = slot.meta, i = file.dressed(with: m)
        let isEpisode = m?.kind == "tv" && (m?.episode ?? 0) > 0
        let own = model.settings.showScrapedTitle, still = m?.stillUrl ?? ""
        let title = isEpisode && own ? m!.title : i.shownTitle
        let rows = Fact.of(file: file, m)
        return DetailPage(backdrop: isEpisode && !still.isEmpty ? still : m?.backdropUrl.isEmpty == false ? facts.backdrop(of: m) : file.backdropUrl.isEmpty ? file.frame : file.backdropUrl, poster: i.posterUrl,
                          icon: isEpisode ? .tv : file.hasBlurayMenu ? .disc : .film, awaitsArt: file.awaitsMatch,
                          name: title, logo: own ? m?.logoUrl ?? "" : "", cast: m?.cast.map(\.name) ?? [], play: $playHasFocus) {
            StageTitle(title: title, logo: own ? m?.logoUrl ?? "" : "")
            Exchange(id: item.path, way: way) { words(file, m, isEpisode, title) }
            buttons(file, versions)
        } content: {
            if isEpisode, let work, work.isShow, work.files.count > 1 {
                VStack(alignment: .leading, spacing: 22) {
                    RowTitle(L("detail.episodes"))
                    let all = work.files.map(FileShowModel.episode), told = FileShowModel.hasStories(all)
                    EpisodeRail(items: all, start: Works.fileKey(file)) { FileEpisodeCard(episode: $0, isCurrent: $0.item.path == file.path, hasStories: told) }
                }
                .focusSection()
            }
            if let m { PeopleRail(people: FilePeople.all(m)) }
            StillsRail(of: slot.isKnown ? .init(file: file, m) : nil)
            LinkRow(genres: [], facts: rows)
            AboutRow(facts: rows, info: MediaInfo(file: file, details: FileDetails.shared.slot(for: file).details))
        }
        .task(id: file.path + (m?.backdropUrl ?? "")) { if !isEpisode { await facts.sharpen(MetaStore.key(file), m) } }
        // The one shown first, then the others: their names tell them apart.
        .whenOpen(id: [file.path] + versions.map(\.path)) { await FileDetails.shared.load([file] + versions.filter { $0.path != file.path }, beside: session) }
        .whenOpen(id: "\(file.path) \(file.awaitsMatch)") { await MetaStore.shared.follow(file) }
        .filmFrame(file)
        .onChange(of: file.path) { tracks = TrackChoice() }
    }

    private func going(_ f: API.MediaItem) -> Double { let p = model.progress(of: f); return p > 0.02 && p < Continue.done ? p : 0 }
    private func length(_ f: API.MediaItem) -> Int { [Int(model.entry(of: f)?.durationSec ?? 0), f.durationSec, Int(FileDetails.shared.slot(for: f).details?.duration ?? 0)].first { $0 > 0 } ?? 0 }

    @ViewBuilder private func words(_ f: API.MediaItem, _ m: API.MetaView?, _ isEpisode: Bool, _ title: String) -> some View {
        if isEpisode, let m {
            HStack(alignment: .firstTextBaseline, spacing: 22) {
                // Without a title of its own the number is the title.
                let code = m.season > 0 ? L("detail.seasonEpisode", ["season": m.season, "episode": m.episode]) : L("detail.specialN", ["n": m.episode]), own = model.settings.showScrapedTitle
                // By its whole name it is the page's title already.
                if f.rawName == nil { Text(verbatim: !own ? f.title : m.episodeTitle.isEmpty ? code : m.episodeTitle).font(.system(size: 38, weight: .semibold)).foregroundStyle(.white) }
                if !own || !m.episodeTitle.isEmpty { Text(verbatim: code).font(.tvFacts).foregroundStyle(.white.opacity(0.7)).fixedSize() }
            }
            .lineLimit(1).frame(maxWidth: 1300, alignment: .leading)
        }
        let year = m?.year ?? f.dressed(with: nil).year, long = length(f)
        KindLine(kinds: m.map { [L(isEpisode ? "common.series" : "common.movie")] + $0.genres.prefix(2) } ?? [], certificate: m?.officialRating ?? "")
        let slot = MetaStore.shared.slot(for: f)
        if m == nil || m!.isRemoved {
            if f.isScrapable, model.settings.scrapeEnabled {
                let looks = f.awaitsMatch
                Text(verbatim: L(looks ? "detail.looking" : m != nil || slot.isRemoved ? "match.unmatched" : "detail.unmatched")).font(.tvBody).foregroundStyle(.white.opacity(0.66)).contentTransition(.opacity).motion(.fade, value: looks)
            }
        } else {
            Story(title: title, tagline: isEpisode ? "" : m!.tagline, text: isEpisode && !m!.episodeOverview.isEmpty ? m!.episodeOverview : m!.overview)
        }
        FactLine(facts: [year > 0 ? String(year) : "", Clock.runtime(long > 0 ? long : (m?.runtimeMin ?? 0) * 60)], scores: Score.all(own: m?.rating ?? 0, from: m.map { MatchSource.name($0.source) } ?? ""), features: f.features)
    }

    private func buttons(_ f: API.MediaItem, _ versions: [API.MediaItem]) -> some View {
        let going = going(f), long = length(f), watched = model.isWatched(f), liked = model.isFavorite(f.id)
        return ActionRow {
            PlayButton(title: L(going > 0 ? "detail.resume" : "common.play"), detail: going > 0 && long > 0 ? Clock.left(Int(Double(long) * (1 - going))) : "", progress: going) { session.play(file: f, tracks: tracks) }
                .focused($playHasFocus)
            Disc(.heart, L(liked ? "detail.unfavorite" : "detail.favorite"), isOn: liked) { model.toggleFavorite(f.id) }.accessibilityIdentifier("detail.favorite")
            Disc(.check, L(watched ? "ms.markUnplayed" : "ms.markPlayed"), isOn: watched) { model.setWatched([f], !watched) }.accessibilityIdentifier("detail.watched")
            DiscMenu(icon: .moreHorizontal, label: L("common.more")) {
                if going > 0 { Button { session.play(file: f, fromStart: true, tracks: tracks) } label: { Label(L("detail.fromStart"), icon: .rotateCcw) }.accessibilityIdentifier("detail.fromStart") }
                choices(f, versions)
                FileMore(files: [f])
            }
            .accessibilityIdentifier("detail.more")
        }
        .motion(.layout, value: going > 0)
    }

    /// Version, audio, subtitles. 字幕 is always there: files beside the film have some too.
    @ViewBuilder private func choices(_ f: API.MediaItem, _ versions: [API.MediaItem]) -> some View {
        let d = FileDetails.shared.slot(for: f).details
        let audio = d?.audio ?? [], subs = d?.subtitles ?? []
        if versions.count > 1 {
            let names = API.MediaItem.names(versions)
            SubMenu(icon: .layers, label: L("detail.version"), value: names[versions.firstIndex { $0.path == f.path } ?? 0]) {
                ForEach(Array(zip(names, versions)), id: \.1.path) { n, v in MenuOption(n, MetaStore.fileName(v.path), isOn: v.path == f.path) { withMotion(.quick) { picked = v.path } } }
            }
            .accessibilityIdentifier("detail.version")
        }
        if audio.count > 1 {
            SubMenu(icon: .audioLines, label: L("detail.audio"), value: tracks.audio.flatMap { audio.indices.contains($0) ? PlayerText.name(audio[$0]) : nil } ?? L("detail.auto")) {
                MenuOption(L("detail.auto"), isOn: tracks.audio == nil) { tracks.audio = nil }
                ForEach(Array(audio.enumerated()), id: \.offset) { n, t in MenuOption(PlayerText.name(t), PlayerText.details(t).joined(separator: "  "), isOn: tracks.audio == n) { tracks.audio = n } }
            }
            .accessibilityIdentifier("detail.audio").transition(.opacity)
        }
        SubMenu(icon: .subtitles, label: L("detail.subtitles"), value: subtitle(subs)) {
            MenuOption(L("detail.auto"), isOn: tracks.subtitle == .automatic) { tracks.subtitle = .automatic }
            MenuOption(L("detail.noSubtitles"), isOn: tracks.subtitle == .off) { tracks.subtitle = .off }
            ForEach(Array(subs.enumerated()), id: \.offset) { n, t in MenuOption(PlayerText.name(t), PlayerText.details(t).joined(separator: "  "), isOn: tracks.subtitle == .track(n)) { tracks.subtitle = .track(n) } }
        }
        .accessibilityIdentifier("detail.subtitles")
    }

    private func subtitle(_ subs: [SubtitleTrack]) -> String {
        switch tracks.subtitle { case .off: L("detail.noSubtitles"); case .track(let n) where subs.indices.contains(n): PlayerText.name(subs[n]); default: L("detail.auto") }
    }
}

/// In 更多 of files: the match, and the folder they lie in.
struct FileMore: View {
    let files: [API.MediaItem]
    @Environment(Router.self) private var router
    var body: some View {
        if let f = files.first {
            let slot = MetaStore.shared.slot(for: f), m = slot.meta, others = Array(files.dropFirst())
            let folder = f.folderRoute.flatMap { Screens.has($0) ? $0 : nil }
            if f.isScrapable {
                Section {
                    Button { router.push(.match(.init(item: f, others: others))) } label: { Label(L("match.titleFix"), icon: .search) }
                    Button { router.push(.matchCustom(.init(item: f, others: others, start: .custom))) } label: { Label(L("match.customInfo"), icon: .pencil) }
                    // What the user wrote isn't matched again.
                    if m?.custom != true { Button { Matching.rescrape(files) } label: { Label(L("menus.rescrape"), icon: .sync) } }
                    if let m, !m.isRemoved { Button { Matching.remove(files) } label: { Label(L("detail.removeMatch"), icon: .circleMinus) } }
                    if m?.locked == true || m?.custom == true || slot.isRemoved { Button { Matching.reset(files) } label: { Label(L("match.restoreAuto"), icon: .rotateCcw) } }
                }
            }
            if let folder { Button { router.push(folder) } label: { Label(L("menus.openFolder"), icon: .folderOpen) } }
        }
    }
}

struct FileEpisodeCard: View {
    let episode: FileShowModel.Episode
    var isCurrent = false
    var hasStories = true
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(PlayerSession.self) private var session
    var body: some View {
        let f = episode.item, w = FileShowModel.words(episode), on = model.isWatched(f)
        EpisodeCard(number: w.number, title: w.title, image: w.still, detail: [Clock.runtime(w.length), w.going > 0 && w.length > 0 ? Clock.left(Int(Double(w.length) * (1 - w.going))) : ""],
                    overview: w.overview, progress: w.going, watched: on, isCurrent: isCurrent, hasStories: hasStories) { if !isCurrent { router.push(.file(f)) } } menu: {
            Button { session.play(file: f) } label: { Label(L(w.going > 0 ? "detail.resume" : "common.play"), icon: .play) }
            if w.going > 0 { Button { session.play(file: f, fromStart: true) } label: { Label(L("detail.fromStart"), icon: .rotateCcw) } }
            if !isCurrent { Button { router.push(.file(f)) } label: { Label(L("home.openPage"), icon: .info) } }
            Button { model.setWatched([f], !on) } label: { Label(L(on ? "ms.markUnplayed" : "ms.markPlayed"), icon: on ? .eyeOff : .eye) }
        }
        .accessibilityIdentifier("episode.\(episode.season).\(episode.episode)")
    }
}
