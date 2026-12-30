import SwiftUI

@Observable
final class ServerSeriesModel {
    private(set) var item: API.MSItem
    private(set) var detail: API.ItemDetail?
    private(set) var seasons: [API.MSItem] = []
    private(set) var episodes: [String: [API.MSItem]] = [:]
    private(set) var next: API.MSItem?
    private(set) var similar: [API.MSItem] = []
    private(set) var features: [Feature] = []
    private(set) var error: String?
    private(set) var isRead = false
    var season = "" { didSet { if season != oldValue, episodes[season] == nil { Task { await loadSeason(season) } } } }
    @ObservationIgnored fileprivate static var kept: [String: ServerSeriesModel] = [:]

    init(_ i: API.MSItem) {
        // An episode or season only knows its series by name.
        item = i.type == "Season" ? i.series : i
        season = i.type == "Season" ? i.id : i.seasonId
        guard let k = Self.kept[i.serverId + "|" + item.id] else { return }
        (item, detail, seasons, episodes, next, similar, features) = (k.item, k.detail, k.seasons, k.episodes, k.next, k.similar, k.features)
        isRead = true
        if season.isEmpty { season = k.season }
    }

    func load() async {
        let b = Backend.shared, asked = Date.now, s = item.serverId, id = item.id
        do {
            async let one = b.msItem(s, id: id)
            async let all = b.msSeasons(s, seriesID: id)
            async let nextUp = try? b.msNextUp(s, seriesID: id)
            let (i, list, n) = try await (one, all, nextUp)
            MediaServers.shared.settle([i] + list, asked: asked)
            withMotion(.fade) {
                if i != item { item = i }
                isRead = true
                if list != seasons { seasons = list }
                if (n ?? nil) != next { next = n ?? nil }
                // Where the next episode is, else the first real season.
                if season.isEmpty || !list.contains(where: { $0.id == season }) { season = (list.first { $0.id == MediaServers.shared.going(series: item)?.seasonId } ?? list.first { $0.id == next?.seasonId } ?? list.first { $0.index > 0 } ?? list.first)?.id ?? "" }
            }
            if error != nil { error = nil }
        } catch is CancellationError { return } catch {
            if seasons.isEmpty { withMotion(.fade) { self.error = error.localizedDescription } }
            return
        }
        await loadSeason(season)
        // What goes on is on the server's start page.
        await MediaServers.shared.refresh(s, olderThan: 5)
        if let d = try? await b.mediaServerDetail(s, itemID: id), d != detail { withMotion(.fade) { detail = d } }
        if let e = next?.id ?? episodes[season]?.first?.id, let d = try? await b.mediaServerDetail(s, itemID: e), let src = d.sources.first {
            let f = Feature.of(src.streams, name: src.path)
            if f != features { withMotion(.fade) { features = f } }
        }
        if similar.isEmpty, let x = try? await b.msSimilar(s, id: id) { withMotion(.fade) { similar = x } }
        // The other seasons, so that switching shows them at once.
        for x in seasons.prefix(20) where episodes[x.id] == nil { await loadSeason(x.id) }
        Self.kept[s + "|" + id] = self
    }

    private func loadSeason(_ id: String) async {
        guard !id.isEmpty else { return }
        let asked = Date.now
        guard let e = try? await Backend.shared.msEpisodes(item.serverId, seriesID: item.id, seasonID: id) else { return }
        MediaServers.shared.settle(e, asked: asked)
        if e != episodes[id] { withMotion(.fade) { episodes[id] = e } }
    }
}

extension ServerSeriesModel {
    /// The episode 播放 starts.
    var target: API.MSItem? {
        if let going = MediaServers.shared.going(series: item) { return going }
        let known = next.flatMap { n in episodes[n.seasonId]?.first { $0.id == n.id } ?? n } ?? episodes[season]?.first { !$0.played } ?? episodes[season]?.first
        return known.map(MediaServers.shared.live)
    }
}

/// The films of a collection, in the order they came out.
@Observable
final class CollectionModel {
    let item: API.MSItem
    private(set) var full: API.MSItem?
    private(set) var films: [API.MSItem] = []
    private(set) var error: String?
    private(set) var hasLoaded = false
    init(_ i: API.MSItem) { item = i }

    /// A collection rarely has a wide picture of its own: its first film's does.
    var backdrop: String { let i = full ?? item; return i.backdropUrl.isEmpty ? films.first { !$0.backdropUrl.isEmpty }?.backdropUrl ?? "" : i.backdropUrl }
    var years: String {
        let y = films.map(\.year).filter { $0 > 0 }
        guard let a = y.min(), let b = y.max() else { return "" }
        return a == b ? String(a) : "\(a) – \(b)"
    }

    func load() async {
        var q = API.MSQuery()
        (q.parentId, q.sortBy, q.limit) = (item.id, "premiere", 200)
        do {
            async let one = Backend.shared.msItem(item.serverId, id: item.id)
            let page = try await MediaServers.shared.items(item.serverId, q).items
            let i = try? await one
            withMotion(.fade) { if films != page { films = page }; if let i, i != full { full = i }; error = nil; hasLoaded = true }
        } catch is CancellationError {} catch { if films.isEmpty { withMotion(.fade) { self.error = error.localizedDescription; hasLoaded = true } } }
    }
}

#if DEBUG
extension ServerSeriesModel {
    static func know(_ i: API.MSItem, _ all: [(season: API.MSItem, episodes: [API.MSItem])], next: API.MSItem) {
        let m = ServerSeriesModel(i)
        (m.seasons, m.next, m.isRead, m.detail) = (all.map(\.season), next, true, API.ItemDetail())
        for a in all { m.episodes[a.season.id] = a.episodes }
        m.season = next.seasonId
        kept[i.serverId + "|" + i.id] = m
    }
}
#endif
