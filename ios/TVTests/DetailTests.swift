import XCTest
@testable import MyPlayerGOTV

/// What the pages of films, series and files know.
@MainActor final class DetailTests: XCTestCase {
    private func source(_ id: String, _ container: String, height: Int = 1080) -> API.MSSource {
        var s = API.MSSource(), v = API.MSStream()
        (v.type, v.width, v.height) = ("Video", height * 16 / 9, height)
        (s.id, s.container, s.streams, s.disc) = (id, container, [v], container == "iso")
        return s
    }
    private func film(_ id: String, _ sources: [API.MSSource]) -> ServerFilmModel {
        var i = API.MSItem(), d = API.ItemDetail()
        (i.id, i.serverId, i.type, d.sources) = (id, "test", "Movie", sources)
        ServerFilmModel.know(i, d)
        return keep(ServerFilmModel(i))
    }

    func testAFileComesBeforeADisc() {
        let f = film("disc", [source("a", "iso"), source("b", "mkv")])
        XCTAssertEqual(f.source("")?.id, "b")
        XCTAssertEqual(f.source("a")?.id, "a", "but the one that was chosen stays")
        XCTAssertEqual(f.source("gone")?.id, "b")
    }

    func testVersionsHaveNamesOfTheirOwn() {
        XCTAssertEqual(API.MSSource.names([source("a", "mkv", height: 2160), source("b", "mkv")]), ["4K", "1080P"])
        XCTAssertEqual(API.MSSource.names([source("a", "mkv"), source("b", "mp4")]), ["1080P MKV", "1080P MP4"])
    }

    func testNamesOnlyTracksThereAre() {
        XCTAssertEqual(source("a", "mkv").name(of: .track(3)), L("detail.subtitles"))
        XCTAssertEqual(source("a", "mkv").name(of: .automatic), L("detail.auto"))
    }

    func testEpisodesAreNumberedByTheirNames() {
        var f = API.MediaItem()
        f.path = "/剧集/Show/Show.S02E07.1080p.mkv"
        let e = FileShowModel.episode(f)
        XCTAssertEqual([e.season, e.episode], [2, 7])
        XCTAssertEqual(FileShowModel.name(season: 0), L("detail.series.specials"))
    }

    func testDirectorsStandBeforeTheCastOnce() {
        var m = API.MetaView(), a = API.MetaPerson()
        a.name = "A"
        (m.cast, m.directors) = ([a], ["A", "B"])
        XCTAssertEqual(FilePeople.all(m).map(\.name), ["B", "A"])
    }

    func testAges() {
        XCTAssertEqual(PersonModel.age("1928-07-26", "1999-03-07"), 70)
        XCTAssertEqual(PersonModel.age("", ""), 0)
    }

    func testTheMatchLeadsBackToItsPage() {
        let r = keep(Router()), page = Page.place(.file(API.MediaItem())), q = MatchRequest(item: API.MediaItem())
        r.paths[r.tab] = [page, .match(q), .matchConfirm(q, API.Candidate(), season: 1, episode: 1)]
        r.endMatch()
        XCTAssertEqual(r.paths[r.tab], [page])
    }
}
