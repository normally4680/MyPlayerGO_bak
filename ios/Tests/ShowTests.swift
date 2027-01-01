import XCTest
@testable import MyPlayerGO

/// A show made of files: which episode comes, and what is matched again.
final class ShowTests: XCTestCase {
    private func files(_ n: Int, in folder: String = "/tv/Show") -> [API.MediaItem] {
        (1...n).map { i in var m = API.MediaItem(); (m.id, m.path, m.serverId, m.showPath) = ("e\(i)", "/tv/Show/E0\(i).mkv", "nas", folder); return m }
    }
    /// The part of an episode that was seen, and when.
    private func seen(_ episode: Int, _ part: Double, at: Int) -> API.HistoryEntry {
        var h = API.HistoryEntry(); (h.path, h.durationSec, h.positionSec, h.playedAt) = ("/tv/Show/E0\(episode).mkv", 1000, part * 1000, at); return h
    }
    private func next(_ history: [API.HistoryEntry]) -> String {
        AppModel.next(of: files(4), history: history) { f in history.contains { $0.path == f.path && $0.positionSec >= $0.durationSec * Continue.done } }.id
    }

    func testTheEpisodeToGoOnWith() {
        XCTAssertEqual(next([]), "e1", "nothing seen")
        XCTAssertEqual(next([seen(2, 0.5, at: 1)]), "e2", "left half way: on with it")
        XCTAssertEqual(next([seen(2, 0.95, at: 1)]), "e3", "seen: the next one")
        XCTAssertEqual(next([seen(2, 0.01, at: 1)]), "e1", "hardly begun doesn't count")
        XCTAssertEqual(next([seen(3, 0.4, at: 1), seen(1, 0.4, at: 2)]), "e1", "of two the one played last")
        XCTAssertEqual(next([seen(3, 1, at: 5), seen(2, 0.4, at: 1)]), "e2", "half way goes before what is new")
        XCTAssertEqual(next((1...4).map { seen($0, 1, at: $0) }), "e1", "all seen: from the start")
    }

    func testAllOfAShowIsMatchedAgain() {
        let own = files(2), loose = files(1, in: "")
        let folder = Work.Folder(kind: "server", id: "nas", path: "/tv/Show")
        let show = Work(id: "s", files: own + loose, isShow: true, folders: [folder])
        XCTAssertEqual(show.toRescrape.folders, [folder])
        XCTAssertEqual(show.toRescrape.files, loose, "those in the folder come with it")
        let apart = Work(id: "t", files: loose, isShow: true)
        XCTAssertTrue(apart.toRescrape.folders.isEmpty)
        XCTAssertEqual(apart.toRescrape.files, loose)
    }
}
