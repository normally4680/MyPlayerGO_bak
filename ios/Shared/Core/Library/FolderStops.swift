import Foundation

/// Places to jump to in a long folder: letters, months, sizes by what it is
/// sorted by; numbers when all names begin alike.
nonisolated struct FolderStop: Identifiable, Hashable {
    var label: String, id: String

    static func of(_ all: [API.Entry], order: BrowserModel.Order, most: Int = 22) -> [FolderStop] {
        guard all.count > 60 else { return [] }
        var out: [FolderStop] = []
        for e in all {
            let l = label(e, order)
            if !l.isEmpty, l != out.last?.label { out.append(.init(label: l, id: e.id)) }
        }
        if out.count < 3 {
            let step = max(1, all.count / most)
            let round = [10, 20, 25, 50, 100, 200, 250, 500, 1000].first { $0 >= step } ?? step
            return stride(from: 0, to: all.count, by: round).map { .init(label: String($0 == 0 ? 1 : $0), id: all[$0 == 0 ? 0 : $0 - 1].id) }
        }
        guard out.count > most else { return out }
        return (0..<most).map { out[$0 * (out.count - 1) / (most - 1)] }
    }

    private static func label(_ e: API.Entry, _ order: BrowserModel.Order) -> String {
        switch order {
        case .name: return letter(e.name)
        case .date:
            guard e.modTime > 0 else { return "" }
            let c = Calendar.current.dateComponents([.year, .month], from: Date(timeIntervalSince1970: Double(e.modTime) / (e.modTime > 100_000_000_000 ? 1000 : 1)))
            return String(format: "%d-%02d", c.year ?? 0, c.month ?? 0)
        case .size:
            let gb = Double(e.size) / 1e9
            if e.size <= 0 { return "" }
            return gb >= 1 ? "\(Int(gb)) GB" : gb >= 0.1 ? "\(Int(gb * 10) * 100) MB" : "0 MB"
        }
    }

    /// 沙丘 → S, 2001 → #.
    static func letter(_ s: String) -> String {
        guard let c = s.unicodeScalars.first(where: { $0.properties.isAlphabetic || $0.properties.numericType != nil }) else { return "#" }
        if CJK.isHan(c.value), let r = CJK.shared.readings[CJK.shared.simplified[c.value] ?? c.value]?.first?.first, let u = Unicode.Scalar(r) { return String(u).uppercased() }
        let l = String(c).folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil).uppercased()
        return l.first.map { $0.isLetter ? String($0) : "#" } ?? "#"
    }
}
