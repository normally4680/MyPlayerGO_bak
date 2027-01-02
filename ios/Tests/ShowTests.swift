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

    /// Five files, the last two specials.
    func testSpecialsComeAfterTheSeasons() {
        func next(_ done: Set<String>, _ history: [API.HistoryEntry] = [], all: [API.MediaItem]? = nil) -> String {
            AppModel.next(of: all ?? files(5), history: history, isSpecial: { ["e4", "e5"].contains($0.id) }) { done.contains($0.id) }.id
        }
        XCTAssertEqual(next([]), "e1")
        XCTAssertEqual(next(["e4"]), "e1", "a special alone is no beginning")
        XCTAssertEqual(next(["e1", "e4"]), "e2", "a special seen in between")
        XCTAssertEqual(next(["e1", "e2", "e3"]), "e4", "the seasons are over")
        XCTAssertEqual(next(["e1", "e2", "e3", "e4"]), "e5")
        XCTAssertEqual(next(["e1", "e2", "e3", "e4", "e5"]), "e1", "all seen: from the start")
        XCTAssertEqual(next(["e1"], [seen(4, 0.5, at: 1)]), "e4", "left half way: on with it")
        XCTAssertEqual(next(["e4"], all: Array(files(5).suffix(2))), "e5", "nothing but specials")
        XCTAssertEqual(next([], all: []), "")
    }

    func testWhatIsASpecial() {
        func special(_ path: String, _ season: Int? = nil, _ episode: Int = 1) -> Bool {
            var i = API.MediaItem(); i.path = path
            return Works.isSpecial(i, season.map { Match(key: "tmdb|1", isShow: true, season: $0, episode: $0 < 0 ? 0 : episode) })
        }
        XCTAssertTrue(special("/tv/Show/01.mkv", 0), "the match says so")
        XCTAssertFalse(special("/tv/Show/Specials/Show.S00E01.mkv", 1), "the match knows better")
        XCTAssertTrue(special("/tv/Show/Show.S00E01.mkv", 0, 0), "a match without numbers says nothing")
        XCTAssertFalse(special("/tv/Show/extra.mkv", 0, 0))
        for p in ["/tv/Show/Show.S00E01.mkv", "/tv/Show/S00 E01.mkv", "/tv/Show/Specials/01.mkv", "/tv/Show/Season 00/01.mkv", "/tv/Show/OVA/01.mkv", "/tv/Show/番外/01.mkv", "http://nas.example.invalid/%E7%89%B9%E5%88%AB%E7%AF%87/01.mkv"] { XCTAssertTrue(special(p), p) }
        for p in ["/tv/Show/Show.S01E01.mkv", "/tv/Show/Season 10/01.mkv", "/tv/Specials/Show.S02E03.mkv", "/tv/The Specials/Season 1/01.mkv", "01.mkv", ""] { XCTAssertFalse(special(p), p) }
    }

    func testNumbersOfAnotherMatch() {
        func guess(_ s: Int, _ e: Int) -> API.Guess { var g = API.Guess(); (g.season, g.episode) = (s, e); return g }
        func meta(_ s: Int, _ e: Int) -> API.MetaView { var m = API.MetaView(); (m.kind, m.season, m.episode) = ("tv", s, e); return m }
        func numbers(_ g: API.Guess, _ name: String = "", _ m: API.MetaView? = nil) -> [Int] { let n = MatchModel.numbers(g, named: name, known: m); return [n.season, n.episode] }
        XCTAssertEqual(numbers(guess(0, 1)), [0, 1], "a special stays one")
        XCTAssertEqual(numbers(guess(0, 0)), [1, 1], "nothing known")
        XCTAssertEqual(numbers(guess(2, 0)), [2, 1])
        XCTAssertEqual(numbers(guess(0, 0), "x.mkv", meta(0, 3)), [0, 3])
        XCTAssertEqual(numbers(guess(0, 0), "x.mkv", meta(0, 0)), [1, 1])
        XCTAssertEqual(numbers(guess(0, 2), "Show.S00E02.mkv", meta(1, 2)), [0, 2], "the name corrects an old match")
        XCTAssertEqual(numbers(guess(1, 2), "02.mkv", meta(0, 2)), [0, 2], "of a folder of specials")
        XCTAssertEqual(numbers(guess(1, 2), "Show.S01E02.mkv", meta(0, 2)), [1, 2])
        func own(_ g: API.Guess, _ m: API.MetaView?) -> [Int] { let n = MatchModel.ownNumbers(g, known: m); return [n.season, n.episode] }
        XCTAssertEqual(own(guess(1, 1), meta(0, 1)), [0, 1], "the form keeps 0")
        XCTAssertEqual(own(guess(1, 4), meta(0, 0)), [1, 4])
        XCTAssertEqual(own(guess(0, 4), nil), [0, 4])
    }

    @MainActor func testLabel() {
        func label(_ s: Int, _ e: Int) -> String { var m = API.MetaView(); (m.kind, m.season, m.episode) = ("tv", s, e); return API.MediaItem().dressed(with: m).episodeLabel }
        XCTAssertEqual(label(0, 1), "S00E01")
        XCTAssertEqual(label(2, 9), "S02E09")
        XCTAssertEqual(label(0, 0), "")
        XCTAssertEqual(label(3, 0), "")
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
