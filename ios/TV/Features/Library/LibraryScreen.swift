import SwiftUI

/// 我的: what was played and what one likes. The pinned folders and 日历 stand in
/// the sidebar; nothing is downloaded to a television, whose system empties the
/// app's folders.
struct MineScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @FocusState private var firstHasFocus: Bool

    private struct Played: Identifiable { let entry: API.HistoryEntry; var id: API.HistoryEntry { entry } }

    var body: some View {
        let liked = HomeContent.favorites(model)
        let played = model.history.sorted { $0.playedAt > $1.playedAt }.prefix(20).map(Played.init)
        let isBare = liked.isEmpty && played.isEmpty
        ZStack {
            AmbientBackground()
            // With the focus nowhere 返回 would leave the app, not open the sidebar.
            if isBare { Notice(.heart, L("ms.listEmpty")).focusable().focusEffectDisabled().accessibilityIdentifier("mine.empty").transition(.opacity) } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Measure.rows) {
                        if !played.isEmpty { Rail(L("nav.history"), .thumb, items: played, more: { router.push(.history) }, first: $firstHasFocus) { HistoryCard(entry: $0.entry) } }
                        if !liked.isEmpty { Rail(L("nav.favorites"), items: Array(liked.prefix(24)), more: { router.push(.favorites) }, first: played.isEmpty ? $firstHasFocus : nil) { TileCard(tile: $0) } }
                    }
                    .padding(.bottom, Measure.bottom)
                }
                .pageScroll()
                .belowTheSign()
                // Into the page to its first card.
                .defaultFocus($firstHasFocus, true, priority: .userInitiated)
                .transition(.opacity)
            }
        }
        .motion(.fade, value: isBare)
        .whenOpen(id: model.mediaServers.map(\.id)) {
            await withTaskGroup(of: Void.self) { g in
                g.addTask { await LibraryStore.shared.load() }
                for s in model.mediaServers { g.addTask { await MediaServers.shared.refresh(s.id, olderThan: 60) } }
            }
        }
    }
}

/// Under the servers of 媒体库: the folders of the home page. What a media server
/// holds is on its own page.
struct FolderRow: View {
    var body: some View {
        let folders = LibraryStore.shared.shelves
        if !folders.isEmpty { Rail(L("shell.folders"), .thumb, items: folders) { FolderCard(shelf: $0) } }
    }
}

/// A library with its picture and what it holds.
struct LibraryCard: View {
    let view: API.MSItem
    @Environment(Router.self) private var router
    @Environment(AppModel.self) private var model
    var body: some View {
        let on = model.isOnHome(view.serverId, "/" + view.id)
        // A library without a picture has the one of its newest film.
        let image = [view.posterUrl, view.wideImage, newest].first { !$0.isEmpty } ?? ""
        TVCard(title: view.name, subtitle: view.libraryCount, art: TVArtwork(image: image, shape: .thumb, icon: view.icon),
               action: { router.push(.library(server: view.serverId, item: view)) }) {
            Button { model.setOnHome(view.serverId, "/" + view.id, !on) } label: { Label(L(on ? "menus.removeFromHome" : "tv.home.addTo"), icon: .home) }
        }
        .accessibilityIdentifier("library." + view.name)
    }

    private var newest: String {
        let row = MediaServers.shared.home(view.serverId).value?.latest.first { $0.view.id == view.id }?.items ?? []
        return row.lazy.map(\.wideImage).first { !$0.isEmpty } ?? row.first?.posterUrl ?? ""
    }
}

/// A folder of films, with the picture of the newest one that has any.
private struct FolderCard: View {
    let shelf: LibraryStore.Shelf
    @Environment(Router.self) private var router
    @Environment(AppModel.self) private var model
    var body: some View {
        let image = shelf.works.prefix(12).lazy.compactMap { w -> String? in
            let i = w.sample.dressed(with: MetaStore.shared.slot(for: w.sample).meta)
            return i.backdropUrl.isEmpty ? nil : i.backdropUrl
        }.first ?? ""
        TVCard(title: shelf.name, subtitle: L("ms.libItems", ["count": shelf.works.count]), art: TVArtwork(image: image, shape: .thumb, icon: .folder),
               action: { router.push(.files(shelf)) }) {
            Button { router.push(shelf.route) } label: { Label(L("menus.openFolder"), icon: .folderOpen) }
            if !shelf.server.isEmpty { Button { model.setOnHome(shelf.server, shelf.path, false) } label: { Label(L("menus.removeFromHome"), icon: .home) } }
        }
        .accessibilityIdentifier("folder.shelf." + shelf.name)
    }
}

/// A media server's own start page.
struct ServerHomeScreen: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var stage = Stage()
    @State private var isSlow = false

    var body: some View {
        let home = MediaServers.shared.home(id), live = MediaServers.shared
        let h = home.value ?? API.MSHome()
        let resume = h.resume.map(live.live).filter { !$0.played }, next = h.nextUp.map(live.live).filter { n in !n.played && !resume.contains { $0.id == n.id } }
        let liked = h.favorites.map(live.live).filter(\.favorite), latest = h.latest.filter { !$0.items.isEmpty }
        let heroes = Array(h.featured.map(live.live).lazy.compactMap { HeroItem(.server($0)) }.prefix(8))
        StagePage(stage: stage, heroes: heroes, isBare: h.views.isEmpty && resume.isEmpty && latest.isEmpty) {
            if !resume.isEmpty { Rail(L("home.continueWatching"), .thumb, items: resume, more: { list(.resume, L("home.continueWatching")) }) { ServedContinueCard(item: $0) } }
            if !h.views.isEmpty { Rail(L("library.libraries"), .thumb, items: h.views) { LibraryCard(view: $0) } }
            if !next.isEmpty { Rail(L("home.mediaCenter.nextUp"), .thumb, items: next.map(Tile.server)) { TileCard(tile: $0, shape: .thumb) } }
            ForEach(latest, id: \.view.id) { s in
                let shape: CardShape = s.view.collectionType == "homevideos" ? .thumb : s.view.collectionType == "music" ? .square : .poster
                Rail(L("home.mediaCenter.recentlyAddedIn", ["name": s.view.name]), shape, items: s.items.map(Tile.server), more: { router.push(.library(server: id, item: s.view)) }) { TileCard(tile: $0, shape: shape) }
            }
            if !liked.isEmpty { Rail(L("nav.favorites"), items: liked.map(Tile.server), more: { list(.favorites, L("nav.favorites")) }) { TileCard(tile: $0) } }
        } bare: {
            ZStack {
                if let e = home.error { Notice(.server, model.server(id)?.displayName ?? "", e, action: L("common.retry")) { Task { await MediaServers.shared.refresh(id) } } }
                else if home.value != nil { Notice(.library, L("ms.listEmpty")) }
                else if isSlow { ProgressView().controlSize(.large).transition(.opacity) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(AmbientBackground())
        .toolbar(.hidden, for: .tabBar)
        .whenOpen { await MediaServers.shared.refresh(id, olderThan: 30) }
        .task { try? await Task.sleep(for: .milliseconds(250)); if !Task.isCancelled { withMotion(.fade) { isSlow = true } } }
        .onChange(of: model.history.first?.playedAt) { Task { try? await Task.sleep(for: .seconds(1.2)); await MediaServers.shared.refreshContinue(id) } }
    }

    private func list(_ k: API.MSItem.ListKind, _ name: String) { router.push(.library(server: id, item: .list(k, server: id, name: name))) }
}

/// 继续观看 of one server: it goes on at once, as on the home page.
private struct ServedContinueCard: View {
    let item: API.MSItem
    @Environment(PlayerSession.self) private var session
    var body: some View {
        let i = MediaServers.shared.live(item)
        TVCard(title: i.cardTitle, subtitle: [i.isEpisode ? i.episodeLabel : "", Clock.left(i.runtimeSec - i.positionSec)].filter { !$0.isEmpty }.joined(separator: "  "),
               art: TVArtwork(image: i.wideImage.isEmpty ? i.posterUrl : i.wideImage, shape: .thumb, icon: i.icon, progress: i.progress, logo: i.cardLogo, namesItself: i.namesItself), words: .inside,
               action: { session.play(i) }) { ServerMenu(item: i) }
    }
}
