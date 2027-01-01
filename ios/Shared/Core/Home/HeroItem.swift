import Foundation

/// One page of the hero.
struct HeroItem: Identifiable, Hashable {
    var id: String
    var tile: Tile
    var title: String, line: String
    var image: String, logo: String
    /// Its colours stand in until the wide picture is there.
    var poster = ""
    var rating = 0.0
    var facts: [String] = []
    var overview = ""
    /// Under which our own matching finds a larger wide picture.
    var sharp = ""

    /// What the media server suggests, else films drawn from the folders, new
    /// ones every day. Not what is being watched: that has a row of its own.
    static func items(_ model: AppModel, shelves: [HomeShelf], limit: Int = 8) -> [HeroItem] {
        var out: [HeroItem] = [], seen = Set<String>()
        func add(_ t: Tile) { if out.count < limit, let h = HeroItem(t), seen.insert(h.key).inserted { out.append(h) } }
        let servers = HomeContent.isMerged ? model.mediaServers : [HomeContent.current(model)].compactMap { $0 }
        if !servers.isEmpty {
            for i in HomeContent.interleaved(servers.map { MediaServers.shared.home($0.id).value?.featured ?? [] }).map(MediaServers.shared.live) where i.progress == 0 { add(.server(i)) }
        } else {
            let day = Int(Date.now.timeIntervalSinceReferenceDate / 86_400)
            func draw(_ s: String) -> UInt64 { (s + String(day)).utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 } }
            let works = shelves.flatMap { s in if case .files(let f) = s.source { f.works } else { [Work]() } }
            for w in works.sorted(by: { draw($0.id) < draw($1.id) }) { if out.count >= limit { break }; add(.work(w)) }
        }
        // Too few to go round: the newest join them.
        if out.count < 3 { for t in HomeContent.interleaved(shelves.filter { $0.shape == .poster }.map { Array($0.tiles.prefix(12)) }) { add(t) } }
        return out
    }

    /// The same film twice: the pictures' addresses may differ.
    private var key: String { title.lowercased().filter { $0.isLetter || $0.isNumber } }

    private static func facts(_ i: API.MSItem) -> [String] {
        [i.year > 0 ? String(i.year) : "", i.genres.prefix(2).joined(separator: L("common.listSep")), i.type == "Series" ? "" : Clock.runtime(i.runtimeSec), i.officialRating].filter { !$0.isEmpty }
    }
    private static func facts(_ m: API.MetaView) -> [String] {
        [m.year > 0 ? String(m.year) : "", m.genres.prefix(2).joined(separator: L("common.listSep")), Clock.runtime(m.runtimeMin * 60), m.officialRating].filter { !$0.isEmpty }
    }

    init?(_ t: Tile) {
        switch t {
        case .server(let i):
            guard !i.backdropUrl.isEmpty else { return nil }
            (image, logo, title, poster) = (i.backdropUrl, i.logoUrl, i.cardTitle, i.posterUrl)
            line = i.isEpisode ? i.episodeLabel : ""
            (rating, facts, overview) = (i.rating, Self.facts(i), i.overview)
        case .work(let w):
            guard let m = MetaStore.shared.slot(for: w.sample).meta, !m.backdropUrl.isEmpty else { return nil }
            (image, logo, title, poster) = (m.backdropUrl, w.isShow || w.sample.rawName == nil ? m.logoUrl : "", WorkLook(w, meta: m, cover: nil).title, m.posterUrl)
            line = ""
            (rating, facts, overview) = (m.rating, Self.facts(m), m.overview)
            sharp = MetaStore.key(w.sample)
        }
        (id, tile) = ("new/" + t.id, t)
    }
}

extension Tile {
    /// Its page.
    var route: Route { switch self { case .server(let i): .item(i); case .work(let w): .file(w.routeItem) } }

    /// The film, or the episode to go on with.
    func play(_ session: PlayerSession) {
        switch self {
        case .server(let i): session.play(i)
        case .work(let w): session.play(file: w.isShow ? AppModel.shared.nextEpisode(w.files) : w.sample, in: w.isShow ? w.files : [])
        }
    }
}
