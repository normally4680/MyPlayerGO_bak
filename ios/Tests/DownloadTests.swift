import XCTest
@testable import MyPlayerGO

/// What iOS is told of the downloads, and which of them go on by themselves.
@MainActor
final class DownloadTests: XCTestCase {
    /// iOS's task.
    private final class Keeper: DownloadKeeper {
        let progress = Progress(totalUnitCount: 100)
        var ended: Bool?, title = ""
        var part: Double { progress.fractionCompleted }
        func updateTitle(_ title: String, subtitle: String) { self.title = title }
        func setTaskCompleted(success: Bool) { ended = success }
    }

    /// The backend's queue.
    private final class Queue {
        var items: [API.DownloadItem] = [], isAway = false, refuses: Set<String> = [], resumed: [String] = []
        struct Refused: Error {}
        func set(_ id: String, _ state: String, _ bytes: Int = 0, _ total: Int = 1000) {
            var d = API.DownloadItem()
            (d.id, d.title, d.state, d.bytes, d.total) = (id, id, state, bytes, total)
            if let i = items.firstIndex(where: { $0.id == id }) { items[i] = d } else { items.append(d) }
        }
        var state: API.DownloadsState { var s = API.DownloadsState(); s.items = items; return s }
        func change(_ id: String, _ state: String) { for i in items.indices where items[i].id == id { items[i].state = state } }
        var calls: Downloads.Calls {
            var c = Downloads.Calls()
            c.get = { if self.isAway { throw Refused() }; return self.state }
            c.pause = { self.change($0, "paused") }
            c.resume = { if self.refuses.contains($0) { throw Refused() }; self.resumed.append($0); self.change($0, "queued") }
            c.pauseAll = { for d in self.items where d.isGoing { self.change(d.id, "paused") } }
            c.resumeAll = { for d in self.items where d.state == "paused" { self.change(d.id, "queued") } }
            c.askForTime = { _ in }
            return c
        }
    }

    private let queue = Queue(), keeper = Keeper()
    private var defaults: UserDefaults!
    override func setUp() async throws { defaults = UserDefaults(suiteName: "downloads-test"); defaults.removePersistentDomain(forName: "downloads-test") }
    private func downloads() -> Downloads { Downloads(calls: queue.calls, defaults: defaults) }

    /// Two at once, one done before the other: the bar goes on and never back.
    func testFinishedOnesStayInTheSum() {
        let d = downloads()
        queue.set("a", "downloading", 900); queue.set("b", "downloading", 100)
        d.take(queue.state); d.adopt(keeper)
        XCTAssertEqual(keeper.part, 0.5, accuracy: 0.01)
        var last = keeper.part
        for step in [("a", "done", 1000), ("b", "downloading", 200), ("b", "downloading", 900)] {
            queue.set(step.0, step.1, step.2)
            d.take(queue.state)
            XCTAssertGreaterThanOrEqual(keeper.part, last, "back after \(step)")
            last = keeper.part
        }
        XCTAssertNil(keeper.ended)
        XCTAssertLessThan(keeper.part, 1)
        queue.set("b", "done", 1000)
        d.take(queue.state)
        XCTAssertEqual(keeper.ended, true)
        XCTAssertEqual(keeper.part, 1)
    }

    /// One failed or was stopped by the user: neither whole nor a success.
    func testWhatIsLeftIsNoSuccess() {
        for (state, title) in [("failed", "downloads.failed"), ("paused", "downloads.paused")] {
            let d = downloads(), k = Keeper(), q = Queue()
            q.set("a", "downloading", 500); q.set("b", "downloading", 500)
            d.take(q.state); d.adopt(k)
            q.set("a", "done", 1000)
            d.take(q.state)
            q.set("b", state, 500)
            d.take(q.state)
            XCTAssertEqual(k.ended, false, state)
            XCTAssertEqual(k.part, 0.75, accuracy: 0.01, state)
            XCTAssertEqual(k.title, L(title))
        }
    }

    /// One whose size isn't known yet isn't taken for nothing.
    func testUnknownSizes() {
        let d = downloads()
        queue.set("a", "downloading", 500); queue.set("b", "queued", 0, 0)
        d.take(queue.state); d.adopt(keeper)
        queue.set("a", "done", 1000)
        d.take(queue.state)
        XCTAssertEqual(keeper.part, 0.5, accuracy: 0.01)
        // The user takes it out: what is left is here.
        queue.items.removeLast()
        d.take(queue.state)
        XCTAssertEqual(keeper.ended, true)
    }

    /// Cancelled, all of them: nothing came.
    func testAllCancelled() {
        let d = downloads()
        queue.set("a", "downloading", 500)
        d.take(queue.state); d.adopt(keeper)
        queue.items = []
        d.take(queue.state)
        XCTAssertEqual(keeper.ended, false)
    }

    /// iOS takes its time back. What it stopped goes on later, also when the
    /// first try fails; what the user stopped doesn't.
    func testGoesOnAfterAFailedTry() async throws {
        let d = downloads()
        queue.set("mine", "paused", 300); queue.set("a", "downloading", 500); queue.set("b", "queued")
        d.take(queue.state); d.adopt(keeper)
        await d.expire()
        XCTAssertEqual(keeper.ended, false)
        XCTAssertEqual(queue.items.map(\.state), ["paused", "paused", "paused"])
        XCTAssertEqual(d.pausedBySystem, ["a", "b"])

        // The backend doesn't answer, then one of them can't.
        queue.isAway = true
        await d.goOn()
        XCTAssertEqual(d.pausedBySystem, ["a", "b"], "forgotten though nothing went on")
        queue.isAway = false; queue.refuses = ["a"]
        await d.goOn()
        XCTAssertEqual(d.pausedBySystem, ["a"], "forgotten though it didn't go on")
        queue.refuses = []
        // Known after a start, too.
        await downloads().goOn()
        XCTAssertEqual(queue.resumed, ["b", "a"])
        XCTAssertEqual(d.pausedBySystem, [])
        XCTAssertEqual(queue.items.first { $0.id == "mine" }?.state, "paused", "the user's")
    }

    /// Stopped by iOS, then by the user: it stays.
    func testTheUsersPauseStays() async throws {
        let d = downloads()
        queue.set("a", "downloading"); queue.set("b", "downloading"); queue.set("c", "downloading")
        d.take(queue.state)
        await d.expire()
        queue.refuses = ["a", "b"]
        await d.goOn()
        queue.refuses = []
        try await d.resume("a")
        try await d.pause("a")
        XCTAssertEqual(d.pausedBySystem, ["b"])
        queue.items.removeAll { $0.id == "b" }
        await d.goOn()
        XCTAssertEqual(d.pausedBySystem, [], "one that is gone")
        XCTAssertEqual(queue.resumed, ["c", "a"])
        await d.expire()
        try await d.pauseAll()
        await d.goOn()
        XCTAssertEqual(queue.resumed, ["c", "a"], "none after 全部暂停")
    }

    /// The button is where the backend takes the server, and nowhere else.
    func testOffersWhatTheBackendTakes() async throws {
        let model = AppModel.shared
        for kind in ServerKind.media + ServerKind.files {
            var s = kind.draft()
            (s.id, s.name, s.host, s.port, s.username, s.password) = ("offers-" + kind.id, kind.id, "127.0.0.1", 1, "test", "test")
            if ["SMB", "NFS"].contains(kind.id) { s.path = "/media" }
            s = try await Backend.shared.upsertServer(s)
            await model.refresh()
            var m = API.MediaItem()
            (m.id, m.serverId, m.title, m.sizeBytes) = ("offers", s.id, "Film", 1000)
            if kind.isMedia { m.remoteId = "1" }
            m.path = switch kind.id {
            case "WebDAV": "http://127.0.0.1:1/film.mkv"
            case "NFS": "nfs://127.0.0.1:1/media/film.mkv"
            case "SFTP", "FTP": kind.id.lowercased() + "://127.0.0.1:1/film.mkv"
            default: "smb://127.0.0.1/media/film.mkv"
            }
            var takes = true
            do { _ = try await Backend.shared.downloadsEstimate([API.DownloadRequest(m)]) } catch { takes = false }
            XCTAssertEqual(model.canDownload(m), takes, kind.id)
            XCTAssertEqual(takes, kind.id != ServerKind.feiniu, kind.id)
            try await Backend.shared.deleteServer(s.id)
        }
        await model.refresh()
    }
}

/// A Blu-ray that is a folder.
@MainActor
final class DiscDownloadTests: XCTestCase {
    func testOnlyAFolderComesAsOne() {
        func asks(_ change: (inout API.MediaItem) -> Void) -> Bool { var m = API.MediaItem(); m.serverId = "nas"; change(&m); return API.DownloadRequest(m).folder }
        XCTAssertTrue(asks { ($0.container, $0.hasBlurayMenu) = ("BDMV", true) })
        XCTAssertFalse(asks { ($0.container, $0.hasBlurayMenu) = ("ISO", true) })
        XCTAssertFalse(asks { $0.container = "MKV" })
        // A media server gives its films one by one, and refuses a folder.
        XCTAssertFalse(asks { ($0.container, $0.hasBlurayMenu, $0.remoteId) = ("BDMV", true, "1") })
    }

    /// All of it comes, with its folders; it opens without the server; deleted, nothing else goes.
    func testTheWholeDiscComes() async throws {
        try await Lab.requireRunning()
        for proto in ["NFS", "WebDAV"] {
            var s = Lab.server(proto)
            s.id = "disc-" + proto.lowercased()
            let server = try await Backend.shared.upsertServer(s)
            // WebDAV says that it is a disc once its folder is opened.
            let disc = try await Lab.find("2001太空漫游 (1968)", in: proto == "NFS" ? "电影" : "电影/2001太空漫游 (1968)", on: server)
            XCTAssertEqual(disc.container, "BDMV")
            if let old = Downloads.shared.item(for: disc) { try await Backend.shared.downloadDelete(old.id) }
            try await Downloads.shared.start([API.DownloadRequest(disc)])
            try await until("\(proto): the disc", 120) { ["done", "failed"].contains(Downloads.shared.item(for: disc)?.state) }
            let d = try XCTUnwrap(Downloads.shared.item(for: disc)), files = FileManager.default
            XCTAssertEqual(d.state, "done", "\(proto): \(d.error)")
            guard d.state == "done" else { try await Backend.shared.downloadDelete(d.id); continue }
            XCTAssertTrue(d.folder && d.disc, proto)
            XCTAssertEqual(d.bytes, d.total, proto)
            for f in ["index.bdmv", "MovieObject.bdmv", "PLAYLIST", "CLIPINF", "STREAM"] { XCTAssertTrue(files.fileExists(atPath: d.localPath + "/BDMV/" + f), "\(proto): \(f)") }
            let beside = URL(filePath: d.localPath).deletingLastPathComponent().appending(path: "beside.txt")
            try Data("x".utf8).write(to: beside)
            defer { try? files.removeItem(at: beside) }

            // The server is gone.
            s.port = 1; if proto == "NFS" { s.mountPort = 1 }
            _ = try await Backend.shared.upsertServer(s)
            let details = try? await FileDetails.probe(disc)
            XCTAssertEqual(details?.video?.width, 1920, "\(proto): it can't be read without the server")

            try await Backend.shared.downloadDelete(d.id)
            try await until("it gone") { !files.fileExists(atPath: d.localPath) }
            XCTAssertTrue(files.fileExists(atPath: beside.path))
            try await Backend.shared.deleteServer(server.id)
        }
    }
}
