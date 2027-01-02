import PlayerEngine
import SwiftUI

/// A film (every version of it), or one episode, made of files.
struct FileFilmScreen: View {
    let item: API.MediaItem
    @State private var facts = FileFacts()
    @State private var picked: String?
    @State private var tracks = TrackChoice()
    @State private var match: MatchRequest?
    @State private var shown: API.MediaItem?
    @State private var way = 1
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(PlayerSession.self) private var session

    /// Another episode came into the page.
    init(item: API.MediaItem, isPicked: Bool = false) {
        self.item = item
        _picked = State(initialValue: isPicked ? item.path : nil)
    }

    private func exchange() {
        let all = LibraryStore.shared.work(of: item)?.files ?? [], old = shown ?? item
        way = (all.firstIndex { $0.path == item.path } ?? 0) < (all.firstIndex { $0.path == old.path } ?? 0) ? -1 : 1
        withAnimation(Motion.isReduced ? .easeOut(duration: 0.18) : .smooth(duration: 0.42)) { shown = item; picked = nil; tracks = TrackChoice() }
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
        let own = model.settings.showScrapedTitle
        let still = m?.stillUrl ?? ""
        return DetailPage(title: isEpisode && own ? m!.title : i.shownTitle, backdrop: isEpisode && !still.isEmpty ? still : m?.backdropUrl.isEmpty == false ? facts.backdrop(of: m) : file.backdropUrl.isEmpty ? file.frame : file.backdropUrl,
                   poster: i.posterUrl, logo: own ? m?.logoUrl ?? "" : "", isLogoSettled: slot.isKnown, awaitsArt: file.awaitsMatch, icon: isEpisode ? .tv : file.hasBlurayMenu ? .disc : .film, subject: item.path) { l in
            Exchange(id: item.path, way: way, alignment: l.centered ? .top : .topLeading) { head(file, m, versions, isEpisode, l) }
        } content: { l in
            let story = isEpisode && !(m?.episodeOverview.isEmpty ?? true) ? m!.episodeOverview : m?.overview ?? ""
            Exchange(id: item.path, way: way, alignment: .topLeading, spacing: 32) { Story(tagline: isEpisode ? "" : m?.tagline ?? "", text: story, layout: l) }
            if let g = m?.genres, !g.isEmpty { ChipFlow(items: g.map { x in .init(name: x) { router.search(x) } }).padding(.horizontal, l.margin) }
            if slot.isKnown, m == nil || m!.isRemoved, file.isScrapable, model.settings.scrapeEnabled { unmatched(file, l, isRemoved: m != nil || slot.isRemoved) }
            if isEpisode, let work, work.isShow, work.files.count > 1 {
                Shelf(L("detail.episodes"), .thumb, items: work.files) { f in FileEpisodeCard(file: f).opacity(f.path == file.path ? 0.5 : 1) }
            }
            if let m { PeopleShelf(people: FilePeople.of(m), layout: l) }
            StillsShelf(of: slot.isKnown ? .init(file: file, m) : nil)
            FactRows(Fact.of(file: file, m), router: router, layout: l)
            MediaInfoSection(MediaInfo(file: file, details: FileDetails.shared.slot(for: file).details), layout: l, target: .file(file))
        }
        .task(id: file.path + (m?.backdropUrl ?? "")) { if !isEpisode { await facts.sharpen(MetaStore.key(file), m) } }
        // The one shown first, then the others: their names tell them apart.
        .task(id: [file.path] + versions.map(\.path)) { await FileDetails.shared.load([file] + versions.filter { $0.path != file.path }, beside: session) }
        .filmFrame(file)
        .onChange(of: file.path) { tracks = TrackChoice() }
        .sheet(item: $match) { MatchSheet(request: $0) }
    }

    @ViewBuilder private func head(_ f: API.MediaItem, _ m: API.MetaView?, _ versions: [API.MediaItem], _ isEpisode: Bool, _ l: DetailLayout) -> some View {
        let center = l.centered
        let p = model.progress(of: f), going = p > 0.02 && p < Continue.done ? p : 0
        let known = FileDetails.shared.slot(for: f).details
        let length = [Int(model.entry(of: f)?.durationSec ?? 0), f.durationSec, Int(known?.duration ?? 0)].first { $0 > 0 } ?? 0
        let year = m?.year ?? f.dressed(with: nil).year
        let watched = model.isWatched(f), liked = model.isFavorite(f.id)
        if isEpisode, let m {
            VStack(alignment: center ? .center : .leading, spacing: 3) {
                // By its whole name it is the page's title already.
                if f.rawName == nil { Text(verbatim: m.episodeTitle.isEmpty || !model.settings.showScrapedTitle ? f.title : m.episodeTitle).font(.system(.title3, weight: .semibold)).foregroundStyle(.white).multilineTextAlignment(center ? .center : .leading) }
                Text(verbatim: m.season > 0 ? L("detail.seasonEpisode", ["season": m.season, "episode": m.episode]) : L("detail.specialN", ["n": m.episode])).font(.system(.subheadline, weight: .medium)).foregroundStyle(.white.opacity(0.7))
            }
        }
        FactsAndScores(isWide: l.isWide) {
            FactLine(facts: [year > 0 ? String(year) : "", !l.isWide && going > 0 && length > 0 ? Clock.left(Int(Double(length) * (1 - going))) : Clock.runtime(length > 0 ? length : (m?.runtimeMin ?? 0) * 60)], certificate: m?.officialRating ?? "", centered: center)
            ScoreLine(scores: Score.all(own: m?.rating ?? 0, from: m.map { MatchSource.name($0.source) } ?? ""), awaits: f.awaitsMatch, centered: center)
        }
        SpecRow(hasBadges: !f.features.isEmpty, hasChoices: true, isWide: l.isWide) { FileBadges(file: f, centered: center) } choices: { choices(f, versions) }
        ActionRow(fills: !l.isWide) {
            PlayButton(title: L(going > 0 ? "detail.resume" : "common.play"), detail: going > 0 && length > 0 ? Clock.left(Int(Double(length) * (1 - going))) : "", progress: going, wide: !l.isWide) { session.play(file: f, tracks: tracks) }
        } discs: {
            HeartButton(isOn: liked) { model.toggleFavorite(f.id) }
            RoundButton(.check, L(watched ? "ms.markUnplayed" : "ms.markPlayed"), isOn: watched) { model.setWatched([f], !watched) }.accessibilityIdentifier("detail.watched")
            if model.canDownload(f) { DownloadDisc(item: MetaStore.shared.dressed(f)) }
            DetailMenu {
                if going > 0 { Button { session.play(file: f, fromStart: true, tracks: tracks) } label: { Label(L("detail.fromStart"), icon: .rotateCcw) } }
                MatchMenu(files: [f], request: $match)
                InfoButton(.file(f))
                Button { Task { await Tickets.shared.offer(TicketSource.of(f)) } } label: { Label(L("ticket.make"), icon: .ticket) }
                Section {
                    if let r = f.folderRoute { Button { router.push(r) } label: { Label(L("menus.openFolder"), icon: .folderOpen) } }
                    Button { UIPasteboard.general.string = MetaStore.shared.dressed(f).shownTitle; Toast.show(L("common.copied"), icon: .check) } label: { Label(L("detail.copyName"), icon: .copy) }
                }
            }
        }
        if model.canDownload(f) { DownloadNote(item: f) }
    }

    /// Version, audio, subtitles. 字幕 is always there (files beside the film
    /// have some too), so the line keeps its place while the file is read.
    @ViewBuilder private func choices(_ f: API.MediaItem, _ versions: [API.MediaItem]) -> some View {
        let d = FileDetails.shared.slot(for: f).details
        let audio = d?.audio ?? [], subs = d?.subtitles ?? []
        let names = API.MediaItem.names(versions)
        if versions.count > 1 {
            ChoiceIcon(icon: .layers, label: L("detail.version"), value: names[versions.firstIndex { $0.path == f.path } ?? 0], isSet: picked == f.path) {
                ForEach(Array(zip(names, versions)), id: \.1.path) { n, v in MenuOption(n, MetaStore.fileName(v.path), isOn: v.path == f.path) { withMotion(.quick) { picked = v.path } } }
            }
            .accessibilityIdentifier("detail.version")
        }
        if audio.count > 1 {
            ChoiceIcon(icon: .audioLines, label: L("detail.audio"), value: tracks.audio.flatMap { audio.indices.contains($0) ? PlayerText.name(audio[$0]) : nil } ?? L("detail.auto"), isSet: tracks.audio != nil) {
                MenuOption(L("detail.auto"), isOn: tracks.audio == nil) { tracks.audio = nil }
                ForEach(Array(audio.enumerated()), id: \.offset) { n, t in MenuOption(PlayerText.name(t), PlayerText.details(t).joined(separator: "  "), isOn: tracks.audio == n) { tracks.audio = n } }
            }
            .accessibilityIdentifier("detail.audio")
            .transition(.opacity)
        }
        ChoiceIcon(icon: .subtitles, label: L("detail.subtitles"), value: subtitleName(subs), isSet: tracks.subtitle != .automatic) {
            MenuOption(L("detail.auto"), isOn: tracks.subtitle == .automatic) { tracks.subtitle = .automatic }
            MenuOption(L("detail.noSubtitles"), isOn: tracks.subtitle == .off) { tracks.subtitle = .off }
            ForEach(Array(subs.enumerated()), id: \.offset) { n, t in MenuOption(PlayerText.name(t), PlayerText.details(t).joined(separator: "  "), isOn: tracks.subtitle == .track(n)) { tracks.subtitle = .track(n) } }
        }
        .accessibilityIdentifier("detail.subtitles")
    }

    private func subtitleName(_ subs: [SubtitleTrack]) -> String {
        switch tracks.subtitle { case .automatic: L("detail.auto"); case .off: L("detail.subtitlesOff"); case .track(let n): subs.indices.contains(n) ? PlayerText.name(subs[n]) : L("detail.subtitles"); case .beside: L("detail.subtitles") }
    }

    private func unmatched(_ f: API.MediaItem, _ l: DetailLayout, isRemoved: Bool) -> some View {
        let looks = !isRemoved && f.awaitsMatch
        return VStack(alignment: l.centered ? .center : .leading, spacing: 14) {
            HStack(spacing: 10) {
                if looks { Spinner(size: 18).blurFade() }
                Text(verbatim: L(looks ? "detail.looking" : isRemoved ? "match.unmatched" : "detail.unmatched")).contentTransition(.opacity)
            }
            .font(.callout).foregroundStyle(.ink2)
            if !looks { SoftButton(L("match.titleFix"), icon: .search) { match = .init(item: f) }.transition(.opacity) }
        }
        .motion(.fade, value: looks)
        .task(id: "\(f.path) \(looks)") { await MetaStore.shared.follow(f) }
        .frame(maxWidth: .infinity, alignment: l.centered ? .center : .leading).padding(.horizontal, l.margin)
    }
}

/// The badges of a file: what it says of itself, until then what its name says.
/// The line keeps its height while nothing is known.
struct FileBadges: View {
    let file: API.MediaItem
    let centered: Bool

    var body: some View {
        let all = file.features
        ZStack(alignment: centered ? .center : .leading) {
            Badge(.hdr10).hidden()
            Lines(spacing: 6, lineSpacing: 6, centered: centered) { ForEach(all) { Badge($0).transition(.opacity) } }.foregroundStyle(.white)
        }
    }
}

extension Router {
    /// The search with these words in it.
    func search(_ words: String) { query = words; go(.search) }
}

struct FileEpisodeCard: View {
    let file: API.MediaItem
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(PlayerSession.self) private var session
    var body: some View {
        let m = MetaStore.shared.slot(for: file).meta
        let zoom = "episode/" + file.path
        let p = model.progress(of: file)
        ThumbCard(file.rawName ?? m.map { ($0.episode > 0 ? "\($0.episode). " : "") + ($0.episodeTitle.isEmpty ? file.title : $0.episodeTitle) } ?? file.title, subtitle: Clock.runtime((m?.runtimeMin ?? 0) * 60),
                  image: FilePeople.still(m, file), icon: .tv, progress: p > 0.02 && p < Continue.done ? p : 0, watched: model.isWatched(file), zoom: zoom) {
            router.push(.file(file), zoom: zoom)
        } menu: { FileMenu(file: file) }
    }
}

/// What can be done with one file.
struct FileMenu: View {
    let file: API.MediaItem
    var opens = true
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(PlayerSession.self) private var session
    var body: some View {
        Button { session.play(file: file) } label: { Label(L("common.play"), icon: .play) }
        Button { session.play(file: file, fromStart: true) } label: { Label(L("detail.fromStart"), icon: .rotateCcw) }
        if opens { Button { router.push(.file(file)) } label: { Label(L("home.openPage"), icon: .info) } }
        InfoButton(.file(file))
        Section {
            let on = model.isWatched(file), liked = model.isFavorite(file.id)
            Button { model.setWatched([file], !on) } label: { Label(L(on ? "ms.markUnplayed" : "ms.markPlayed"), icon: on ? .eyeOff : .eye) }
            Button { model.toggleFavorite(file.id) } label: { Label(L(liked ? "detail.unfavorite" : "detail.favorite"), icon: liked ? .heartMinus : .heart) }
            if model.canDownload(file) { Button { model.download([MetaStore.shared.dressed(file)]) } label: { Label(L("common.download"), icon: .download) } }
        }
    }
}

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
