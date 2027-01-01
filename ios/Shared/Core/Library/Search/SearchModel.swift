import Foundation
import Observation

/// The search page: what is typed, what was found, what was looked for before.
@Observable
final class SearchModel {
    static let shared = SearchModel()

    /// What only an app can look through (channels, settings), and what it reads
    /// for that when the page shows; it says so when it starts.
    static var others: [(String) async -> [SearchResults.Group]] = []
    static var prepare: () async -> Void = {}

    /// What the search field holds.
    var query = ""
    var scope = SearchScope.all { didSet { if scope != oldValue { savePrefs(); ask(query) } } }
    private(set) var results = SearchResults()
    private(set) var recent: [String] = []
    private(set) var genres: [String] = []
    /// Servers and TMDB that still look.
    private(set) var waiting: Set<String> = []
    private(set) var errors: [String] = []
    private(set) var isIndexing = false

    @ObservationIgnored private var local = SearchResults()
    @ObservationIgnored private var remote: [SearchResults.Group] = []
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var built = ""
    @ObservationIgnored private var fileVersion = 0
    @ObservationIgnored private var isListening = false
    @ObservationIgnored private var building: Task<Void, Never>?
    private let backend = Backend.shared

    var scopes: [SearchScope] {
        let m = AppModel.shared
        return SearchScope.allCases.filter { s in
            switch s {
            case .all, .library: true
            case .files: m.servers.contains { !$0.isMediaServer } || !m.shortcuts.isEmpty
            case .servers: !m.mediaServers.isEmpty
            case .online: !m.settings.searchOnlineOff && m.settings.scrapeEnabled
            }
        }
    }

    // MARK: The index

    /// Call when the page shows: the index is brought up to date.
    func start() async {
        if !isListening {
            isListening = true
            if let p = try? await backend.searchPrefs() { recent = p.recent; if let s = SearchScope(rawValue: p.scope), scopes.contains(s) { scope = s } }
            Task { [weak self] in
                for await _ in Backend.shared.events(API.Events.searchIndex) {
                    try? await Task.sleep(for: .seconds(2))
                    await self?.loadFiles()
                }
            }
        }
        await LibraryStore.shared.load()
        await build()
        await Self.prepare()
        await loadFiles()
        await loadServed()
    }

    @ObservationIgnored private var servedAt: [String: Date] = [:]
    @ObservationIgnored private var servedItems: [String: [API.MSItem]] = [:]

    /// The films, series and collections of the servers, page by page, once an hour.
    private func loadServed() async {
        let servers = AppModel.shared.mediaServers
        var isNew = Set(servers.map(\.id)) != Set(servedItems.keys)
        for s in servers where (servedAt[s.id] ?? .distantPast).timeIntervalSinceNow < -3600 {
            var all: [API.MSItem] = [], q = API.MSQuery()
            (q.types, q.recursive, q.limit, q.sortBy) = (["Movie", "Series", "BoxSet"], true, 500, "name")
            while all.count < 20_000 {
                q.start = all.count
                guard let p = try? await backend.msItems(s.id, q: q) else { return }
                all += p.items
                if p.items.isEmpty || all.count >= p.total { break }
            }
            servedAt[s.id] = .now
            servedItems[s.id] = MediaServers.shared.merged(all)
            isNew = true
        }
        guard isNew else { return }
        servedItems = servedItems.filter { k, _ in servers.contains { $0.id == k } }
        let list = servers.flatMap { s in
            let l = servedItems[s.id] ?? []
            return Array(zip(l, Self.hits(l, place: servers.count > 1 ? s.displayName : "")))
        }
        await SearchIndex.shared.setServed(list.map { (item: $0.0, hit: $0.1) })
        if !query.isEmpty { ask(query, remote: false) }
    }

    /// Again when the library or a match changed.
    func build() async {
        let lib = LibraryStore.shared, scraped = AppModel.shared.settings.showScrapedTitle
        let mark = "\(lib.items.count)|\(lib.matchVersion)|\(lib.shelves.map { $0.id + String($0.works.count) }.joined())|\(scraped)"
        guard mark != built else { return }
        built = mark
        let metas = (try? await backend.searchMetaAll()) ?? []
        let works = lib.allWorks
        let names = scraped ? [:] : Dictionary(works.flatMap(\.files).compactMap { f in f.rawName.map { (Works.fileKey(f), $0) } }, uniquingKeysWith: { a, _ in a })
        await SearchIndex.shared.setLibrary(works, metas: metas, scraped: scraped, names: names)
        let g = Array(await SearchIndex.shared.genres.prefix(12))
        if g != genres { withMotion(.fade) { genres = g } }
        if !query.isEmpty { ask(query, remote: false) }
    }

    private func loadFiles() async {
        guard !AppModel.shared.settings.searchIndexOff, let f = try? await backend.searchFileIndex(fileVersion) else { return }
        if isIndexing != f.crawling { withMotion(.quick) { isIndexing = f.crawling } }
        guard !f.unchanged else { return }
        fileVersion = f.version
        let m = AppModel.shared
        var sources: [String: (name: String, server: String, root: String)] = [:]
        for s in m.servers { sources["srv:" + s.id] = (s.displayName, s.id, "") }
        for s in m.shortcuts { sources["sc:" + s.id] = (s.name, "local", s.path) }
        await SearchIndex.shared.setFiles(f, sources: sources)
        if !query.isEmpty { ask(query, remote: false) }
    }

    // MARK: Asking

    /// What is on the phone at once, servers and TMDB once the typing rests.
    func ask(_ text: String, remote asksRemote: Bool = true) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines), scope = scope
        if asksRemote { asking?.cancel() }
        guard !words.isEmpty else {
            (local, remote, waiting, errors) = (SearchResults(), [], [], [])
            if results != SearchResults() { withMotion(.fade) { results = SearchResults() } }
            return
        }
        let task = Task {
            let r = await SearchIndex.shared.run(words, scope: scope, limit: scope == .all ? 60 : 300)
            guard !Task.isCancelled, words == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            var all = r
            if scope == .all { for o in Self.others { all.groups += await o(words) } }
            guard !Task.isCancelled else { return }
            local = all
            if asksRemote, scope != .all, !scope.has(.servers), !scope.has(.online) { remote = [] }
            show()
            guard asksRemote else { return }
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            await askRemote(words, scope)
        }
        if asksRemote { asking = task }
    }

    private func askRemote(_ words: String, _ scope: SearchScope) async {
        let m = AppModel.shared, q = SearchQuery(words)
        let servers = scope.has(.servers) ? m.mediaServers : []
        let online = scope.has(.online) && scopes.contains(.online) && !q.online.isEmpty
        withMotion(.quick) { waiting = Set(servers.map(\.displayName) + (online ? ["TMDB"] : [])); errors = [] }
        var hits: [SearchHit] = []
        remote.removeAll { !scope.has($0.id) }
        await withTaskGroup(of: (String, Result<[SearchHit], Error>, SearchGroup).self) { g in
            for s in servers {
                let id = s.id, name = s.displayName, several = servers.count > 1
                g.addTask {
                    do {
                        var ask = API.MSQuery()
                        (ask.search, ask.recursive, ask.limit, ask.types) = (words, true, 60, ["Movie", "Series", "Episode", "BoxSet", "Person", "MusicAlbum"])
                        let items = await MediaServers.shared.merged(try await Backend.shared.msItems(id, q: ask).items)
                        return (name, .success(await Self.hits(items, place: several ? name : "")), .servers)
                    } catch { return (name, .failure(error), .servers) }
                }
            }
            if online {
                g.addTask {
                    do {
                        var found: [API.Candidate] = []
                        for a in q.online where found.isEmpty { found = try await Array(Backend.shared.metaSearch(a.text, year: a.year, kind: "", source: "tmdb").prefix(20)) }
                        for c in found where await SearchIndex.shared.has(c) { found.removeAll { $0 == c } }
                        return ("TMDB", .success(found.enumerated().map { n, c in
                            SearchHit(id: "online/\(c.source)/\(c.kind)/\(c.id)", group: .online, title: c.title, sub: c.year > 0 ? String(c.year) : "", image: c.posterUrl, target: .online(c), score: 1 - Float(n) * 0.01)
                        }), .online)
                    } catch { return ("TMDB", .failure(error), .online) }
                }
            }
            for await (name, r, group) in g {
                guard !Task.isCancelled else { return }
                switch r {
                case .success(let found):
                    if group == .servers { hits += found }
                    let all = group == .servers ? hits.sorted { $0.score > $1.score } : found
                    remote.removeAll { $0.id == group }
                    if !all.isEmpty { remote.append(.init(id: group, hits: all, total: all.count)) }
                case .failure: errors.append(group == .online ? L("search.err.online") : L("search.err.server", ["name": name]))
                }
                withMotion(.quick) { _ = waiting.remove(name) }
                show()
            }
        }
        // What didn't answer this time isn't shown from the last.
        guard !Task.isCancelled else { return }
        let done = remote
        remote.removeAll { g in g.id == .servers && hits.isEmpty }
        if remote != done { show() }
    }

    private static func hits(_ items: [API.MSItem], place: String) -> [SearchHit] {
        items.enumerated().map { n, i in
            SearchHit(id: "server/\(i.serverId)/\(i.id)", group: .servers, title: i.cardTitle, sub: [i.cardSubtitle, place].filter { !$0.isEmpty }.joined(separator: "  "),
                      image: i.posterUrl, target: .server(i), score: 1.4 - Float(n) * 0.01)
        }
    }

    /// Only what changed is drawn again.
    private func show() {
        var r = local
        for g in remote where scope.has(g.id) {
            // What a server found itself joins what the index knew of it.
            if let n = r.groups.firstIndex(where: { $0.id == g.id }) {
                let have = Set(r.groups[n].hits.map(\.id)), twins = Set(r.groups[n].hits.compactMap(\.twin))
                let new = g.hits.filter { !have.contains($0.id) && !($0.twin.map(twins.contains) ?? false) }
                r.groups[n].hits += new
                r.groups[n].total += new.count
            } else { r.groups.append(g) }
        }
        r.arrange()
        if r.groups != results.groups { withMotion(.quick) { results = r } } else if r.query != results.query { results.query = r.query }
    }

    // MARK: Before

    /// A few of the library, others every day, and only what has a poster: a
    /// match that isn't known yet is asked for by looking. `drawn`: of the files.
    static func suggestions(_ drawn: [Tile]) -> [Tile] {
        let served = AppModel.shared.mediaServers.flatMap { MediaServers.shared.home($0.id).value?.featured ?? [] }.filter { !$0.posterUrl.isEmpty }.map(Tile.server)
        let files = drawn.filter { t in
            guard case .work(let w) = t else { return false }
            return !WorkLook(w, meta: MetaStore.shared.slot(for: w.sample).meta, cover: nil).poster.isEmpty
        }
        let all = draw(served + files, 14)
        return all.count > 2 ? all : []
    }

    /// Everybody has a number of the day, whatever else is in the list: one more
    /// film doesn't shuffle the others.
    static func draw(_ all: [Tile], _ n: Int, day: Int = Int(Date.now.timeIntervalSince1970 / 86_400)) -> [Tile] {
        func number(_ s: String) -> UInt64 { (s + "\(day)").utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 } }
        return Array(all.map { ($0, number($0.id)) }.sorted { $0.1 < $1.1 }.prefix(n).map(\.0))
    }

    /// Kept once something found was opened.
    func remember(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !AppModel.shared.settings.searchHistoryOff else { return }
        recent = Array(([t] + recent.filter { $0.caseInsensitiveCompare(t) != .orderedSame }).prefix(20))
        savePrefs()
    }
    func forget(_ text: String?) {
        withMotion(.layout) { if let text { recent.removeAll { $0 == text } } else { recent = [] } }
        savePrefs()
    }

    private func savePrefs() {
        guard isListening else { return }
        var p = API.SearchPrefsData()
        (p.recent, p.scope) = (recent, scope.rawValue)
        Task { try? await backend.searchSavePrefs(p) }
    }
}

extension SearchHit {
    fileprivate var twin: String? { if case .server(let i) = target { i.twinKey } else { nil } }
}

extension SearchFile {
    /// The id behind "srv:" or "sc:".
    private var place: String { String(source.drop { $0 != ":" }.dropFirst()) }
    /// A folder's page.
    var route: Route? { !isFolder ? nil : source.hasPrefix("srv:") ? .folder(server: place, path: path) : .shortcut(place, path: path) }
}
