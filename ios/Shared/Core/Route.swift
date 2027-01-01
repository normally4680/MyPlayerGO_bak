extension Route {
    /// A folder of a file server or of this device: whose, and which. A server's
    /// own page is its first folder.
    private var folder: (place: String, path: String)? {
        switch self {
        case .server(let id): ("server " + id, "")
        case .folder(let id, let path): ("server " + id, path.trimmingCharacters(in: ["/"]))
        case .shortcut(let id, let path): ("shortcut " + id, path.trimmingCharacters(in: ["/"]))
        default: nil
        }
    }

    func isSameFolder(as o: Route) -> Bool { folder.map { a in o.folder.map { a == $0 } ?? false } ?? false }

    /// How many of the open pages stay when one goes up to this folder: up to
    /// the last one that shows it. Where none does (one came straight to a folder
    /// deep down) those that don't belong to this server's folders; it is new then.
    func climb(from pages: [Route?]) -> (keep: Int, isNew: Bool) {
        if let i = pages.lastIndex(where: { $0?.isSameFolder(as: self) == true }) { return (i + 1, false) }
        let below = pages.reversed().prefix { $0?.folder?.place == folder?.place }.count
        return (pages.count - below, true)
    }
}

/// A place in the app: something that opens as a page.
enum Route: Hashable {
    /// A server's start page (media server) or root folder (file server).
    case server(String)
    /// A folder on a file server; `path` as the backend writes it.
    case folder(server: String, path: String)
    /// A folder on this device.
    case shortcut(String, path: String)
    /// A library of a media server, or a genre in it.
    case library(server: String, item: API.MSItem, genre: String = "")
    /// A film, series, season or album of a media server. What the list knows of
    /// it shows at once.
    case item(API.MSItem)
    case person(server: String, id: String, name: String)
    /// A film or series put together from files.
    case file(API.MediaItem)
    /// The page of this very file, picked in its folder: not of the version
    /// that was seen last.
    case picked(API.MediaItem)
    case history, favorites, downloads, servers, tickets
    /// 日历: what airs this week; and a show of it.
    case calendar
    case airing(API.CalendarItem)
}
