import SwiftUI

/// What each tab and page shows, one line each. A tab is there once it has its
/// screen; a place without one is never linked to (`has`).
enum Screens {
    @ViewBuilder static func tab(_ t: TVTab) -> some View {
        switch t {
        case .home: HomeScreen()
        case .library: MineScreen()
        case .calendar: CalendarScreen()
        case .pin(let id): if let p = AppModel.shared.shownPins.first(where: { $0.id == id }) { place(p.route) }
        case .files: ServersScreen()
        case .live: LiveScreen()
        case .settings: SettingsScreen()
        case .playing: MusicScreen(isPage: true)
        case .search: SearchScreen()
        }
    }

    @ViewBuilder static func page(_ p: Page) -> some View {
        switch p {
        case .place(let r): place(r)
        case .addServer: AddServerScreen()
        case .editServer(let s, let isNew): ServerEditor(server: s, isNew: isNew)
        case .settings(let p): p.tvPage
        case .setting(let d): d.page
        case .live(let p): p.page
        case .flow: EmptyView() // steps of a FlowView
        case .shares(let s, let all): SharesScreen(server: s, shares: all)
        case .speedTest(let t): SpeedTestScreen(target: t)
        case .online(let c): OnlineScreen(candidate: c)
        case .match(let r): MatchScreen(request: r)
        case .matchConfirm(let r, let c, let season, let episode): MatchConfirm(request: r, candidate: c, season: season, episode: episode)
        case .matchCustom(let r): CustomInfoScreen(request: r)
        }
    }

    @ViewBuilder static func place(_ r: Route) -> some View {
        switch r {
        case .server(let id) where AppModel.shared.server(id)?.isMediaServer == true: ServerHomeScreen(id: id)
        case .library(let id, let item, let genre): if id.isEmpty { FolderWallScreen(id: item.id, name: item.name) } else { ServerWallScreen(item, genre: genre) }
        case .history: HistoryScreen()
        case .favorites: FavoritesScreen()
        case .calendar: CalendarScreen()
        case .airing(let i): AiringScreen(item: i)
        case .server(let id): FolderScreen(server: id, path: "/")
        case .folder(let id, let path): FolderScreen(server: id, path: path)
        case .item(let i): ServerItemScreen(item: i)
        case .file(let i), .picked(let i): FileItemScreen(item: i, isPicked: r == .picked(i))
        case .person(let server, let id, let name): PersonScreen(server: server, id: id, name: name)
        default: EmptyView()
        }
    }

    /// Whether a place has its screen: only such a one is linked to.
    static func has(_ r: Route) -> Bool {
        switch r {
        case .server, .folder, .library, .item, .file, .picked, .person, .history, .favorites, .calendar, .airing: true
        default: false
        }
    }
}

extension TVTab {
    var title: String {
        switch self {
        case .home: L("nav.home")
        case .library: L("shell.mine")
        case .files: L("common.library")
        case .calendar: L("nav.calendar")
        case .pin(let id): AppModel.shared.shownPins.first { $0.id == id }?.name ?? ""
        case .live: L("shell.iptv")
        case .search: L("nav.search")
        case .settings: L("nav.settings")
        case .playing: L("player.playlist.nowPlaying")
        }
    }
    var icon: IconName {
        switch self { case .home: .home; case .library: .heart; case .files: .library; case .calendar: .calendar; case .pin: .folder; case .live: .tv; case .search: .search; case .settings: .settings; case .playing: .audioLines }
    }
}
