import Foundation
import Observation

/// One folder of a server or of the phone.
@Observable
final class BrowserModel {
    enum Place: Hashable {
        case server(String), shortcut(String)
        var cover: FolderCovers.Place {
            switch self { case .server(let i): .init(kind: "server", id: i); case .shortcut(let i): .init(kind: "shortcut", id: i) }
        }
    }
    enum Order: String, CaseIterable { case name, date, size }
    enum Look: String, CaseIterable { case list, poster }

    let place: Place
    let path: String
    private(set) var state: Loadable<API.Listing> = .loading
    var filter = ""
    var order: Order { didSet { remember(); arrange() } }
    var descending: Bool { didSet { remember(); arrange() } }
    var look: Look { didSet { UserDefaults.standard.set(look.rawValue, forKey: "browser.look") } }

    private(set) var folders: [API.Entry] = []
    private(set) var files: [API.Entry] = []
    private(set) var pictures: [API.Entry] = []

    /// Listings of this session: a folder opened again shows at once.
    private static var kept: [String: API.Listing] = [:]
    private var key: String { "\(place)|\(path)" }

    /// What lies in a folder that isn't opened yet; it opens at once afterwards.
    static func peek(_ place: Place, _ path: String) async -> API.Listing? {
        let key = "\(place)|\(path)"
        if let l = kept[key] { return l }
        guard case .server(let id) = place, let l = try? await Backend.shared.listDirectory(id, path: path) else { return nil }
        kept[key] = l
        return l
    }

    init(_ place: Place, path: String) {
        self.place = place
        self.path = path
        let d = UserDefaults.standard
        let own = d.string(forKey: "browser.order.\(place)|\(path)") ?? d.string(forKey: "browser.order") ?? "name"
        order = Order(rawValue: own.replacingOccurrences(of: "-", with: "")) ?? .name
        descending = own.hasPrefix("-")
        look = Look(rawValue: d.string(forKey: "browser.look") ?? "") ?? .list
        if let l = Self.kept[key] { state = .loaded(l); arrange() }
    }

    func load() async {
        do {
            let l = try await FolderCovers.shared.after {
                switch place {
                case .server(let id): try await Backend.shared.listDirectory(id, path: path.isEmpty ? "/" : path)
                case .shortcut(let id): try await Backend.shared.listLocalDirectory(id, path: path)
                }
            }
            if state.value == l { return }
            Self.kept[key] = l
            // The first list just appears; a change in it moves its rows.
            withMotion(state.value == nil ? .fade : .layout) { state = .loaded(l); arrange() }
        } catch is CancellationError {} catch {
            if state.value == nil { withMotion(.fade) { state = .failed(error.localizedDescription) } } else { Toast.error(error.localizedDescription) }
        }
    }

    private func remember() {
        let v = (descending ? "-" : "") + order.rawValue
        UserDefaults.standard.set(v, forKey: "browser.order.\(place)|\(path)")
        UserDefaults.standard.set(v, forKey: "browser.order")
    }

    private func arrange() {
        let all = state.value?.entries ?? []
        func less(_ a: API.Entry, _ b: API.Entry) -> Bool {
            switch order {
            case .date where a.modTime != b.modTime: a.modTime < b.modTime
            case .size where a.size != b.size: a.size < b.size
            default: a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
        func sorted(_ l: [API.Entry]) -> [API.Entry] {
            let s = l.sorted(by: less)
            return descending ? s.reversed() : s
        }
        folders = sorted(all.filter { $0.media == nil })
        files = sorted(all.filter { $0.media != nil })
        pictures = sorted((state.value?.images ?? []).filter { $0.media != nil })
    }

    var isRoot: Bool { path.isEmpty || path == "/" }

    /// The folders this one lies in, the server or the folder of the phone first.
    /// There before the list is: each step of the path is a folder.
    func above(root name: String) -> [API.Crumb] {
        guard !isRoot else { return [] }
        if let c = state.value?.crumbs, c.count > 1 { return c.dropLast().enumerated().map { n, c in var c = c; if n == 0, !name.isEmpty { c.name = name }; return c } }
        var all = [API.Crumb](), at = ""
        for step in [""] + path.split(separator: "/").dropLast().map(String.init) {
            if !step.isEmpty { at += "/" + step }
            var c = API.Crumb()
            (c.name, c.path) = (step.isEmpty ? name : step, at.isEmpty ? "/" : at)
            all.append(c)
        }
        return all
    }

    func shown(_ l: [API.Entry]) -> [API.Entry] {
        filter.isEmpty ? l : l.filter { $0.name.localizedCaseInsensitiveContains(filter) }
    }

    /// The videos in the order shown: what plays after each other.
    var queue: [API.MediaItem] { shown(files).compactMap(\.media) }
}

extension API.Entry: Identifiable { nonisolated var id: String { path + "|" + name } }

extension API.Entry {
    /// 24 hours in every language: without them 15:57 would be 03:57 in English.
    private static var clock: Locale {
        var c = Locale.Components(locale: Language.shared.code.locale)
        c.hourCycle = .zeroToTwentyThree
        return Locale(components: c)
    }

    var date: String {
        guard modTime > 0 else { return "" }
        // Milliseconds; some servers' lists say seconds.
        let d = Date(timeIntervalSince1970: Double(modTime) / (modTime > 100_000_000_000 ? 1000 : 1))
        return d.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Self.clock))
    }
}
