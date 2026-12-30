import Foundation
import Observation

/// Favourites of the files and of every media server.
@Observable
final class Favorites {
    private(set) var hasLoaded = false
    /// Servers that didn't answer, and why.
    private(set) var errors: [String] = []
    private var served: [String: [API.MSItem]] = [:]

    func tiles(_ model: AppModel) -> [Tile] {
        let live = MediaServers.shared
        return HomeContent.interleaved(model.mediaServers.map { (served[$0.id] ?? []).map(live.live).filter(\.favorite) }).map(Tile.server) + HomeContent.files(model.favoriteIds)
    }

    func load(_ model: AppModel) async {
        await LibraryStore.shared.load()
        var failed: [String] = []
        for s in model.mediaServers {
            var q = API.MSQuery()
            (q.filters, q.recursive, q.types, q.sortBy, q.limit) = (["favorite"], true, ["Movie", "Series", "Episode", "BoxSet"], "name", 500)
            do {
                let l = try await MediaServers.shared.items(s.id, q).items
                if l != served[s.id] { withMotion(.fade) { served[s.id] = l } }
            } catch is CancellationError { return } catch { failed.append("\(s.displayName): \(error.localizedDescription)") }
        }
        withMotion(.fade) { hasLoaded = true; errors = failed }
    }
}

extension Tile { var isEpisode: Bool { if case .server(let i) = self { i.isEpisode } else { false } } }
