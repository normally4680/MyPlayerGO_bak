#if DEBUG
import Foundation

extension DebugSetup {
    private static var hasShown = false

    /// `-show <server>/<name>`, `-show files:<name>`, `-show person:<name>`: straight
    /// to a page, once the data is there. As on iOS (App/Core/DebugPages.swift).
    /// `demo:bare`, `demo:long`, `demo:poster`, `demo:seasons`: what the lab doesn't have.
    static func show() async {
        guard !hasShown else { return }
        hasShown = true
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "-show"), i + 1 < args.count else { return }
        let what = args[i + 1], router = Router.shared
        if what.hasPrefix("person:") { router.go(.home, .place(.person(server: "", id: "", name: String(what.dropFirst(7))))); return }
        if what == "demo:poster" { await MediaServers.shared.refresh("lab-jellyfin", all: true) }
        if what == "calendar" { router.go(.calendar); return }
        if what.hasPrefix("demo:") { router.go(.home, .place(.item(demo(String(what.dropFirst(5)))))); return }
        if what.hasPrefix("files:") {
            let name = String(what.dropFirst(6))
            await LibraryStore.shared.load()
            for _ in 0..<40 {
                if let w = LibraryStore.shared.shelves.lazy.flatMap(\.works).first(where: { $0.sample.path.contains(name) || $0.folders.contains { $0.path.contains(name) } }) { router.go(.home, .place(.file(w.routeItem))); return }
                try? await Task.sleep(for: .milliseconds(500))
            }
            return
        }
        let parts = what.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        if let v = try? await Backend.shared.msHome(parts[0]).views.first(where: { $0.name == parts[1] }) { router.go(.home, .place(.library(server: parts[0], item: v))); return }
        var q = API.MSQuery()
        (q.search, q.recursive, q.types) = (parts[1], true, ["Movie", "Series", "Episode", "BoxSet"])
        if let f = try? await Backend.shared.msItems(parts[0], q: q).items.first { router.go(.home, .place(.item(f))) }
    }

    private static func demo(_ what: String) -> API.MSItem {
        var i = API.MSItem(), d = API.ItemDetail()
        (i.id, i.serverId, i.type, i.name, i.year, i.runtimeSec) = ("demo-" + what, "lab-jellyfin", "Movie", "没有图片的电影", 1962, 7260)
        let story = "一位年老的钟表匠在冬天的最后一夜收到一封没有署名的信，信里只有一把钥匙和一张四十年前的车票。他沿着旧铁路一站一站往回走，遇见的每个人都认识年轻时的他，却没有人记得他后来的样子。"
        switch what {
        case "long":
            (i.name, i.overview) = ("奇爱博士，或者：我如何学会停止恐惧并爱上炸弹，以及在那之后漫长得不可思议的许多个冬天里发生的所有事情的完整记录（导演剪辑版）", String(repeating: story, count: 14))
            (i.positionSec, d.tagline, i.rating, d.criticRating, i.officialRating) = (3000, "一把钥匙，一张车票，一个没有人记得的名字，和一条再也没有火车经过的铁路。", 8.6, 98, "PG-13")
            i.genres = ["剧情", "战争", "喜剧"]
        case "poster": (i.name, i.overview, i.posterUrl) = ("只有海报的电影", story, AppModel.shared.mediaServers.first.flatMap { MediaServers.shared.home($0.id).value?.latest.first?.items.first?.posterUrl } ?? "")
        case "seasons":
            (i.type, i.name, i.overview, i.episodeCount) = ("Series", "二十季的剧集", story, 440)
            let all = (1...20).map { s -> (season: API.MSItem, episodes: [API.MSItem]) in
                var x = API.MSItem()
                (x.id, x.serverId, x.type, x.index, x.seriesId, x.unplayedCount) = ("demo-s\(s)", i.serverId, "Season", s, i.id, s < 13 ? 0 : 22)
                return (x, (1...22).map { n in
                    var e = API.MSItem()
                    (e.id, e.serverId, e.type, e.index, e.parentIndex, e.seasonId, e.seriesId, e.seriesName) = ("demo-s\(s)e\(n)", i.serverId, "Episode", n, s, x.id, i.id, i.name)
                    (e.name, e.runtimeSec, e.episodeLabel, e.played, e.premiereDate) = (n == 8 ? "标题长得一行放不下的那一集，从早晨一直讲到第二天的晚上" : "第 \(n) 夜", 2700, String(format: "S%02dE%02d", s, n), s < 13 || s == 13 && n < 9, "2012-03-\(String(format: "%02d", n))")
                    if n % 3 != 0 { e.overview = story }
                    if s == 13, n == 9 { e.positionSec = 1200 }
                    return e
                })
            }
            ServerSeriesModel.know(i, all, next: all[12].episodes[8])
            return i
        default: break
        }
        if what != "error" { ServerFilmModel.know(i, d) }
        return i
    }
}
#endif
