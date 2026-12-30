import Foundation
import Observation

/// An actor or director: who they are, and what the server has of them. Without
/// a server only the name is known: every media server is asked for it, and the
/// films among the files are there too.
@Observable
final class PersonModel {
    let server: String, id: String, name: String
    /// Of files.
    private(set) var own: [Work] = []
    private var picture = ""
    private(set) var person: API.MSPerson?
    private(set) var works: [API.MSItem]?
    private(set) var error: String?

    init(server: String, id: String, name: String) { (self.server, self.id, self.name) = (server, id, name) }

    var image: String { person.map { $0.imageUrl.isEmpty ? picture : $0.imageUrl } ?? picture }

    var facts: [String] {
        guard let p = person else { return [] }
        let age = Self.age(p.born, p.died)
        var out: [String] = []
        if !p.born.isEmpty { out.append(age > 0 && p.died.isEmpty ? L("ms.bornAge", ["date": p.born, "age": age]) : L("ms.born", ["date": p.born])) }
        if !p.died.isEmpty { out.append(age > 0 ? L("ms.diedAge", ["date": p.died, "age": age]) : L("ms.died", ["date": p.died])) }
        if !p.birthplace.isEmpty { out.append(p.birthplace) }
        return out
    }

    static func age(_ born: String, _ died: String) -> Int {
        let f = DateFormatter()
        (f.dateFormat, f.locale, f.timeZone) = ("yyyy-MM-dd", Locale(identifier: "en_US_POSIX"), .gmt)
        guard let b = f.date(from: born) else { return 0 }
        let y = Calendar.current.dateComponents([.year], from: b, to: f.date(from: died) ?? .now).year ?? 0
        return y > 0 && y < 130 ? y : 0
    }

    func load() async {
        guard !server.isEmpty else { await find(); return }
        var q = API.MSQuery()
        (q.personIds, q.recursive, q.types, q.sortBy, q.sortOrder, q.limit) = ([id], true, ["Movie", "Series"], "premiere", "desc", 300)
        async let p = try? Backend.shared.msPerson(server, id: id)
        do {
            let l = try await MediaServers.shared.items(server, q).items
            withMotion(.fade) { works = l }
        } catch is CancellationError {} catch { if works == nil { withMotion(.fade) { self.error = error.localizedDescription } } }
        if let p = await p { withMotion(.fade) { person = p } }
    }

    /// By the name: each server has a person of its own for it.
    private func find() async {
        let name = name, wanted = name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        async let metas = try? Backend.shared.searchMetaAll()
        var found: [(person: API.MSPerson?, works: [API.MSItem])] = [], failed: [String] = []
        await withTaskGroup(of: (API.MSPerson?, [API.MSItem], String?).self) { g in
            for s in AppModel.shared.mediaServers {
                let id = s.id, title = s.displayName
                g.addTask {
                    do {
                        var ask = API.MSQuery()
                        (ask.search, ask.types, ask.recursive, ask.limit) = (name, ["Person"], true, 20)
                        let who = try await Backend.shared.msItems(id, q: ask).items.filter { $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) == wanted }.map(\.id)
                        guard !who.isEmpty else { return (nil, [], nil) }
                        var q = API.MSQuery()
                        (q.personIds, q.recursive, q.types, q.sortBy, q.sortOrder, q.limit) = (who, true, ["Movie", "Series"], "premiere", "desc", 300)
                        let works = try await MediaServers.shared.items(id, q).items
                        return (try? await Backend.shared.msPerson(id, id: who[0]), works, nil)
                    } catch { return (nil, [], title + ": " + error.localizedDescription) }
                }
            }
            for await (p, w, e) in g { if let e { failed.append(e) } else { found.append((p, w)) } }
        }
        guard !Task.isCancelled else { return }
        // Of files: whose match names them.
        var keys = Set<String>(), image = ""
        for m in await metas ?? [] {
            if let n = m.cast.firstIndex(of: name) { keys.insert(m.key); if image.isEmpty, n < m.castImages.count { image = m.castImages[n] } } else if m.directors.contains(name) { keys.insert(m.key) }
        }
        let files = LibraryStore.shared.allWorks.filter { w in w.files.contains { keys.contains(Works.fileKey($0)) } }.sorted { $0.added > $1.added }
        let best = found.compactMap(\.person).max { ($0.overview.count, $0.imageUrl.count) < ($1.overview.count, $1.imageUrl.count) }
        withMotion(.fade) {
            works = HomeContent.interleaved(found.map(\.works)); own = files; picture = image
            if let best { person = best }
            error = found.isEmpty && files.isEmpty ? failed.first : nil
        }
    }
}

extension String {
    /// Biographies come with empty lines and indents of every kind.
    nonisolated var paragraphs: String { split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n") }
}
