import XCTest
@testable import MyPlayerGO

/// Another account while the folders of the one before are still read.
@MainActor
final class SwitchAccountTests: XCTestCase {
    /// The backend: whose turn it is, and a server of the first one's that takes its time.
    private final class Backends {
        var state = API.BackendStatePayload(), waiting: [CheckedContinuation<Void, Never>] = [], asked: [String] = [], isSlow = true
        func film(_ who: String) -> API.MediaItem { var i = API.MediaItem(); (i.id, i.path, i.title, i.isRealFile, i.library, i.libraryPath) = (who, "/\(who)/film.mkv", "Film of \(who)", true, who, "/" + who); return i }
        func letGo() { let w = waiting; waiting = []; for c in w { c.resume() } }
        var calls: LibraryStore.Calls {
            var c = LibraryStore.Calls()
            c.cached = { [] }
            c.metas = { [] }
            c.state = { self.state }
            c.scan = { _ in
                let who = self.state.activeProfileId
                self.asked.append(who)
                if who == "test-a", self.isSlow { await withCheckedContinuation { self.waiting.append($0) } }
                return [self.film(who)]
            }
            return c
        }
    }

    private var before = API.BackendStatePayload()
    private let backend = Backends()
    private func kept(_ who: String) -> String { (try? String(contentsOf: URL.cachesDirectory.appending(path: "library/items-\(who).json"), encoding: .utf8)) ?? "" }
    /// As the event of the backend does it.
    private func become(_ who: String, _ store: LibraryStore? = nil) {
        backend.state.activeProfileId = who
        AppModel.shared.receive(backend.state)
        store?.forget()
    }

    override func setUp() async throws {
        before = try await Backend.shared.getState()
        backend.state = before
        for who in ["test-a", "test-b"] { try? FileManager.default.removeItem(at: URL.cachesDirectory.appending(path: "library/items-\(who).json")) }
        become("test-a")
    }
    override func tearDown() async throws { backend.letGo(); AppModel.shared.receive(before) }

    func testTheOthersFilmsStayAway() async throws {
        for byUser in [false, true] {
            become("test-a")
            backend.asked = []
            let store = LibraryStore(calls: backend.calls, listens: false)
            let slow = Task { await store.scan(byUser: byUser) }
            try await until("the first scan") { self.backend.waiting.count == 1 }
            become("test-b", store)
            try await until("the other's own films", 5) { store.items.map(\.id) == ["test-b"] && !store.isScanning }
            backend.letGo()
            await slow.value
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertEqual(store.items.map(\.id), ["test-b"])
            XCTAssertEqual(store.shelves.flatMap(\.works).map(\.id).count, 1)
            XCTAssertEqual(backend.asked, ["test-a", "test-b"])
            XCTAssertTrue(kept("test-b").contains("Film of test-b"))
            XCTAssertFalse(kept("test-b").contains("Film of test-a"), "in the other's cache")
        }
    }

    /// The backend has changed already, the event is still on its way.
    func testBeforeTheEvent() async throws {
        let store = LibraryStore(calls: backend.calls, listens: false)
        let slow = Task { await store.scan() }
        try await until("the first scan") { self.backend.waiting.count == 1 }
        backend.state.activeProfileId = "test-b"
        backend.letGo()
        await slow.value
        XCTAssertEqual(store.items, [])
        XCTAssertEqual(kept("test-a") + kept("test-b"), "")
        become("test-b", store)
        try await until("the other's own films", 5) { store.items.map(\.id) == ["test-b"] }
    }

    func testBackAgain() async throws {
        let store = LibraryStore(calls: backend.calls, listens: false)
        let slow = Task { await store.scan() }
        try await until("the first scan") { self.backend.waiting.count == 1 }
        become("test-b", store)
        try await until("the other's own films", 5) { store.items.map(\.id) == ["test-b"] }
        backend.isSlow = false
        become("test-a", store)
        try await until("one's own films", 5) { store.items.map(\.id) == ["test-a"] && !store.isScanning }
        backend.letGo()
        await slow.value
        XCTAssertEqual(store.items.map(\.id), ["test-a"])
        await store.scan(byUser: true)
        XCTAssertEqual(backend.asked, ["test-a", "test-b", "test-a", "test-a"], "nothing holds up a later one")
    }
}
