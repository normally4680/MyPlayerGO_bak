import XCTest
@testable import MyPlayerGO

/// 显示刮削后的片名, on and off.
@MainActor
final class ShownTitleTests: XCTestCase {
    private var before = false
    override func setUp() async throws { before = AppModel.shared.settings.showScrapedTitle; AppModel.shared.settings.showScrapedTitle = false }
    override func tearDown() async throws { AppModel.shared.settings.showScrapedTitle = before; await AppModel.shared.saveNow() }

    private func file(_ path: String, _ title: String, server: String = "titles-smb") -> API.MediaItem {
        var i = API.MediaItem()
        (i.id, i.path, i.title, i.serverId, i.kind, i.isRealFile) = (path, path, title, server, "movie", true)
        if path.hasPrefix("http") { i.streamUrl = "http://127.0.0.1:1/stream/webdav/x" }
        return i
    }
    private func match(_ title: String, season: Int = 0, episode: Int = 0, named: String = "") -> API.MetaView {
        var m = API.MetaView()
        (m.id, m.source, m.title, m.kind, m.season, m.episode, m.episodeTitle) = (title.hashValue & 0xffff, "tmdb", title, episode > 0 ? "tv" : "movie", season, episode, named)
        return m
    }

    func testWholeNames() async throws {
        for (proto, id) in [("SMB", "titles-smb"), ("WebDAV", "titles-dav"), ("Jellyfin", "titles-jf")] { var s = Lab.server(proto); s.id = id; s.port = 1; try await Backend.shared.upsertServer(s) }
        await AppModel.shared.refresh()
        let model = AppModel.shared
        for (path, name) in [("smb://nas.example.invalid/m/Some Film [2160p] (UHD)_x265-GRP.mkv", "Some Film [2160p] (UHD)_x265-GRP.mkv"), ("smb://nas.example.invalid/m/What? A Film.mkv", "What? A Film.mkv")] {
            XCTAssertEqual(file(path, "Some Film").shownTitle, name)
        }
        XCTAssertEqual(file("http://nas.example.invalid/dav/%E5%BD%B1%20%5B1080p%5D.mkv?x=1", "影", server: "titles-dav").shownTitle, "影 [1080p].mkv")
        // Matched or not; what is handed on stays the tidy one.
        let one = file("smb://nas.example.invalid/m/A_Film.2020.1080p.mkv", "A Film")
        XCTAssertEqual(one.dressed(with: match("Ein Film")).shownTitle, "A_Film.2020.1080p.mkv")
        XCTAssertEqual(one.dressed(with: match("Ein Film")).title, "A Film")
        XCTAssertEqual(one.dressed(with: match("Ein Film")).playerTitle, "A Film")
        // What isn't a film in a file goes by its title.
        var other = one; other.remoteId = "7"
        XCTAssertNil(other.rawName)
        XCTAssertNil(file("http://jelly.example.invalid/Videos/ab/stream", "Film", server: "titles-jf").rawName)
        for kind in ["music", "image"] { other = one; other.kind = kind; XCTAssertNil(other.rawName, kind) }
        XCTAssertNil(file("smb://nas.example.invalid/m/Song.flac", "Song").rawName)

        // Every place that shows one.
        let meta = match("Ein Film"), work = Work(id: "w", files: [one]), whole = "A_Film.2020.1080p.mkv"
        MetaStore.shared.set(MetaStore.key(one), meta)
        XCTAssertEqual(WorkLook(work, meta: meta, cover: nil).title, whole)
        var h = API.HistoryEntry()
        (h.mediaId, h.path, h.serverId, h.title) = (one.id, one.path, one.serverId, "A Film")
        XCTAssertEqual(HistoryLook(h).title, whole)
        let part = file("smb://nas.example.invalid/m/Show.S01E02.x264.mkv", "Show S01E02"), its = match("Die Serie", season: 1, episode: 2, named: "Zwei")
        MetaStore.shared.set(MetaStore.key(part), its)
        XCTAssertEqual(FileShowModel.words(.init(item: part, season: 1, episode: 2)).title, "Show.S01E02.x264.mkv")
        (h.mediaId, h.path) = (part.id, part.path)
        XCTAssertEqual(HistoryLook(h).title, "Show.S01E02.x264.mkv")
        let index = SearchIndex()
        func found(_ words: String) async -> [String] { await index.run(words, scope: .all, limit: 10).groups.flatMap(\.hits).map(\.title) }
        var data = API.SearchMeta()
        (data.key, data.title, data.source, data.id) = (Works.fileKey(one), "Ein Film", "tmdb", 5)
        let show = Work(id: "s", files: [part], isShow: true)
        await index.setLibrary([work, show], metas: [data], scraped: false, names: [Works.fileKey(one): whole, Works.fileKey(part): "Show.S01E02.x264.mkv"])
        var hits = await found("ein film")
        XCTAssertEqual(hits.first, whole, "found by its match, called by its file")
        hits = await found("s01e02")
        XCTAssertTrue(hits.contains("Show.S01E02.x264.mkv"), "\(hits)")

        // On: as it was.
        model.settings.showScrapedTitle = true
        XCTAssertNil(one.rawName)
        XCTAssertEqual(one.dressed(with: meta).shownTitle, "Ein Film")
        XCTAssertEqual(one.shownTitle, "A Film")
        XCTAssertEqual(WorkLook(work, meta: meta, cover: nil).title, "Ein Film")
        XCTAssertEqual(HistoryLook(h).title, "Die Serie")
        XCTAssertEqual(FileShowModel.words(.init(item: part, season: 1, episode: 2)).title, "Zwei")
        for id in ["titles-smb", "titles-dav", "titles-jf"] { try await Backend.shared.deleteServer(id) }
        await model.refresh()
    }
}
