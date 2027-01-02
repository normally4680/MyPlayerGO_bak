import Foundation
import Observation

/// 修正匹配 for a file, or for the files of a show together.
struct MatchRequest: Identifiable, Hashable {
    enum Start { case search, custom }
    let item: API.MediaItem
    var others: [API.MediaItem] = []
    var start = Start.search
    var id: String { MetaStore.key(item) + "\(start)" }
}

enum MatchSource {
    /// A source that didn't answer in time says so in plain words.
    static func words(_ e: Error) -> String {
        let t = e.localizedDescription
        return ["deadline exceeded", "timeout", "timed out"].contains { t.localizedCaseInsensitiveContains($0) } ? L("detail.sourceSlow") : t
    }

    /// Those one can pick: the usual ones switched on, then the user's own.
    static var all: [String] { let s = AppModel.shared.settings; return s.scrapeProviders + s.scrapeSources.filter { !$0.off }.map(\.id) }

    static func name(_ id: String) -> String {
        switch id {
        case "tmdb": "TMDB"
        case "bangumi": "Bangumi"
        case "tvmaze": "TVmaze"
        case "itunes": "Apple TV"
        case "nfo": "NFO"
        case "local": L("detail.sourceLocal")
        case "custom": L("common.custom")
        // One of the user's own; it may be gone since.
        default: AppModel.shared.settings.scrapeSources.first { $0.id == id }?.title ?? (id.hasPrefix("x") ? L("match.ownSource") : id)
        }
    }
}

/// What can be done with the match of files.
enum Matching {
    static func rescrape(_ work: Work) {
        Task {
            do {
                try await MetaStore.shared.rescrape(work)
                Toast.show(L("detail.rescraping"), icon: .sync)
            } catch { Toast.error(error.localizedDescription) }
        }
    }

    static func rescrape(_ files: [API.MediaItem]) {
        Task {
            do {
                _ = try await MetaStore.shared.rescrape(files)
                Toast.show(L("detail.rescraping"), icon: .sync)
            } catch { Toast.error(error.localizedDescription) }
        }
    }

    static func remove(_ files: [API.MediaItem]) {
        Task {
            do {
                for f in files { try await MetaStore.shared.remove(f) }
                Toast.show(L("detail.matchRemoved"), icon: .check)
            } catch { Toast.error(error.localizedDescription) }
        }
    }

    static func reset(_ files: [API.MediaItem]) {
        Task {
            do {
                for f in files { try await MetaStore.shared.reset(f) }
                Toast.show(L("match.restoredAutoToast"), icon: .check)
            } catch { Toast.error(error.localizedDescription) }
        }
    }
}

@Observable
final class MatchModel {
    let request: MatchRequest
    var query = ""
    var year = ""
    var kind = ""
    var source = ""
    private(set) var guess = API.Guess()
    private(set) var results: [API.Candidate] = []
    private(set) var isBusy = false
    private(set) var hasSearched = false
    private(set) var error: String?
    @ObservationIgnored private var round = 0
    /// What was filled in for the user.
    @ObservationIgnored private var filled = (query: "", year: "")

    init(_ r: MatchRequest) { request = r }
    var key: String { MetaStore.key(request.item) }

    /// What automatic matching saw: titles, year, kind of the file's name.
    func suggest() async {
        guard !hasSearched else { return }
        round += 1
        let mine = round
        isBusy = true
        defer { if mine == round { isBusy = false; hasSearched = true } }
        do {
            let s = try await Backend.shared.metaSuggest(key, name: MetaStore.fileName(request.item.path))
            guard mine == round else { return }
            guess = s.guess
            query = Self.words(s.guess, or: request.item.title)
            year = s.guess.year > 0 ? String(s.guess.year) : ""
            kind = s.guess.kindSure ? (s.guess.kind == "tv" ? "tv" : "movie") : ""
            filled = (query, year)
            withMotion(.fade) { results = s.candidates }
        } catch {
            guard mine == round else { return }
            query = request.item.title
            self.error = MatchSource.words(error)
        }
    }

    static func words(_ g: API.Guess, or other: String) -> String {
        if g.altTitle.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) { return g.altTitle }
        return !g.title.isEmpty ? g.title : !g.altTitle.isEmpty ? g.altTitle : other
    }

    func search() async {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        round += 1
        let mine = round
        // Another title: the year of the file's name isn't its.
        if query != filled.query, !filled.year.isEmpty, year == filled.year { year = ""; filled.year = "" }
        withMotion(.quick) { isBusy = true; error = nil }
        do {
            let r = try await Backend.shared.metaSearch(query, year: Int(year) ?? 0, kind: kind, source: source.isEmpty ? "all" : source)
            guard mine == round else { return }
            withMotion(.fade) { results = r }
        } catch { if mine == round { withMotion(.fade) { self.error = MatchSource.words(error) } } }
        if mine == round { withMotion(.quick) { isBusy = false; hasSearched = true } }
    }

    /// Season and episode a candidate is offered with.
    var numbers: (season: Int, episode: Int) { Self.numbers(guess, named: "", known: nil) }

    /// A file's numbers for another match. Season 0 with an episode is a
    /// special; without one it only means that nothing is known.
    static func numbers(_ g: API.Guess, named name: String, known: API.MetaView?) -> (season: Int, episode: Int) {
        let old = known.flatMap { $0.episode > 0 ? $0 : nil }
        // "Specials/01.mkv": the name alone says season 1, its match knew better.
        if let old, old.season == 0, g.season <= 1, name.firstMatch(of: /(?i)s\d{1,2}[ ._-]?e\d/) == nil { return (0, g.episode > 0 ? g.episode : old.episode) }
        if g.episode > 0 { return (g.season, g.episode) }
        return (g.season > 0 ? g.season : old?.season ?? 1, old?.episode ?? 1)
    }

    func apply(_ c: API.Candidate, season: Int, episode: Int) async throws {
        let tv = c.kind == "tv"
        let v = try await Backend.shared.metaApply(key, source: c.source, kind: c.kind, id: c.id, season: tv ? season : 0, episode: tv ? episode : 0)
        MetaStore.shared.set(key, v)
        // The others follow by themselves: a long show took minutes, one
        // episode after the other, while this page waited.
        let others = request.others
        if !others.isEmpty { Task { await Self.follow(others, c) } }
        Toast.show(L("match.matchedToast", ["title": v.title]), icon: .check)
    }

    /// The other episodes of the show, some at a time; they keep their own numbers.
    private static func follow(_ files: [API.MediaItem], _ c: API.Candidate) async {
        var failure: Error?
        await withTaskGroup(of: Error?.self) { g in
            for (n, o) in files.enumerated() {
                if n >= 4, let e = await g.next() ?? nil { failure = e }
                g.addTask { await one(o, c) }
            }
            for await e in g { if let e { failure = e } }
        }
        if let failure { Toast.error(MatchSource.words(failure)) }
    }

    private static func one(_ o: API.MediaItem, _ c: API.Candidate) async -> Error? {
        do {
            let name = MetaStore.fileName(o.path), g = try await Backend.shared.metaGuess(name)
            let k = MetaStore.key(o), tv = c.kind == "tv"
            let (s, e) = Self.numbers(g, named: name, known: MetaStore.shared.known(o))
            MetaStore.shared.set(k, try await Backend.shared.metaApply(k, source: c.source, kind: c.kind, id: c.id, season: tv ? s : 0, episode: tv ? e : 0))
            return nil
        } catch { return error }
    }

    /// What is known now, to be written over by hand.
    func custom() async -> API.Custom {
        let m = MetaStore.shared.slot(for: request.item).meta
        let g = (try? await Backend.shared.metaGuess(MetaStore.fileName(request.item.path))) ?? API.Guess()
        var c = API.Custom()
        c.title = m?.title.isEmpty == false ? m!.title : Self.words(g, or: request.item.title)
        c.originalTitle = m?.originalTitle ?? ""
        c.year = (m?.year ?? 0) > 0 ? m!.year : g.year
        c.kind = (m?.kind ?? g.kind) == "tv" ? "tv" : "movie"
        (c.season, c.episode) = Self.ownNumbers(g, known: m)
        c.overview = m?.overview ?? ""
        return c
    }

    /// What the match has, else what the name says.
    static func ownNumbers(_ g: API.Guess, known: API.MetaView?) -> (season: Int, episode: Int) {
        if let known, known.episode > 0 { return (known.season, known.episode) }
        return ((known?.season ?? 0) > 0 ? known!.season : g.season, g.episode)
    }

    func save(_ form: API.Custom) async throws {
        let v = try await Backend.shared.metaSaveCustom(key, c: form)
        MetaStore.shared.set(key, v)
        // The other episodes of a show: the same show, their own numbers.
        for o in request.others {
            let g = try await Backend.shared.metaGuess(MetaStore.fileName(o.path)), old = MetaStore.shared.known(o), k = MetaStore.key(o)
            var c = form
            (c.season, c.episode) = Self.ownNumbers(g, known: old)
            MetaStore.shared.set(k, try await Backend.shared.metaSaveCustom(k, c: c))
        }
        Toast.show(L("match.customSavedToast"), icon: .check)
    }
}
