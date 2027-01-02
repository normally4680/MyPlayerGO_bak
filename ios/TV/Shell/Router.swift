import Observation
import SwiftUI

/// What the sidebar leads to, named as on iOS and in the desktop's order:
/// `library` is 我的, `files` 媒体库 with every server.
enum TVTab: Hashable {
    case search, home, library, files, calendar, live, settings
    /// A folder the user pinned, by the pin's id: the ones of the desktop's sidebar.
    case pin(String)
    /// Only while music plays.
    case playing

    var isPin: Bool { if case .pin = self { true } else { false } }

    #if DEBUG
    init?(argument: String) {
        let all: [String: TVTab] = ["search": .search, "home": .home, "library": .library, "files": .files, "calendar": .calendar, "live": .live, "settings": .settings]
        guard let t = all[argument] else { return nil }
        self = t
    }
    #endif
}

/// A page on top of a tab's first one: a place of the app both apps know, or
/// one only the television has.
enum Page: Hashable {
    case place(Route)
    case addServer
    case editServer(API.MountServer, isNew: Bool)
    case shares(API.MountServer, [String])
    case speedTest(SpeedTarget)
    /// A film or show of TMDB that nobody here has.
    case online(API.Candidate)
    case settings(SettingsPage)
    case setting(SettingsDetail)
    case flow(FlowPage)
    case live(LivePlace)
    /// A file's match: the search, the one chosen, written by hand.
    case match(MatchRequest), matchConfirm(MatchRequest, API.Candidate, season: Int, episode: Int), matchCustom(MatchRequest)
}

/// Where the app is. Every page is opened through these paths, never through
/// `navigationDestination(item:)`: links on a page opened that way do nothing.
@Observable
final class Router {
    static let shared = Router()

    var tab = TVTab.home
    var paths: [TVTab: [Page]] = [:]

    func path(of t: TVTab) -> Binding<[Page]> { Binding { self.paths[t] ?? [] } set: { self.paths[t] = $0 } }

    func push(_ r: Route) { push(.place(r)) }
    func push(_ p: Page) {
        // Another episode comes in place of the open one: one step back is the series.
        if case .place(.item(let new)) = p, case .place(.item(let old))? = paths[tab]?.last, new.isEpisode, old.isEpisode { paths[tab]!.removeLast() }
        let t = tab
        if let o = Growth.shared.pressed { Growth.shared.grow(o, to: p) { self.paths[t, default: []].append(p) } } else {
            Growth.shared.forget(p)
            paths[t, default: []].append(p)
        }
    }
    /// The row of the settings that has the focus once its page is there; its text's key.
    var settingsFocus: String?
    /// Another account: what is open belongs to the one before.
    func forgetPages() {
        paths = paths.filter { $0.key == .settings }
        if tab.isPin { tab = .home }
    }
    func pop() { if paths[tab]?.isEmpty == false { paths[tab]!.removeLast() } }
    /// Up to a folder that lies above the open one, in one go: as it was left, where it is open.
    func climb(to r: Route) {
        let all = paths[tab] ?? [], (keep, isNew) = r.climb(from: all.map { if case .place(let p) = $0 { p } else { nil } })
        paths[tab] = Array(all.prefix(keep)) + (isNew ? [.place(r)] : [])
    }
    /// Back to the page the match was opened from.
    func endMatch() {
        paths[tab]?.removeAll { switch $0 { case .match, .matchConfirm, .matchCustom: true; default: false } }
    }
    /// Instead of all pages that are open.
    func replace(_ p: Page) { paths[tab] = [p] }
    func go(_ t: TVTab, _ p: Page? = nil) { paths[t] = p.map { [$0] } ?? []; tab = t }
    #if DEBUG
    /// `-tab files`: tests and pictures start there.
    init() {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "-tab"), i + 1 < a.count, let t = TVTab(argument: a[i + 1]) { tab = t }
    }
    #endif
    var top: Page? { paths[tab]?.last }
}
