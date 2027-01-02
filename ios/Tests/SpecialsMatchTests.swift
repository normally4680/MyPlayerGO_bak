import XCTest
@testable import MyPlayerGO

/// A show with specials (测试/特别篇 of the lab) is matched by itself, against
/// a TMDB of the test's own.
@MainActor
final class SpecialsMatchTests: XCTestCase {
    private var before = API.SoftwareSettings()
    override func setUp() async throws { try await Lab.requireRunning(); before = AppModel.shared.settings }
    override func tearDown() async throws { AppModel.shared.settings = before; await AppModel.shared.saveNow() }

    func testByCodeAndByFolder() async throws {
        let tmdb = try await TinyServer { path in
            let c = URLComponents(string: path), q = c?.queryItems?.first { $0.name == "query" }?.value ?? ""
            func json(_ v: Any) -> TinyServer.Answer { .init(body: (try? JSONSerialization.data(withJSONObject: v)) ?? Data()) }
            switch c?.path ?? "" {
            case "/3/search/tv": return json(["page": 1, "results": q == "实验剧" ? [["id": 900001, "name": "实验剧", "original_name": "Lab Show", "first_air_date": "2020-01-01", "popularity": 9]] : []])
            case "/3/search/movie": return json(["page": 1, "results": []])
            case "/3/tv/900001": return json(["id": 900001, "name": "实验剧", "original_name": "Lab Show", "first_air_date": "2020-01-01", "overview": "一部剧", "episode_run_time": [24]])
            case "/3/tv/900001/season/0/episode/1": return json(["name": "番外一", "overview": "幕后", "still_path": "/s1.jpg"])
            case "/3/tv/900001/season/0/episode/2": return json(["name": "番外二", "still_path": "/s2.jpg"])
            case "/3/tv/900001/season/1/episode/1": return json(["name": "第一课"])
            case "/3/tv/900001/season/1/episode/2": return json(["name": "第二课"])
            default: return nil
            }
        }
        let model = AppModel.shared
        (model.settings.tmdbApiUrl, model.settings.tmdbImageUrl) = ("http://127.0.0.1:\(tmdb.port)/3", "http://127.0.0.1:\(tmdb.port)")
        (model.settings.tmdbKey, model.settings.scrapeProviders, model.settings.scrapeEnabled) = ("0123456789abcdef0123456789abcdef", ["tmdb"], true)
        await model.saveNow()

        let server = try await Backend.shared.upsertServer(Lab.server("SMB"))
        await model.refresh()
        var folder = "/"
        for part in ["测试", "特别篇", "实验剧 (2020)"] {
            let inside = try await Backend.shared.listDirectory(server.id, path: folder).entries
            folder = try XCTUnwrap(inside.first { $0.name == part }, part).path
        }
        let found = try await Backend.shared.folderEpisodes("server", id: server.id, path: folder)
        XCTAssertEqual(found.map { [$0.season, $0.episode] }, [[1, 1], [1, 2], [0, 1], [0, 2]], "what the folder says")
        let files = found.map { e in var i = e.item; (i.showPath, i.isRealFile) = (folder, true); return i }
        let keys = files.map(MetaStore.key), reqs = files.map { f in var r = API.MetaReq(); (r.key, r.name) = (MetaStore.key(f), MetaStore.fileName(f.path)); return r }
        for k in keys { try await Backend.shared.metaForget(k) }
        try await Backend.shared.metaRescrape(reqs)
        var metas: [String: API.MetaView] = [:]
        for _ in 0..<80 where metas.count < 4 { try await Task.sleep(for: .milliseconds(250)); metas = try await Backend.shared.metaLookup(reqs) }
        let got = keys.map { k in metas[k].map { "\($0.title) \($0.season)x\($0.episode) \($0.episodeTitle)" } ?? "none" }
        print("PROOF", got)
        XCTAssertEqual(got, ["实验剧 1x1 第一课", "实验剧 1x2 第二课", "实验剧 0x1 番外一", "实验剧 0x2 番外二"])
        XCTAssertFalse(tmdb.asked.contains { $0.contains("season/1/episode/3") })

        // What the pages make of it.
        for k in keys { if let m = metas[k] { MetaStore.shared.set(k, m) } }
        XCTAssertEqual(files.map { MetaStore.shared.dressed($0).episodeLabel }, ["S01E01", "S01E02", "S00E01", "S00E02"])
        let w = Works.group(files.reversed(), matches: Dictionary(uniqueKeysWithValues: zip(files, keys).compactMap { f, k in metas[k].map { (Works.fileKey(f), Match($0)) } }))
        XCTAssertEqual(w.count, 1)
        XCTAssertEqual(w.first?.files.map(\.path), files.map(\.path), "the specials last")
        XCTAssertEqual(AppModel.next(of: files, history: [], isSpecial: { Works.isSpecial($0, MetaStore.shared.slot(for: $0).meta.map(Match.init)) }) { $0.path == files[2].path }.path, files[0].path)
        for k in keys { try await Backend.shared.metaForget(k); MetaStore.shared.set(k, nil) }
    }
}
