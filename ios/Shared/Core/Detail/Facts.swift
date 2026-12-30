import Foundation

/// A line about a film: director, studio, dates, tags; a value may lead to its list.
struct Fact: Identifiable {
    var id: String { label }
    let label: String
    var values: [(String, Route?)]
}

extension Fact {
    /// Of something a media server has.
    static func of(_ item: API.MSItem, _ detail: API.ItemDetail) -> [Fact] {
        let s = item.serverId
        var out: [Fact] = []
        func crew(_ type: String, _ label: String) {
            let p = detail.people.filter { $0.type == type }.prefix(4)
            if !p.isEmpty { out.append(.init(label: L(label), values: p.map { x in (x.name, x.id.isEmpty ? nil : .person(server: s, id: x.id, name: x.name)) })) }
        }
        crew("Director", "ms.factDirector"); crew("Writer", "ms.factWriter")
        if !detail.studioLinks.isEmpty { out.append(.init(label: L("ms.factStudio"), values: detail.studioLinks.prefix(4).map { x in (x.name, .library(server: s, item: .list(.studio, server: s, id: x.id, name: x.name))) })) }
        let first = detail.premiereDate.isEmpty ? item.premiereDate : detail.premiereDate
        if !first.isEmpty {
            let label = item.type == "Series" ? "ms.factPremiere" : item.isEpisode ? "ms.factAired" : "ms.factRelease"
            let text = item.type == "Series" && !detail.endDate.isEmpty ? L("ms.dateRange", ["start": first, "end": detail.endDate]) : first
            out.append(.init(label: L(label), values: [(text, item.year > 0 && !item.isEpisode ? .library(server: s, item: .list(.year, server: s, name: String(item.year))) : nil)]))
        }
        if item.type == "Series", !item.status.isEmpty { out.append(.init(label: L("ms.factStatus"), values: [(L("ms.status" + item.status, or: item.status), nil)])) }
        if !item.originalTitle.isEmpty, item.originalTitle != item.name { out.append(.init(label: L("match.fieldOriginalTitle"), values: [(item.originalTitle, nil)])) }
        if !detail.dateAdded.isEmpty { out.append(.init(label: L("ms.factDateAdded"), values: [(detail.dateAdded, nil)])) }
        if !detail.tags.isEmpty { out.append(.init(label: L("ms.factTags"), values: detail.tags.prefix(8).map { t in (t, .library(server: s, item: .list(.tag, server: s, name: t))) })) }
        return out
    }

    /// Of a file with its match.
    static func of(file f: API.MediaItem, _ m: API.MetaView?) -> [Fact] {
        var out = of(m)
        if let s = AppModel.shared.server(f.serverId) { out.append(.init(label: L("detail.location"), values: [(s.displayName, nil)])) }
        return out
    }

    /// Of a show made of files, wherever its folders lie.
    static func of(folders: [Work.Folder], _ m: API.MetaView?) -> [Fact] {
        var out = of(m)
        let places = Set(folders.compactMap { AppModel.shared.server($0.id)?.displayName })
        if !places.isEmpty { out.append(.init(label: L("detail.location"), values: places.sorted().map { ($0, nil) })) }
        return out
    }

    private static func of(_ m: API.MetaView?) -> [Fact] {
        var out: [Fact] = []
        if let d = m?.directors, !d.isEmpty { out.append(.init(label: L("ms.factDirector"), values: d.prefix(4).map { x in (x, .person(server: "", id: "", name: x)) })) }
        if let s = m?.studios, !s.isEmpty { out.append(.init(label: L("ms.factStudio"), values: s.prefix(4).map { ($0, nil) })) }
        if let m, !m.originalTitle.isEmpty, m.originalTitle != m.title { out.append(.init(label: L("match.fieldOriginalTitle"), values: [(m.originalTitle, nil)])) }
        if let m, !m.source.isEmpty, !m.isRemoved { out.append(.init(label: L("detail.source"), values: [(MatchSource.name(m.custom ? "custom" : m.source), nil)])) }
        return out
    }
}
