import Foundation

/// What the search looks through besides the library.
extension SearchModel {
    static func connect() {
        others = [channels, settings]
        prepare = { if AppModel.shared.hasLiveSources, LiveStore.shared.state.value == nil { await LiveStore.shared.load() } }
    }

    /// Channels by name (pinyin too), number or what is on.
    static func channels(_ words: String) async -> [SearchResults.Group] {
        guard AppModel.shared.hasLiveSources, words.count > 1 || words.unicodeScalars.first!.value > 0x2E80 else { return [] }
        let index = LiveStore.shared.index, now = Date.now
        let found = await Task.detached(priority: .userInitiated) { Array(index.find(words).prefix(40)) }.value
        guard !found.isEmpty else { return [] }
        let hits = found.enumerated().map { n, c in SearchHit(id: "channel/" + c.id, group: .channels, title: c.name, sub: c.onAir(at: now).now?.title ?? "", image: c.logo, target: .channel(c), score: 1.2 - Float(n) * 0.005) }
        return [.init(id: .channels, hits: hits, total: hits.count)]
    }

    static func settings(_ words: String) async -> [SearchResults.Group] {
        guard words.count > 1 else { return [] }
        let hits = SettingsIndex.find(words).flatMap { r in r.keys.map { (r.page, $0) } }.prefix(12).enumerated().map { n, s in
            SearchHit(id: "setting/" + s.1, group: .settings, title: L(s.1), sub: SettingsIndex.place(s.0, s.1), target: .setting(s.0, s.1), score: 1 - Float(n) * 0.01)
        }
        return hits.isEmpty ? [] : [.init(id: .settings, hits: hits, total: hits.count)]
    }
}
