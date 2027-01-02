import SwiftUI

/// Something of a media server or of files, as a card.
struct TileCard: View {
    let tile: Tile
    var shape = CardShape.poster
    @Environment(Router.self) private var router
    @Environment(AppModel.self) private var model

    var body: some View {
        switch tile {
        case .server(let raw):
            let i = MediaServers.shared.live(raw)
            TVCard(title: i.cardTitle, subtitle: i.cardSubtitle,
                   art: TVArtwork(image: shape == .thumb ? (i.wideImage.isEmpty ? i.posterUrl : i.wideImage) : i.posterUrl, shape: shape, icon: i.icon,
                                  progress: i.progress, watched: i.played, count: i.isFolder && !i.played ? i.unplayedCount : 0, logo: shape == .thumb ? i.cardLogo : "", namesItself: i.namesItself),
                   words: words, ahead: i.backdropUrl, action: { router.push(.item(i)) }) { ServerMenu(item: i) }
        case .work(let w):
            let meta = MetaStore.shared.slot(for: w.sample).meta
            let look = WorkLook(w, meta: meta, cover: w.folders.first.flatMap { FolderCovers.shared.slot(.init(kind: $0.kind, id: $0.id), $0.path).cover?.posterUrl })
            let seen = w.isShow ? w.files.count { model.isWatched($0) } : 0
            TVCard(title: look.title, subtitle: look.subtitle,
                   art: TVArtwork(image: shape == .thumb ? look.wide : look.poster, shape: shape, icon: w.isShow ? .tv : .film,
                                  progress: w.isShow ? 0 : watching(w.sample), watched: w.isShow ? seen == w.files.count : model.isWatched(w.sample),
                                  count: w.isShow ? w.files.count - seen : 0, logo: shape == .thumb ? look.logo : ""),
                   words: words, ahead: meta?.backdropUrl ?? "", action: { router.push(.file(w.routeItem)) }) { WorkMenu(work: w) }
                .onAppear { if let f = w.folders.first { FolderCovers.shared.want(.init(kind: f.kind, id: f.id), f.path) } }
        }
    }

    /// An album's cover says neither its name nor whose it is.
    private var words: CardPlace { shape == .square ? .below : .inside }
    private func watching(_ i: API.MediaItem) -> Double { let p = model.progress(of: i); return p > 0.02 && p < Continue.done ? p : 0 }
}

/// One of 继续观看: it goes on at once, its page is in the menu.
struct ContinueCard: View {
    let entry: ContinueEntry
    @Environment(PlayerSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(AppModel.self) private var model

    var body: some View {
        switch entry.content {
        case .server(let raw):
            let i = MediaServers.shared.live(raw)
            card(i.cardTitle, i.isEpisode ? i.episodeLabel : "", i.wideImage.isEmpty ? i.posterUrl : i.wideImage, i.cardLogo, i.namesItself) { session.play(i) } menu: {
                Button { session.play(i, fromStart: true) } label: { Label(L("detail.fromStart"), icon: .rotateCcw) }
                Button { router.push(.item(i)) } label: { Label(L("home.openPage"), icon: .info) }
                Button { MediaServers.shared.setPlayed(i, true) } label: { Label(L("ms.markPlayed"), icon: .eye) }
                remove
            }
        case .file(let raw):
            let i = MetaStore.shared.dressed(raw), picture = i.backdropUrl.isEmpty ? i.posterUrl : i.backdropUrl, m = MetaStore.shared.known(raw), work = LibraryStore.shared.work(of: raw)
            card(m?.kind == "tv" && model.settings.showScrapedTitle ? m!.title : i.shownTitle, i.episodeLabel, picture.isEmpty ? FilmFrames.shared.slot(for: raw).image : picture, m?.wideLogo ?? "") { session.play(file: raw) } menu: {
                if !entry.isNext { Button { session.play(file: raw, fromStart: true) } label: { Label(L("detail.fromStart"), icon: .rotateCcw) } }
                Button { router.push(.file(work?.routeItem ?? raw)) } label: { Label(L("home.openPage"), icon: .info) }
                Button { model.setWatched([raw], true) } label: { Label(L("ms.markPlayed"), icon: .eye) }
                remove
            }
            .filmFrame(raw, progress: entry.progress, seconds: entry.seconds, isWanted: picture.isEmpty)
        }
    }

    private var remove: some View {
        Button(role: .destructive) { withMotion(.layout) { HomeLayout.shared.dismiss(entry.id) } } label: { Label(L("home.removeFromContinue"), icon: .x) }
    }

    private func card(_ title: String, _ episode: String, _ image: String, _ logo: String, _ namesItself: Bool = false, play: @escaping () -> Void, @ViewBuilder menu: () -> some View) -> some View {
        let rest = entry.isNext ? L("home.nextEpisode") : entry.left > 0 ? Clock.left(entry.left) : ""
        return TVCard(title: title, subtitle: [episode, rest].filter { !$0.isEmpty }.joined(separator: "  "),
                      art: TVArtwork(image: image, shape: .thumb, progress: entry.progress, logo: logo, namesItself: namesItself),
                      words: .inside, action: play, menu: menu)
    }
}

extension API.MSItem {
    /// For a wide card. A picture made for such a card has the lettering in it already.
    var cardLogo: String { thumbUrl.isEmpty && !backdropUrl.isEmpty ? logoUrl : "" }
    /// An episode's is a still of it.
    var namesItself: Bool { !thumbUrl.isEmpty && !isEpisode }
}

/// What can be done with an item of a media server.
struct ServerMenu: View {
    let item: API.MSItem
    var opens = true
    /// Not on the page of the series itself.
    var leadsToSeries = true
    @Environment(Router.self) private var router
    @Environment(PlayerSession.self) private var session

    var body: some View {
        let i = MediaServers.shared.live(item)
        if i.isPlayable, !i.isMusic {
            Button { session.play(i) } label: { Label(L(i.progress > 0 ? "detail.resume" : i.type == "Series" ? "ms.playNextEp" : "common.play"), icon: .play) }
            if i.progress > 0 { Button { session.play(i, fromStart: true) } label: { Label(L("detail.fromStart"), icon: .rotateCcw) } }
        }
        if i.type == "MusicAlbum" {
            Button { session.play(album: i) } label: { Label(L("common.play"), icon: .play) }
            Button { session.play(album: i, shuffled: true) } label: { Label(L("library.shuffle"), icon: .shuffle) }
        }
        if opens { Button { router.push(.item(i)) } label: { Label(L("home.openPage"), icon: .info) } }
        if leadsToSeries, i.isEpisode, !i.seriesId.isEmpty { Button { router.push(.item(i.series)) } label: { Label(L("detail.goToSeries"), icon: .tv) } }
        if !i.isMusic { Button { MediaServers.shared.setPlayed(i, !i.played) } label: { Label(L(i.played ? "ms.markUnplayed" : "ms.markPlayed"), icon: i.played ? .eyeOff : .eye) } }
        Button { MediaServers.shared.setFavorite(i, !i.favorite) } label: { Label(L(i.favorite ? "detail.unfavorite" : "detail.favorite"), icon: i.favorite ? .heartMinus : .heart) }
    }
}

struct WorkMenu: View {
    let work: Work
    @Environment(Router.self) private var router
    @Environment(PlayerSession.self) private var session
    @Environment(AppModel.self) private var model

    var body: some View {
        let next = work.isShow ? model.nextEpisode(work.files) : work.sample
        let all = work.files.allSatisfy { model.isWatched($0) }, fav = model.isFavorite(work.sample.id)
        Button { session.play(file: next, in: work.isShow ? work.files : []) } label: { Label(L("common.play"), icon: .play) }
        Button { router.push(.file(work.routeItem)) } label: { Label(L("home.openPage"), icon: .info) }
        Button { model.setWatched(work.files, !all) } label: { Label(L(all ? "ms.markUnplayed" : "ms.markPlayed"), icon: all ? .eyeOff : .eye) }
        Button { model.toggleFavorite(work.sample.id) } label: { Label(L(fav ? "detail.unfavorite" : "detail.favorite"), icon: fav ? .heartMinus : .heart) }
        if work.isShow { Button { Matching.rescrape(work) } label: { Label(L("menus.rescrape"), icon: .sync) } }
    }
}
