import Foundation

struct PersonTile: Identifiable, Hashable {
    var id: String
    var name: String, role: String, image: String
    var route: Route?
}

enum People {
    static func of(_ d: API.ItemDetail, server: String) -> [PersonTile] {
        d.people.enumerated().map { n, p in
            let role = p.role.isEmpty || p.role == p.type ? L("detail.role" + p.type, or: "") : p.role
            return PersonTile(id: "\(n)/\(p.id)", name: p.name, role: role, image: p.imageUrl, route: p.id.isEmpty ? nil : .person(server: server, id: p.id, name: p.name))
        }
    }
}

enum FilePeople {
    /// The picture of an episode; sources without stills lend the show's.
    static func still(_ m: API.MetaView?, _ f: API.MediaItem) -> String {
        [m?.stillUrl ?? "", m?.backdropUrl ?? "", f.backdropUrl, f.posterUrl, m?.posterUrl ?? ""].first { !$0.isEmpty } ?? ""
    }

    /// Who made it first, then the cast.
    static func all(_ m: API.MetaView) -> [PersonTile] {
        let cast = of(m), names = Set(m.cast.map(\.name))
        return m.directors.filter { !names.contains($0) }.map { PersonTile(id: "director/" + $0, name: $0, role: L("detail.roleDirector"), image: "", route: .person(server: "", id: "", name: $0)) } + cast
    }

    /// Files know only the name: the page asks every media server for it.
    static func of(_ m: API.MetaView) -> [PersonTile] {
        m.cast.enumerated().map { n, p in PersonTile(id: "\(n)/\(p.name)", name: p.name, role: p.role, image: p.imageUrl, route: .person(server: "", id: "", name: p.name)) }
    }
}

/// The text of `key`, or `other` when there is none.
func L(_ key: String, or other: String) -> String { StringTable.shared.entries[key] == nil ? other : L(key) }
