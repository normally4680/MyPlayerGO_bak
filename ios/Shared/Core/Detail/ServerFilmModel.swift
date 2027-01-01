import SwiftUI

/// What is known of an item's page; what was seen before shows at once.
@Observable
final class ServerFilmModel {
    private(set) var item: API.MSItem
    private(set) var detail: API.ItemDetail?
    /// Other items of the server that are this film too, with their files.
    private(set) var twins: [(item: API.MSItem, sources: [API.MSSource])] = []
    private(set) var similar: [API.MSItem] = []
    private(set) var siblings: [API.MSItem] = []
    private(set) var collection: API.MSItem?
    private(set) var collected: [API.MSItem] = []
    private(set) var error: String?
    /// The item itself was read, not only what a card or the history knows of it.
    private(set) var isRead = false
    @ObservationIgnored fileprivate static var kept: [String: (item: API.MSItem, detail: API.ItemDetail)] = [:]

    init(_ i: API.MSItem) {
        item = i
        if let k = Self.kept[i.serverId + "|" + i.id] { item = k.item; detail = k.detail; isRead = true }
    }

    func take(siblings s: [API.MSItem]) { siblings = s }

    fileprivate func take(_ t: [(item: API.MSItem, sources: [API.MSSource])]) {
        if t.map(\.item) != twins.map(\.item) || t.map(\.sources) != twins.map(\.sources) { withMotion(.layout) { twins = t } }
    }

    func load() async {
        let b = Backend.shared, asked = Date.now
        do {
            async let one = b.msItem(item.serverId, id: item.id)
            async let more = b.mediaServerDetail(item.serverId, itemID: item.id)
            let i = try await one
            MediaServers.shared.settle([i], asked: asked)
            withMotion(.fade) { if i != item { item = i }; isRead = true }
            let d = try await more
            if d != detail { withMotion(.fade) { detail = d } }
            Self.kept[i.serverId + "|" + i.id] = (i, d)
            if error != nil { error = nil }
        } catch is CancellationError {} catch { if detail == nil { withMotion(.fade) { self.error = error.localizedDescription } } }
        if !isRead { isRead = true }
        if item.isEpisode {
            if let e = try? await b.msEpisodes(item.serverId, seriesID: item.seriesId, seasonID: item.seasonId), e != siblings { withMotion(.fade) { siblings = e } }
        } else {
            await loadTwins()
            if let s = try? await b.msSimilar(item.serverId, id: item.id) { let one = MediaServers.shared.merged(s); if one != similar { withMotion(.fade) { similar = one } } }
            if let c = await Collections.shared.of(item) { withMotion(.fade) { collection = c.set; collected = c.items } }
        }
    }
}

extension ServerFilmModel {
    /// Asks the server for the film by its name: a version may not have been
    /// on any list yet.
    fileprivate func loadTwins() async {
        guard let k = item.twinKey else { return }
        var q = API.MSQuery()
        (q.search, q.types, q.recursive, q.limit) = (item.name, ["Movie"], true, 20)
        guard let found = try? await MediaServers.shared.items(item.serverId, q).items.filter({ $0.twinKey == k && $0.id != item.id }) else { return }
        var out: [(item: API.MSItem, sources: [API.MSSource])] = []
        for t in found { if let d = try? await Backend.shared.mediaServerDetail(t.serverId, itemID: t.id) { out.append((t, d.sources)) } }
        take(out)
    }
}

/// Which collection a film is in: servers only tell it the other way round.
final class Collections {
    static let shared = Collections()
    private var sets: [String: Task<[(set: API.MSItem, items: [API.MSItem])], Never>] = [:]

    func of(_ item: API.MSItem) async -> (set: API.MSItem, items: [API.MSItem])? {
        guard item.type == "Movie" else { return nil }
        let server = item.serverId
        let task = sets[server] ?? Task(priority: .utility) {
            var q = API.MSQuery()
            (q.types, q.recursive, q.limit, q.sortBy) = (["BoxSet"], true, 60, "name")
            guard let all = try? await Backend.shared.msItems(server, q: q).items, !all.isEmpty else { return [] }
            return await withTaskGroup(of: (Int, [API.MSItem]).self) { g in
                var found: [Int: [API.MSItem]] = [:], next = 0
                func add() {
                    guard next < all.count else { return }
                    let n = next, id = all[n].id
                    next += 1
                    g.addTask {
                        var q = API.MSQuery()
                        (q.parentId, q.sortBy, q.limit) = (id, "premiere", 60)
                        return (n, (try? await Backend.shared.msItems(server, q: q).items) ?? [])
                    }
                }
                for _ in 0..<4 { add() }
                while let (n, items) = await g.next() { found[n] = items; add() }
                return all.indices.compactMap { n in found[n].map { (all[n], $0) } }
            }
        }
        sets[server] = task
        return await task.value.first { $0.items.contains { $0.id == item.id } }
    }
}

/// Which of its files plays: of the server's own, and of the items beside it
/// that are this film too.
extension ServerFilmModel {
    private static func key(_ i: API.MSItem) -> String { "version.\(i.serverId).\(i.id)" }
    /// The version chosen for a film earlier, "" for none.
    static func version(of i: API.MSItem) -> String { UserDefaults.standard.string(forKey: key(i)) ?? "" }
    func keep(version v: String) { if !v.isEmpty { UserDefaults.standard.set(v, forKey: Self.key(item)) } }

    var sources: [API.MSSource] {
        let all = (detail?.sources ?? []) + twins.flatMap(\.sources), near = all.filter { !$0.isOutOfReach }
        return near.isEmpty ? all : near
    }
    /// The item a version belongs to.
    func owner(_ s: API.MSSource?) -> API.MSItem { twins.first { t in t.sources.contains { $0.id == s?.id } }?.item ?? item }
    /// The one picked, else the server's first; a disc only when there is no file.
    func source(_ version: String) -> API.MSSource? { let all = sources; return all.first { $0.id == version } ?? (all.first?.isDisc == true ? all.first { !$0.isDisc } : nil) ?? all.first }

    /// The film as its card has it, but as far as the version chosen here was
    /// seen: that the other one was finished doesn't hide its place.
    func shown(_ version: String) -> API.MSItem {
        var i = MediaServers.shared.live(item)
        guard twins.count > 0 else { return i }
        let own = owner(source(version))
        if own.progress > 0 { (i.positionSec, i.runtimeSec, i.played) = (own.positionSec, own.runtimeSec, false) }
        return i
    }

    /// The version as a download asks for it: its own file and size.
    func download(_ version: String) -> API.MediaItem? {
        let source = source(version)
        guard var m = owner(source).playItem else { return nil }
        if let source, !source.streamUrl.isEmpty { (m.streamUrl, m.sizeBytes) = (source.streamUrl, source.size) }
        return m
    }

    func play(_ version: String, in session: PlayerSession, fromStart: Bool = false, tracks: TrackChoice) {
        let i = shown(version), source = source(version)
        // The server's own first one, and no other to choose: as it says.
        guard sources.count > 1 || source?.id != detail?.sources.first?.id else { session.play(i, fromStart: fromStart, tracks: tracks); return }
        var one = owner(source)
        // Going on, whichever version it was seen in.
        if one.positionSec == 0 { (one.positionSec, one.played) = (min(i.positionSec, max(0, one.runtimeSec - 60)), i.played) }
        session.play(one, source: source, fromStart: fromStart, tracks: tracks)
    }
}

extension API.MSSource {
    var sounds: [API.MSStream] { streams.filter { $0.type == "Audio" } }
    /// Inside the file.
    var subtitles: [API.MSStream] { streams.filter { $0.type == "Subtitle" && !$0.isExternal } }
    /// Files beside the film on the server; VobSub is two of them, which it doesn't hand out.
    var beside: [(offset: Int, element: API.MSStream)] {
        guard AppModel.shared.settings.autoLoadExternalSub else { return [] }
        return streams.filter { $0.type == "Subtitle" && $0.isExternal }.enumerated().filter { !["dvdsub", "vobsub", "dvd_subtitle"].contains($0.element.codec.lowercased()) }
    }

    /// 4K Dolby Vision, 1080p: what tells versions apart, then their own name.
    var versionName: String {
        let v = streams.first { $0.type == "Video" }
        let parts = [v.flatMap { Feature.resolution($0.width, $0.height)?.label } ?? "", v.flatMap { Feature.range($0.videoRangeType.isEmpty ? $0.videoRange : $0.videoRangeType, dolbyVision: $0.dvProfile) }.map { $0.kind == .dolbyVision ? "Dolby Vision" : $0.label } ?? "", isDisc ? L("common.disc") : ""].filter { !$0.isEmpty }
        return parts.isEmpty ? (name.isEmpty ? L("detail.version") : name) : parts.joined(separator: " ")
    }

    /// Each another name.
    static func names(_ all: [API.MSSource]) -> [String] {
        MediaNames.distinct(all.map(\.versionName), all.map { s in [s.isDisc ? (s.path.lowercased().hasSuffix(".iso") ? "ISO" : "BDMV") : s.container.uppercased(), s.size > 0 ? Bytes.text(s.size) : ""] })
    }

    func name(of s: TrackChoice.Subtitle) -> String {
        switch s {
        case .automatic: return L("detail.auto")
        case .off: return L("detail.subtitlesOff")
        case .track(let n): let all = subtitles; return all.indices.contains(n) ? MediaNames.track(all[n]) : L("detail.subtitles")
        case .beside(let n): let all = streams.filter { $0.type == "Subtitle" && $0.isExternal }; return all.indices.contains(n) ? MediaNames.track(all[n]) : L("detail.subtitles")
        }
    }
}

#if DEBUG
extension ServerFilmModel {
    /// A film the lab doesn't have, for pictures and tests.
    static func know(_ i: API.MSItem, _ d: API.ItemDetail) { kept[i.serverId + "|" + i.id] = (i, d) }
}
#endif
