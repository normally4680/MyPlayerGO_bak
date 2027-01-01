import Foundation
import Observation

/// 检查更新: whether a newer version of this app was published. Only looks:
/// whoever wants it signs and installs it as before.
@Observable
final class AppUpdate {
    static let shared = AppUpdate()
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    enum Phase: Equatable { case idle, looking, latest, failed }
    private(set) var phase = Phase.idle
    /// The newer version the last look found.
    private(set) var found: API.HostUpdate?
    /// When the releases were last read.
    private(set) var at: Date?

    @ObservationIgnored private let look: (String) async throws -> API.HostUpdate
    @ObservationIgnored private let current: String
    @ObservationIgnored private let defaults: UserDefaults

    /// Kept over a start, for the version that looked.
    private struct Kept: Codable { var at: Date, by: String, found: API.HostUpdate? }

    init(current: String = AppUpdate.version, defaults: UserDefaults = .standard, look: @escaping (String) async throws -> API.HostUpdate = { try await Backend.shared.hostUpdateLook($0) }) {
        (self.current, self.defaults, self.look) = (current, defaults, look)
        guard let k = defaults.data(forKey: "appUpdate").flatMap({ try? JSONDecoder().decode(Kept.self, from: $0) }) else { return }
        at = k.at
        if k.by == current { found = k.found }
    }

    /// One at a time: a second tap waits for the same answer.
    func check() async {
        guard phase != .looking else { return }
        withMotion(.layout) { phase = .looking }
        do {
            let u = try await look(current), new = u.version.isEmpty ? nil : u
            withMotion(.layout) { (at, found, phase) = (.now, new, new == nil ? .latest : .idle) }
            if let d = try? JSONEncoder().encode(Kept(at: .now, by: current, found: new)) { defaults.set(d, forKey: "appUpdate") }
        } catch { withMotion(.layout) { phase = .failed } }
    }
}

/// The text of a release, in pieces, in the app's language. Its halves are
/// marked `<!-- lang:zh -->` and `<!-- lang:en -->`, as for the desktop.
struct ReleaseNotes {
    enum Piece: Hashable { case heading(String), text(String), point(String, String) }
    let pieces: [Piece]

    init(_ text: String, english: Bool) {
        var body = text.replacingOccurrences(of: "\r\n", with: "\n")
        var halves: [String: String] = [:]
        let marks = body.matches(of: /<!--\s*lang:(zh|en)\s*-->/)
        for (n, m) in marks.enumerated() { halves[String(m.1), default: ""] += body[m.range.upperBound..<(n + 1 < marks.count ? marks[n + 1].range.lowerBound : body.endIndex)] }
        body = halves[english ? "en" : "zh"] ?? halves["zh"] ?? halves["en"] ?? body
        body.replace(/<!--[\s\S]*?-->/, with: "")
        func plain(_ s: some StringProtocol) -> String {
            String(s).replacing(/`([^`]+)`/) { $0.1 }.replacing(/\[([^\]]+)\]\([^)]+\)/) { $0.1 }.replacing(/\*\*(.+?)\*\*/) { $0.1 }.trimmingCharacters(in: .whitespaces)
        }
        pieces = body.split(separator: "\n").compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.wholeMatch(of: /-{3,}|\*{3,}|_{3,}/) != nil { return nil }
            if let h = line.wholeMatch(of: /#{1,6}\s+(.*)/) { return .heading(plain(h.1)) }
            guard let p = line.wholeMatch(of: /[-*]\s+(.*)/) else { return .text(plain(line)) }
            if let t = p.1.wholeMatch(of: /\*\*(.+?)\*\*\s+(.*)/) { return .point(plain(t.1), plain(t.2)) }
            return .point("", plain(p.1))
        }
    }
}
