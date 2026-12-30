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
