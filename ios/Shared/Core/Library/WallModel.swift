import Foundation
import Observation
import SwiftUI

/// A wall that knows its length at once and fills it page by page as it is
/// looked at: 5000 films scroll like 50, and one can jump anywhere.
@Observable
final class WallModel {
    /// One place on the wall; its card observes it alone.
    @Observable
    final class Spot: Identifiable {
        let id: Int
        fileprivate(set) var item: API.MSItem?
        init(_ id: Int) { self.id = id }
    }

    struct Order: Codable, Equatable { var key = "added"; var descending = true }
    struct Filter: Equatable { var mark = ""; var genre = ""; var year = 0; var isActive: Bool { !mark.isEmpty || !genre.isEmpty || year > 0 } }

    let view: API.MSItem
    /// What shows: a film the server lists twice stands once.
    private(set) var spots: [Spot] = []
    /// Every place as the server counts them.
    @ObservationIgnored private var all: [Spot] = []
    @ObservationIgnored private var keys: [String: Int] = [:]
    private(set) var state: Loadable<Bool> = .loading
    private(set) var genres: [String] = []
    var order: Order { didSet { if order != oldValue { remember(); restart() } } }
    var filter: Filter { didSet { if filter != oldValue { restart() } } }

    @ObservationIgnored private var asked = Set<Int>()
    @ObservationIgnored private var round = 0
    static let page = 120
    /// Who answers; tests put a wall of their own there.
    @ObservationIgnored private let fetch: (API.MSQuery) async throws -> API.MSPage

    init(_ v: API.MSItem, genre: String = "", fetch: ((API.MSQuery) async throws -> API.MSPage)? = nil) {
        view = v
        self.fetch = fetch ?? { try await MediaServers.shared.items(v.serverId, $0) }
        filter = Filter(genre: genre)
        let own = UserDefaults.standard.data(forKey: "wall.\(v.serverId).\(v.id)").flatMap { try? JSONDecoder().decode(Order.self, from: $0) }
        order = own ?? (v.listKind == .resume ? Order(key: "played") : v.listKind != nil ? Order(key: "premiere") : v.collectionType == "music" || v.collectionType == "boxsets" ? Order(key: "name", descending: false) : Order())
    }

    var shape: CardShape { view.collectionType == "music" ? .square : view.collectionType == "homevideos" || view.listKind == .resume ? .thumb : .poster }

    private func remember() {
        if view.listKind == nil, let d = try? JSONEncoder().encode(order) { UserDefaults.standard.set(d, forKey: "wall.\(view.serverId).\(view.id)") }
    }

    private func query(_ start: Int) -> API.MSQuery {
        var q = API.MSQuery()
        (q.start, q.limit, q.sortBy, q.sortOrder, q.recursive) = (start, Self.page, order.key, order.descending ? "desc" : "asc", true)
        q.types = ["Movie", "Series"]
        switch view.listKind {
        case .year: q.years = [Int(view.name) ?? 0]
        case .studio: q.studioIds = [view.id]
        case .tag: q.tags = [view.name]
        case .genre: q.genres = [view.name]
        case .favorites: (q.filters, q.types) = (["favorite"], ["Movie", "Series", "Episode", "BoxSet"])
        case .resume: (q.filters, q.types) = (["resumable"], ["Movie", "Episode", "Video"])
        case .nextUp: break
        case nil:
            q.parentId = view.id
            switch view.collectionType {
            case "movies": q.types = ["Movie"]
            case "tvshows": q.types = ["Series"]
            case "boxsets": q.types = ["BoxSet"]
            case "homevideos": q.types = ["Video", "Movie"]
            case "musicvideos": q.types = ["MusicVideo"]
            case "music": q.types = ["MusicAlbum"]
            default: if view.type == "Folder" { (q.types, q.recursive) = ([], false) }
            }
        }
        if !filter.mark.isEmpty { q.filters.append(filter.mark) }
        if !filter.genre.isEmpty { q.genres = [filter.genre] }
        if filter.year > 0 { q.years = [filter.year] }
        return q
    }

    func start() async {
        if state.value == nil { await load(0) }
        if genres.isEmpty, view.listKind == nil, let g = try? await Backend.shared.msGenres(view.serverId, parentID: view.id) { withMotion(.quick) { genres = g } }
    }

    private func restart() { Task { await reload() } }

    /// From the start; what is shown stays until the answer is there.
    func reload() async {
        round += 1
        asked = []
        await load(0)
    }

    /// A card came on screen: its page and the one after it are asked for.
    func appeared(_ i: Int) {
        for p in [i / Self.page, (i + Self.page / 2) / Self.page] where p * Self.page < all.count && !asked.contains(p) { Task { await load(p) } }
    }

    private func load(_ p: Int) async {
        guard asked.insert(p).inserted else { return }
        let mine = round
        do {
            let r = try await fetch(query(p * Self.page))
            guard mine == round else { return }
            if p == 0 {
                let fresh = all.count != r.total || state.value == nil || zip(all, r.items).contains { $0.item?.id != $1.id }
                if fresh { withMotion(.fade) { all = (0..<max(r.total, r.items.count)).map(Spot.init); spots = all; keys = [:]; fill(r.items, at: 0); state = .loaded(true) } } else { fill(r.items, at: 0) }
            } else { fill(r.items, at: p * Self.page) }
        } catch is CancellationError { asked.remove(p) } catch {
            asked.remove(p)
            if mine == round, state.value == nil { withMotion(.fade) { state = .failed(error.localizedDescription) } } else if mine == round, p == 0 { Toast.error(error.localizedDescription) }
        }
    }

    private func fill(_ items: [API.MSItem], at start: Int) {
        var twice = Set<Int>()
        for (n, i) in items.enumerated() where start + n < all.count {
            let at = start + n
            if all[at].item != i { all[at].item = i }
            guard let k = i.twinKey else { continue }
            if let first = keys[k], first != at { twice.insert(at) } else { keys[k] = at }
        }
        if !twice.isEmpty { spots.removeAll { twice.contains($0.id) } }
        ImageStore.shared.prefetch(items.prefix(start == 0 ? 30 : 60).map { shape == .thumb ? $0.wideImage : $0.posterUrl }.filter { !$0.isEmpty }, pixels: 480)
    }

    /// What the scroller says at a place: a letter, a year, a rating.
    func label(at i: Int) -> String {
        guard spots.indices.contains(i), let m = spots[i].item else { return "" }
        switch order.key {
        case "name": return Pinyin.initial(m.name)
        case "premiere": return m.year > 0 ? String(m.year) : ""
        case "rating": return m.rating > 0 ? String(format: "%.1f", m.rating) : ""
        case "added": return m.dateCreated > 0 ? Date(timeIntervalSince1970: Double(m.dateCreated) / 1000).formatted(.dateTime.year().month(.twoDigits)) : ""
        case "runtime": return Clock.runtime(m.runtimeSec)
        default: return ""
        }
    }
}

enum Pinyin {
    /// The letter a title is filed under: 沙丘 → S.
    static func initial(_ s: String) -> String {
        guard let c = s.first else { return "" }
        let latin = String(c).applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false)?.uppercased().first ?? c
        return latin.isLetter ? String(latin) : "#"
    }
}
