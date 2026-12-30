import Foundation

enum Bytes {
    /// "0 KB", "1.2 GB": the same in every language.
    static func text(_ n: Int) -> String {
        var v = Double(max(0, n)) / 1000, unit = 0
        while v >= 999.5, unit < 3 { v /= 1000; unit += 1 }
        return String(format: unit > 0 && v < 99.95 ? "%.1f %@" : "%.0f %@", v, ["KB", "MB", "GB", "TB"][unit])
    }
}
