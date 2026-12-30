/// The pages of the settings, and what the search calls them.
enum SettingsPage: String, CaseIterable, Identifiable, Hashable {
    case account, trakt, bangumi, appearance, playback, subtitles, translation, online, danmaku, library, live, network, downloads, data, about
    var id: Self { self }

    var title: String {
        switch self {
        case .account: L("account.accountAndSync")
        case .trakt: "Trakt"
        case .bangumi: "Bangumi"
        #if os(tvOS)
        // Always dark: what is left of the look is the home page.
        case .appearance: L("nav.home")
        case .live: L("shell.iptv")
        #else
        case .appearance: L("settings.sections.appearance")
        case .live: L("iptv.nav")
        #endif
        case .playback: L("settings.sections.playback")
        case .subtitles: L("settings.sections.fonts")
        case .translation: L("subTrans.name")
        case .online: L("onlineSubs.title")
        case .danmaku: L("danmaku.title")
        case .library: L("prefs.library")
        case .network: L("prefs.network")
        case .downloads: L("downloads.settings.group")
        case .data: L("prefs.data")
        case .about: L("settings.sections.about")
        }
    }
    var icon: IconName {
        switch self {
        case .account: .userRound
        case .trakt: .history
        case .bangumi: .tv
        #if os(tvOS)
        case .appearance: .home
        #else
        case .appearance: .appearance
        #endif
        case .playback: .playPause
        case .subtitles: .subtitles
        case .translation: .languages
        case .online: .search
        case .danmaku: .messageSquare
        case .library: .library
        case .live: .tv
        case .network: .database
        case .downloads: .download
        case .data: .history
        case .about: .info
        }
    }
    static let groups: [[SettingsPage]] = [[.appearance], [.playback, .subtitles, .translation, .online, .danmaku], [.library, .live, .network, .downloads], [.data, .about]]
}
