import Foundation

/// How the wall of a folder's films is sorted and filtered.
enum WorkWall {
    static let orders = ["added", "name", "premiere", "rating"], filters = ["", "unplayed", "favorite"]

    /// What the scroller says: what the wall is sorted by.
    static func place(_ all: [Work], _ i: Int, order: String) -> String {
        guard all.indices.contains(i) else { return "" }
        let w = all[i], m = MetaStore.shared.known(w.sample)
        switch order {
        case "name": return Pinyin.initial(WorkLook(w, meta: m, cover: nil).title)
        case "premiere": let y = m?.year ?? w.sample.year; return y > 0 ? String(y) : ""
        case "rating": return (m?.rating ?? 0) > 0 ? String(format: "%.1f", m!.rating) : ""
        default: return w.added > 0 ? Date(timeIntervalSince1970: Double(w.added) / 1000).formatted(.dateTime.year().month(.twoDigits)) : ""
        }
    }

    static func arranged(_ all: [Work], order: String, filter: String, _ model: AppModel) -> [Work] {
        let l = switch filter {
        case "unplayed": all.filter { w in w.files.contains { !model.isWatched($0) } }
        case "favorite": all.filter { w in w.files.contains { model.isFavorite($0.id) } }
        default: all
        }
        guard order != "added" else { return l.sorted { $0.added > $1.added } }
        let look = l.map { w in (w, MetaStore.shared.known(w.sample)) }
        switch order {
        case "name": return look.map { ($0.0, WorkLook($0.0, meta: $0.1, cover: nil).title) }.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }.map(\.0)
        case "premiere": return look.sorted { ($0.1?.year ?? $0.0.sample.year) > ($1.1?.year ?? $1.0.sample.year) }.map(\.0)
        default: return look.sorted { ($0.1?.rating ?? 0) > ($1.1?.rating ?? 0) }.map(\.0)
        }
    }
}
