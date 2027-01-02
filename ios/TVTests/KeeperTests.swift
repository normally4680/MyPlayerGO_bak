import XCTest
@testable import MyPlayerGOTV

/// The system empties Caches: what matters comes back.
final class KeeperTests: XCTestCase {
    private var root: URL!
    private let suite = "keeper-tests"

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func write(_ path: String, _ data: Data) throws {
        let u = root.appending(path: path)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: u)
    }
    private func write(_ path: String, _ object: Any) throws { try write(path, JSONSerialization.data(withJSONObject: object)) }
    private func read(_ path: String) -> Data? { try? Data(contentsOf: root.appending(path: path)) }
    private func object(_ path: String) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(read(path), path)) as? [String: Any]) }
    private func empty() throws { try FileManager.default.removeItem(at: root) }

    private func fill(history: Int = 3, watched: Int = 3) throws {
        try write("data/state.json", ["settings": ["language": "zh-CN"]])
        try write("data/accounts/accounts.json", ["version": 1, "active": "prof-local", "profiles": [["id": "prof-local"], ["id": "acct-b"]]])
        for a in ["prof-local", "acct-b"] {
            try write("data/accounts/\(a)/state.json", [
                "servers": [["id": "s1", "host": "nas", "password": "p"]],
                "history": (0..<history).map { ["path": "/films/\($0)/\(UUID().uuidString).mkv", "playedAt": 9_000_000 - $0] },
                "watched": (0..<watched).map { "\($0) \(UUID().uuidString)" },
            ])
            try write("data/accounts/\(a)/sync/ledger.json", ["version": 1, "sections": ["history": [:] as [String: Any]]])
            try write("data/accounts/\(a)/sync/logins.json", ["key": "k"])
            try write("data/accounts/\(a)/tickets/tickets.json", ["tickets": [] as [Any]])
            try write("data/accounts/\(a)/library-cache.json", Data(count: 200_000))
        }
        try write("data/thumbs/a.jpg", Data(count: 1000))
        try write("player/tracks.json", ["choices": [:] as [String: Any]])
    }

    func testEverythingThatMattersComesBack() throws {
        try fill()
        let keeper = Keeper(root: root, suite: suite)
        let files = ["data/state.json", "data/accounts/accounts.json", "player/tracks.json"] + ["prof-local", "acct-b"].flatMap { a in ["state.json", "sync/ledger.json", "sync/logins.json", "tickets/tickets.json"].map { "data/accounts/\(a)/\($0)" } }
        let before = Dictionary(uniqueKeysWithValues: files.map { ($0, read($0)) })
        keeper.save()
        try empty()
        XCTAssertEqual(Set(keeper.restore()), Set(files))
        for f in files { XCTAssertEqual(read(f), before[f] ?? nil, f) }
        XCTAssertNil(read("data/accounts/prof-local/library-cache.json"), "what can be made again isn't kept")
        XCTAssertEqual(keeper.restore(), [], "nothing is written over what is there")
    }

    func testAnEmptiedFolderIsNotKept() throws {
        try fill()
        let keeper = Keeper(root: root, suite: suite)
        keeper.save()
        try empty()
        keeper.save()
        XCTAssertFalse(keeper.restore().isEmpty)
    }

    func testARemovedAccountStaysAway() throws {
        try fill()
        let keeper = Keeper(root: root, suite: suite)
        keeper.save()
        try write("data/accounts/accounts.json", ["version": 1, "active": "prof-local", "profiles": [["id": "prof-local"]]])
        try FileManager.default.removeItem(at: root.appending(path: "data/accounts/acct-b"))
        XCTAssertEqual(keeper.restore(), [])
        keeper.save()
        try empty()
        XCTAssertFalse(keeper.restore().contains { $0.contains("acct-b") })
    }

    /// A long history is shortened, the newest stays, and the ledger goes: the
    /// next sync would delete what was left out everywhere.
    func testTooMuchForThePreferences() throws {
        try fill(history: 3000, watched: 6000)
        let keeper = Keeper(root: root, suite: suite, limit: 150_000)
        keeper.save()
        let kept = try XCTUnwrap(UserDefaults(suiteName: suite)?.dictionary(forKey: Keeper.key) as? [String: Data])
        XCTAssertLessThanOrEqual(kept.values.reduce(0) { $0 + $1.count }, 150_000)
        let newest = try XCTUnwrap(try object("data/accounts/acct-b/state.json")["history"] as? [[String: Any]])[0]["path"] as? String
        try empty()
        keeper.restore()
        let s = try object("data/accounts/acct-b/state.json")
        let h = try XCTUnwrap(s["history"] as? [[String: Any]])
        XCTAssertGreaterThan(h.count, 0)
        XCTAssertLessThan(h.count, 3000)
        XCTAssertEqual(h[0]["path"] as? String, newest)
        XCTAssertEqual((s["servers"] as? [[String: Any]])?.first?["password"] as? String, "p")
        XCTAssertNil(read("data/accounts/acct-b/sync/ledger.json"))
        XCTAssertNotNil(read("data/accounts/acct-b/sync/logins.json"))
    }

    func testEveryChangeIsSeen() throws {
        try fill()
        let keeper = Keeper(root: root, suite: suite), a = keeper.mark()
        XCTAssertEqual(a, keeper.mark())
        try write("data/accounts/acct-b/state.json", ["servers": [] as [Any]])
        XCTAssertNotEqual(a, keeper.mark())
    }

    @MainActor func testTheDataLiesInCaches() throws {
        let c = try Launch.config()
        for d in [c.dataDir, c.cacheDir, c.downloadDir] { XCTAssertTrue(d.hasPrefix(URL.cachesDirectory.path), d) }
    }

    @MainActor func testSearchPace() {
        XCTAssertLessThan(PlayerRemote.pace(held: 0, duration: 7200), 20)
        XCTAssertEqual(PlayerRemote.pace(held: 60, duration: 7200), 240)
        XCTAssertEqual(PlayerRemote.pace(held: 60, duration: 120), 20)
    }
}
