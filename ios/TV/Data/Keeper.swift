import Foundation
import os

/// An Apple TV lets an app write only to Caches, and may empty that whenever
/// the app isn't running. What stays is 500 KB of preferences. So the small
/// files nobody can make again (servers, accounts, settings, history) are also
/// kept there, packed, and written back before the backend starts.
nonisolated struct Keeper: Sendable {
    /// Caches.
    let root: URL
    let suite: String?
    /// Packed. The rest of the 500 KB is for the app's own preferences.
    var limit = 380_000

    static let key = "keptFiles"
    private static let log = Logger(subsystem: "io.github.whitebr1ck.myplayergo", category: "keeper")
    private var defaults: UserDefaults { suite.flatMap { UserDefaults(suiteName: $0) } ?? .standard }

    init(root: URL = .cachesDirectory, suite: String? = nil, limit: Int = 380_000) {
        (self.root, self.suite, self.limit) = (root, suite, limit)
    }

    // MARK: What is kept

    private static let state = "data/state.json", accounts = "data/accounts/accounts.json"
    private static let single = [state, accounts, "data/container", "data/media-device-id", "data/plex-client-id", "data/meta/owner.json", "data/drives/signins.json"]
    private static let perAccount = ["state.json", "sync/logins.json", "sync/ledger.json", "corrections.json", "search/prefs.json", "iptv/iptv.json", "trakt/account.json", "bangumi/account.json"]

    /// The files there are now, the most important first.
    private func files() -> [String] {
        let fm = FileManager.default
        var all = Self.single, tickets: [String] = []
        for id in (try? fm.contentsOfDirectory(atPath: root.appending(path: "data/accounts").path))?.sorted() ?? [] {
            all += Self.perAccount.map { "data/accounts/\(id)/\($0)" }
            let folder = "data/accounts/\(id)/tickets"
            tickets += ((try? fm.contentsOfDirectory(atPath: root.appending(path: folder).path)) ?? []).sorted().filter { $0.hasSuffix(".json") }.map { folder + "/" + $0 }
        }
        all += ["player/tracks.json"] + tickets
        return all.filter { fm.fileExists(atPath: root.appending(path: $0).path) }
    }

    /// Changes with every file that is written, added or removed.
    func mark() -> String {
        files().map { f in
            let a = try? FileManager.default.attributesOfItem(atPath: root.appending(path: f).path)
            return "\(f) \((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0) \(a?[.size] as? Int ?? 0)"
        }.joined(separator: "\n")
    }

    // MARK: Keeping

    func save() {
        let all = files()
        // Without it the folder has been emptied: what is kept is all there is.
        guard all.contains(Self.state) else { return }
        var contents: [String: Data] = [:]
        // The ledger of the sync before the lists it describes: something newer
        // in the lists is noticed, something missing there would count as deleted.
        for f in all.sorted(by: { $0.contains("/sync/") && !$1.contains("/sync/") }) { contents[f] = try? Data(contentsOf: root.appending(path: f)) }
        let kept = pack(all.filter { contents[$0] != nil }, contents)
        if defaults.dictionary(forKey: Self.key) as? [String: Data] != kept { defaults.set(kept, forKey: Self.key) }
    }

    /// Everything, or with as much of the history as fits.
    private func pack(_ order: [String], _ contents: [String: Data]) -> [String: Data] {
        var packed: [String: Data] = [:]
        for f in order { packed[f] = Self.pressed(contents[f]!) }
        func size() -> Int { packed.values.reduce(0) { $0 + $1.count } }
        guard size() > limit else { return packed }
        for rows in [200, 60, 0] {
            for f in order {
                // A sync would take the entries left out for deleted ones.
                if f.hasSuffix("/sync/ledger.json") { packed[f] = nil }
                if f.hasSuffix("/state.json") { packed[f] = Self.pressed(Self.shortened(contents[f]!, rows: rows)) }
            }
            if size() <= limit { Self.log.notice("kept with \(rows) rows of history"); return packed }
        }
        for f in order.reversed() where size() > limit && f != Self.state && f != Self.accounts {
            packed[f] = nil
            Self.log.error("no room to keep \((f as NSString).lastPathComponent, privacy: .public)")
        }
        return packed
    }

    private static func shortened(_ d: Data, rows: Int) -> Data {
        guard var o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return d }
        // Both have the newest first.
        if let h = o["history"] as? [Any], h.count > rows { o["history"] = Array(h.prefix(rows)) }
        if let w = o["watched"] as? [Any], w.count > rows * 5 { o["watched"] = Array(w.prefix(rows * 5)) }
        return (try? JSONSerialization.data(withJSONObject: o)) ?? d
    }

    private static func pressed(_ d: Data) -> Data { (try? (d as NSData).compressed(using: .lzma) as Data) ?? d }
    private static func opened(_ d: Data) -> Data? { try? (d as NSData).decompressed(using: .lzma) as Data }

    // MARK: Writing back

    /// Puts back what is missing. Before the backend starts.
    @discardableResult func restore() -> [String] {
        guard let kept = defaults.dictionary(forKey: Self.key) as? [String: Data] else { return [] }
        let fm = FileManager.default
        func missing(_ f: String) -> Bool { !fm.fileExists(atPath: root.appending(path: f).path) }
        // An account removed just before the app ended doesn't come back.
        let list = missing(Self.accounts) ? kept[Self.accounts].flatMap(Self.opened) : try? Data(contentsOf: root.appending(path: Self.accounts))
        struct Accounts: Decodable { struct One: Decodable { var id: String }; var profiles: [One] }
        let ids = list.flatMap { try? JSONDecoder().decode(Accounts.self, from: $0) }.map { Set($0.profiles.map(\.id)) }
        var back: [String] = []
        for (f, d) in kept where missing(f) {
            let parts = f.split(separator: "/")
            if parts.count > 3, parts[1] == "accounts", let ids, !ids.contains(String(parts[2])) { continue }
            guard let d = Self.opened(d) else { Self.log.error("a kept file can't be read"); continue }
            let to = root.appending(path: f)
            do {
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try d.write(to: to, options: .atomic)
                back.append(f)
            } catch { Self.log.error("writing back failed: \(error.localizedDescription, privacy: .public)") }
        }
        if !back.isEmpty { Self.log.notice("the system had emptied the data: \(back.count) files are back") }
        return back
    }

    /// Looks every few seconds whether something has changed.
    func watch() async {
        var last = ""
        while !Task.isCancelled {
            let now = mark()
            if now != last { save(); last = now }
            try? await Task.sleep(for: .seconds(3))
        }
    }
}
