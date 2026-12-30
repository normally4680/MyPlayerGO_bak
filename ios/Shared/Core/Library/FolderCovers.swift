import Foundation
import Observation

/// What a folder of a share shows for itself: the poster in it, the one film
/// or show it holds. Each is a look into the folder, so only those on screen
/// are asked for, a few at a time.
@Observable
final class FolderCovers {
    static let shared = FolderCovers()

    struct Place: Hashable { var kind: String, id: String }

    @Observable
    final class Slot {
        fileprivate(set) var cover: API.FolderCoverView?
        @ObservationIgnored fileprivate var read = Date.distantPast
    }

    private struct Key: Hashable { var place: Place, path: String }

    @ObservationIgnored private var slots: [Key: Slot] = [:]
    @ObservationIgnored private var queue: [Key] = []
    @ObservationIgnored private var running: Set<Key> = []
    @ObservationIgnored private var refreshed = Date.distantPast
    /// Folders that are being opened: what one waits for comes first.
    @ObservationIgnored private var opening = 0

    func slot(_ place: Place, _ path: String) -> Slot {
        let k = Key(place: place, path: path)
        if let s = slots[k] { return s }
        let s = Slot()
        slots[k] = s
        return s
    }

    /// Call when the folder comes on screen, `leave` when it goes.
    func want(_ place: Place, _ path: String) {
        let k = Key(place: place, path: path), s = slot(place, path)
        if s.cover != nil, s.read >= refreshed, s.read.timeIntervalSinceNow > -600 { return }
        if s.read.timeIntervalSinceNow > -30, s.read >= refreshed { return }
        if running.contains(k) || queue.contains(k) { return }
        queue.append(k)
        pump()
    }

    func leave(_ place: Place, _ path: String) { queue.removeAll { $0 == Key(place: place, path: path) } }

    /// The folders are looked into again; what is shown stays meanwhile.
    func refresh() { refreshed = .now }

    /// No new look begins while `work` opens a folder.
    func after<T>(_ work: () async throws -> T) async rethrows -> T {
        opening += 1
        defer { opening -= 1; pump() }
        return try await work()
    }

    /// A drive takes one question at a time, some of them with a pause after
    /// each: four looks at once would stand before the folder one opens.
    private func isFree(_ k: Key) -> Bool {
        guard k.place.kind == "server", let s = AppModel.shared.servers.first(where: { $0.id == k.place.id }), ServerKind.of(s).isDrive else { return true }
        return !running.contains { $0.place == k.place }
    }

    private func pump() {
        while opening == 0, running.count < 4, let n = queue.firstIndex(where: isFree) {
            let k = queue.remove(at: n)
            running.insert(k)
            let fresh = refreshed > .distantPast && slot(k.place, k.path).read < refreshed
            Task {
                let c = try? await Backend.shared.folderCover(k.place.kind, id: k.place.id, path: k.path, fresh: fresh)
                let s = slot(k.place, k.path)
                s.read = .now
                if let c, s.cover != c { s.cover = c }
                running.remove(k)
                pump()
            }
        }
    }
}
