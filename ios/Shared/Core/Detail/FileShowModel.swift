import SwiftUI

/// A show made of files: its episodes from every folder it lies in.
@Observable
final class FileShowModel {
    struct Episode: Identifiable, Hashable {
        var item: API.MediaItem
        /// What the file's name says; the match knows better.
        var season: Int, episode: Int
        var id: String { item.serverId + "|" + item.path }
    }

    let item: API.MediaItem
    private(set) var episodes: [Episode] = []
    private(set) var error: String?
    private(set) var hasLoaded = false

    init(_ i: API.MediaItem) {
        item = i
        if let w = LibraryStore.shared.work(i.id) { episodes = Self.known(w) }
    }

    private static func known(_ w: Work) -> [Episode] {
        w.files.map(episode)
    }

    static func episode(_ f: API.MediaItem) -> Episode {
        let m = LibraryStore.shared.matches[Works.fileKey(f)], own = numbers(f)
        guard let m, m.season + m.episode > 0 else { return Episode(item: f, season: own.season, episode: own.episode) }
        return Episode(item: f, season: m.season, episode: m.episode)
    }

    /// S01E02 in a name, for what no listing numbered.
    private static func numbers(_ f: API.MediaItem) -> (season: Int, episode: Int) {
        let n = MetaStore.fileName(f.path)
        if let m = n.firstMatch(of: /(?i)s(\d{1,2})[ ._-]?e(\d{1,4})/) { return (Int(m.1) ?? 1, Int(m.2) ?? 0) }
        return (1, 0)
    }

    var folders: [Work.Folder] {
        LibraryStore.shared.work(item.id)?.folders ?? (item.showPath.isEmpty ? [] : [.init(kind: item.shortcutId.isEmpty ? "server" : "shortcut", id: item.shortcutId.isEmpty ? item.serverId : item.shortcutId, path: item.showPath, isSeason: item.showSeason)])
    }

    /// The folders themselves: more than the home's scan reads.
    func load() async {
        var found: [Episode] = [], seen = Set<String>(), failed: String?
        for f in folders {
            do {
                for e in try await Backend.shared.folderEpisodes(f.kind, id: f.id, path: f.path) {
                    let one = Episode(item: e.item, season: e.season, episode: e.episode)
                    if seen.insert(one.id).inserted { found.append(one) }
                }
            } catch is CancellationError { return } catch { failed = error.localizedDescription }
        }
        if let w = LibraryStore.shared.work(item.id) { found += Self.known(w).filter { seen.insert($0.id).inserted } }
        hasLoaded = true
        withMotion(.fade) {
            if !found.isEmpty { if found != episodes { episodes = found } } else if episodes.isEmpty { error = failed ?? L("ms.listEmpty") }
        }
    }

    /// With the matches laid over: seasons in order, specials last.
    func arranged() -> [(season: Int, episodes: [Episode])] {
        let all = episodes.map { e in
            guard let m = MetaStore.shared.slot(for: e.item).meta, m.kind == "tv", m.season + m.episode > 0 else { return e }
            return Episode(item: e.item, season: m.season, episode: m.episode)
        }
        return Dictionary(grouping: all, by: \.season).map { s, l in (s, l.sorted { ($0.episode, $0.item.path) < ($1.episode, $1.item.path) }) }
            .sorted { ($0.0 == 0 ? Int.max : $0.0) < ($1.0 == 0 ? Int.max : $1.0) }
    }
}

extension FileShowModel {
    /// The show's own data, from the first episode that has it.
    var meta: (key: String, view: API.MetaView)? {
        var first: (String, API.MetaView)?
        for e in episodes {
            guard let m = MetaStore.shared.slot(for: e.item).meta, m.kind == "tv" else { continue }
            if !m.backdropUrl.isEmpty || !m.posterUrl.isEmpty { return (MetaStore.key(e.item), m) }
            if first == nil { first = (MetaStore.key(e.item), m) }
        }
        return first
    }

    static func name(season s: Int) -> String { s > 0 ? L("detail.series.seasonN", ["n": s]) : L("detail.series.specials") }

    static func hasStories(_ all: [Episode]) -> Bool { AppModel.shared.settings.showScrapedTitle && all.contains { MetaStore.shared.slot(for: $0.item).meta?.episodeOverview.isEmpty == false } }

    /// Number, title, length of an episode, by its match where there is one.
    struct Words { var number: Int, title: String, overview: String, still: String, length: Int, going: Double }
    static func words(_ e: Episode) -> Words {
        let f = e.item, m = MetaStore.shared.slot(for: f).meta, model = AppModel.shared
        let own = model.settings.showScrapedTitle
        let p = model.progress(of: f), going = p > 0.02 && p < Continue.done ? p : 0
        let length = model.entry(of: f).map { Int($0.durationSec) } ?? (m?.runtimeMin ?? 0) * 60
        let named = own && m?.episodeTitle.isEmpty == false
        // Without a title of its own the number is the title; a file's name has it.
        return Words(number: named || !own && f.rawName == nil ? e.episode : 0, title: named ? m!.episodeTitle : e.episode > 0 && own ? L("detail.episodeN", ["n": e.episode]) : f.shownTitle,
                     overview: own ? m?.episodeOverview ?? "" : "", still: FilePeople.still(m, f), length: length, going: going)
    }
}
