#if DEBUG
import Foundation

extension DebugSetup {
    private static var hasShown = false

    /// `-show`: straight to a page, once the data is there.
    static func show() async {
        guard !hasShown else { return }
        hasShown = true
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "-show"), i + 1 < args.count else { return }
        let what = args[i + 1], router = Router.shared
        switch what {
        case "history": router.go(.library, .history)
        case "favorites": router.go(.library, .favorites)
        case "library": router.go(.library)
        case "browse": router.go(.files)
        case "live": await LiveStore.shared.show()
        case let f where f.hasPrefix("files:"):
            await LibraryStore.shared.load()
            for _ in 0..<40 {
                let name = String(f.dropFirst(6))
                if let w = LibraryStore.shared.shelves.lazy.flatMap(\.works).first(where: { $0.sample.path.contains(name) || $0.folders.contains { $0.path.contains(name) } }) { router.go(.home, .file(w.routeItem)); return }
                try? await Task.sleep(for: .milliseconds(500))
            }
        default:
            let parts = what.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return }
            if let v = try? await Backend.shared.msHome(parts[0]).views.first(where: { $0.name == parts[1] }) { router.go(.home, .library(server: parts[0], item: v)); return }
            var q = API.MSQuery()
            (q.search, q.recursive, q.types) = (parts[1], true, ["Movie", "Series", "Episode", "BoxSet", "MusicAlbum", "MusicArtist"])
            if let f = try? await Backend.shared.msItems(parts[0], q: q).items.first { router.go(.home, .item(f)) }
        }
    }
}
#endif
