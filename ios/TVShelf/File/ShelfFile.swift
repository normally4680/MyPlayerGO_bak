import Foundation
import Security

/// What the home screen shows above the apps, over its whole width: what the home
/// page suggests. The app writes it, its extension reads it.
nonisolated struct ShelfFile: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Sendable {
        var id: String
        var title: String
        /// The name of its picture; "": it has none.
        var picture: String
        /// What opens its page.
        var page: URL
        var summary = ""
        var genre = ""
        /// Seconds; 0 when it isn't known.
        var length = 0.0
        /// 0 when it isn't known.
        var year = 0
        /// Its rating, who plays in it and who made it, each under its name.
        var facts: [Fact] = []
        /// 4K, Dolby Vision, Atmos: `TVTopShelfCarouselItem.MediaOptions`.
        var marks: UInt = 0
    }
    struct Fact: Codable, Equatable, Sendable { var name: String, values: [String] }
    var heading: String
    var items: [Item]
}

/// Where it lies: the keychain the two share. A shared folder would have to
/// be registered with Apple, which Xcode doesn't do for a free Apple ID and
/// tools that sign the app leave out; and the keychain is never emptied.
nonisolated struct ShelfStore: Sendable {
    var service = "shelf"
    private static let list = "list"

    private func query(_ name: String?) -> [CFString: Any] {
        var q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecUseDataProtectionKeychain: true]
        if let name { q[kSecAttrAccount] = name }
        return q
    }

    func data(_ name: String) -> Data? {
        var q = query(name), out: CFTypeRef?
        q[kSecReturnData] = true
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    private func put(_ name: String, _ d: Data) -> Bool {
        let s = SecItemUpdate(query(name) as CFDictionary, [kSecValueData: d] as CFDictionary)
        guard s == errSecItemNotFound else { return s == errSecSuccess }
        var q = query(name)
        (q[kSecValueData], q[kSecAttrAccessible]) = (d, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    var names: Set<String> {
        var q = query(nil), out: CFTypeRef?
        (q[kSecMatchLimit], q[kSecReturnAttributes]) = (kSecMatchLimitAll, true)
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let all = out as? [[CFString: Any]] else { return [] }
        return Set(all.compactMap { $0[kSecAttrAccount] as? String }.filter { $0 != Self.list })
    }

    func read() -> ShelfFile? { data(Self.list).flatMap { try? JSONDecoder().decode(ShelfFile.self, from: $0) } }

    /// With its pictures; those of films that went are taken away.
    @discardableResult func write(_ f: ShelfFile, pictures: [String: Data]) -> Bool {
        guard pictures.allSatisfy({ put($0.key, $0.value) }), let d = try? JSONEncoder().encode(f), put(Self.list, d) else { return false }
        for n in names.subtracting(f.items.map(\.picture)) { SecItemDelete(query(n) as CFDictionary) }
        return true
    }

    func clear() { SecItemDelete(query(nil) as CFDictionary) }
}
