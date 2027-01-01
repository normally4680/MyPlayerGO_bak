import UIKit
import PlayerEngine
import XCTest
@testable import MyPlayerGO

/// The pictures of what was played on a media server.
@MainActor
final class HistoryPictureTests: XCTestCase {
    private static func jpeg(_ width: Int) -> Data {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: 90), format: f).jpegData(withCompressionQuality: 0.8) { c in UIColor.systemTeal.setFill(); c.fill(CGRect(x: 0, y: 0, width: width, height: 90)) }
    }

    private func entry(_ server: String, _ id: String, _ title: String, path: String = "") -> API.HistoryEntry {
        var h = API.HistoryEntry()
        (h.mediaId, h.serverId, h.remoteId, h.title, h.path) = (server + "-" + id, server, id, title, path.isEmpty ? "http://127.0.0.1:1/Videos/\(id)/stream" : path)
        (h.durationSec, h.positionSec, h.playedAt) = (3000, 600, 1)
        return h
    }

    /// As the row and the card load it.
    private func picture(_ h: API.HistoryEntry) async -> UIImage? {
        let l = HistoryLook(h)
        return await ImageStore.shared.load(l.image, or: l.others, more: h.showPictures, pixels: 480)?.image
    }

    /// The episodes of the lab's servers have a still and no backdrop.
    func testEpisodesOfEveryServer() async throws {
        try await Lab.requireRunning()
        for (proto, port, password) in [("Jellyfin", 18096, "test123"), ("Emby", 18196, "test123"), ("Plex", 13240, "lab-plex-token"), (ServerKind.feiniu, 18666, "test123")] {
            var s = Lab.server("Jellyfin")
            (s.id, s.name, s.protocol, s.port, s.password) = ("pictures-\(port)", proto, proto, port, password)
            s = try await Backend.shared.upsertServer(s)
            await AppModel.shared.refresh()
            for type in ["Episode", "Movie"] {
                var q = API.MSQuery()
                (q.types, q.recursive, q.limit) = ([type], true, 3)
                var found = (try? await Backend.shared.msItems(s.id, q: q).items) ?? []
                if found.isEmpty, type == "Episode" {
                    q.types = ["Series"]
                    let shows = try await Backend.shared.msItems(s.id, q: q).items, show = try XCTUnwrap(shows.first, proto)
                    let seasons = try await Backend.shared.msSeasons(s.id, seriesID: show.id), season = try XCTUnwrap(seasons.first, proto)
                    found = try await Backend.shared.msEpisodes(s.id, seriesID: show.id, seasonID: season.id)
                }
                let item = try XCTUnwrap(found.first, "\(proto): no \(type)")
                let got = await picture(entry(s.id, item.id, item.playItem?.playerTitle ?? item.name))
                XCTAssertNotNil(got, "\(proto): \(type) \(item.name) is grey")
                if let got, type == "Episode" { XCTAssertGreaterThan(got.size.width, got.size.height, "\(proto): not the still") }
            }
            try await Backend.shared.deleteServer(s.id)
        }
        await AppModel.shared.refresh()
    }

    /// What each item has decides: its still, its show's picture, a film's
    /// backdrop, nothing. No sign-in is in an address.
    func testOneAfterTheOther() async throws {
        let still = Self.jpeg(160), show = Self.jpeg(200), wide = Self.jpeg(240)
        let fake = try await TinyServer { p in
            func json(_ s: String) -> TinyServer.Answer { .init(body: Data(s.utf8)) }
            func picture(_ d: Data) -> TinyServer.Answer { .init(type: "image/jpeg", body: d) }
            if p.hasPrefix("/Users/AuthenticateByName") { return json(#"{"AccessToken":"lab-secret-token","User":{"Id":"u1"}}"#) }
            for (id, series) in [("e1", "s1"), ("e2", "s1"), ("e3", "s2"), ("f1", "")] where p.hasPrefix("/Users/u1/Items/\(id)?") {
                return json(#"{"Id":"\#(id)","Name":"\#(id)","Type":"\#(series.isEmpty ? "Movie" : "Episode")","SeriesId":"\#(series)","SeriesName":"Show"}"#)
            }
            if p.hasPrefix("/Items/e1/Images/Primary") || p.hasPrefix("/Items/00ab/Images/Primary") { return picture(still) }
            if p.hasPrefix("/Items/s1/Images/Thumb") { return picture(show) }
            if p.hasPrefix("/Items/f1/Images/Backdrop") { return picture(wide) }
            // What isn't one.
            if p.hasPrefix("/Items/f1/Images/") { return .init(type: "image/jpeg", body: Data("no picture".utf8)) }
            return nil
        }
        var s = Lab.server("Jellyfin")
        (s.id, s.port) = ("pictures-fake-\(fake.port)", fake.port)
        s = try await Backend.shared.upsertServer(s)
        await AppModel.shared.refresh()

        var got = await picture(entry(s.id, "e1", "Show S01E01"))
        XCTAssertEqual(got?.size.width, 160, "the episode's own")
        // An entry from before the item was recorded.
        var old = entry(s.id, "00ab", "Show S01E09", path: "http://127.0.0.1:\(fake.port)/Videos/00ab/stream?static=true")
        old.remoteId = ""
        got = await picture(old)
        XCTAssertEqual(got?.size.width, 160, "an old entry")
        got = await picture(entry(s.id, "e2", "Show S01E02"))
        XCTAssertEqual(got?.size.width, 200, "the show's")
        got = await picture(entry(s.id, "f1", "Film"))
        XCTAssertEqual(got?.size.width, 240, "a film's backdrop")
        got = await picture(entry(s.id, "e3", "Other S01E01"))
        XCTAssertNil(got, "there is none")

        // Known by now: the empty places aren't asked again.
        fake.forget()
        for (id, title) in [("e1", "Show S01E01"), ("e2", "Show S01E02")] { got = await picture(entry(s.id, id, title)); XCTAssertNotNil(got) }
        XCTAssertEqual(fake.asked, [])
        XCTAssertNotNil(ImageStore.shared.cached(HistoryLook(entry(s.id, "e2", "Show S01E02")).image), "there at once")
        for a in HistoryLook(entry(s.id, "e2", "Show S01E02")).pictures + (await entry(s.id, "e2", "Show S01E02").showPictures()) { XCTAssertFalse(a.contains("token"), a) }

        // A server that isn't there any more.
        try await Backend.shared.deleteServer(s.id)
        await AppModel.shared.refresh()
        XCTAssertEqual(HistoryLook(entry(s.id, "e1", "Show S01E01")).image, "")
    }
}

/// Pictures of files nobody else has one of.
@MainActor
final class FilmFrameTests: XCTestCase {
    private let folder = ImageStore.shared.folder
    private var ours: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix("frame-") } }

    override func setUp() async throws {
        for f in ours { try? FileManager.default.removeItem(at: folder.appending(path: f)) }
        FilmFrames.shared.forget()
    }

    private func session() -> PlayerSession { PlayerSession(engine: FakePlaybackEngine()) }

    func testPlaces() {
        XCTAssertEqual(FilmFrames.places(0.5, 1000), [500, 250, 400, 600], "where it was left")
        XCTAssertEqual(FilmFrames.places(1, 1000), [250, 400, 600], "not the credits")
        XCTAssertEqual(FilmFrames.places(0, 1000), [250, 400, 600], "not the studio's name")
        XCTAssertEqual(FilmFrames.places(0.5, 0), [300, 600])
    }

    /// A real file of every kind of server.
    func testOutOfTheFilm() async throws {
        try await Lab.requireRunning()
        for proto in ["SMB", "WebDAV", "NFS", "SFTP", "FTP"] {
            let s = try await Backend.shared.upsertServer(Lab.server(proto))
            let l = try await Backend.shared.listDirectory(s.id, path: "/测试/格式")
            let file = try XCTUnwrap(l.entries.compactMap(\.media).first { $0.path.hasSuffix(".mkv") }, proto)
            await FilmFrames.shared.want(file, progress: 0.5, seconds: 10, beside: session())
            let address = FilmFrames.shared.slot(for: file).image
            XCTAssertNotNil(ImageStore.shared.cached(address), "\(proto): there at once")
            let before = address
            // The next start knows it.
            FilmFrames.shared.forget()
            XCTAssertTrue(ours.contains { before.hasSuffix($0) }, proto)
            try await Backend.shared.deleteServer(s.id)
        }
    }

    /// Its colours need a part of the engine that is off by default: without it there is no picture.
    func testDolbyVisionProfile5() async throws {
        try await Lab.requireRunning()
        let s = try await Backend.shared.upsertServer(Lab.server("SMB"))
        let l = try await Backend.shared.listDirectory(s.id, path: "/测试/HDR")
        for ending in ["mkv", "mp4"] {
            let file = try XCTUnwrap(l.entries.compactMap(\.media).first { $0.path.hasSuffix("Dolby Vision P5 2160p." + ending) })
            await FilmFrames.shared.want(file, progress: 0.5, seconds: 40, beside: session())
            let tone = await ImageStore.shared.tone(FilmFrames.shared.slot(for: file).image)
            var (r, g, b): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
            XCTAssertTrue(try XCTUnwrap(tone, "no picture").getRed(&r, green: &g, blue: &b, alpha: nil))
            XCTAssertGreaterThan(r, g * 1.5, "the clip is red; read wrongly it is green and purple")
            XCTAssertGreaterThan(r, b * 1.5)
        }
        try await Backend.shared.deleteServer(s.id)
    }

    /// One at a time, kept, made again only when one went on, and not beside a film.
    func testWhenItIsMade() async throws {
        var made: [[Double]] = []
        let was = FilmFrames.shared.make
        defer { FilmFrames.shared.make = was }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 36)).image { c in UIColor.systemTeal.setFill(); c.fill(CGRect(x: 0, y: 0, width: 64, height: 36)) }.cgImage
        var gives = true
        FilmFrames.shared.make = { _, p in made.append(p); return gives ? image : nil }
        var f = API.MediaItem()
        (f.path, f.serverId, f.isRealFile) = ("smb://nas/a.mkv", "nas", true)
        let s = session()
        await FilmFrames.shared.want(f, progress: 0.5, seconds: 1000, beside: s)
        await FilmFrames.shared.want(f, progress: 0.51, seconds: 1000, beside: s)
        XCTAssertEqual(made.count, 1, "a few seconds further it is the same")
        let first = FilmFrames.shared.slot(for: f).image
        await FilmFrames.shared.want(f, progress: 0.8, seconds: 1000, beside: s)
        XCTAssertEqual(made.map(\.first), [500, 800])
        XCTAssertNotEqual(FilmFrames.shared.slot(for: f).image, first)
        XCTAssertEqual(ours.count, 1, "the old one is gone")
        // Emptied in the settings.
        ImageStore.shared.clear()
        await FilmFrames.shared.want(f, progress: 0.8, seconds: 1000, beside: s)
        XCTAssertEqual(made.count, 3)
        // One that can't be read isn't asked again and again.
        gives = false
        var g = f; g.path = "smb://nas/b.mkv"
        await FilmFrames.shared.want(g, progress: 0.5, seconds: 1000, beside: s)
        await FilmFrames.shared.want(g, progress: 0.5, seconds: 1000, beside: s)
        XCTAssertEqual(made.count, 4)
        XCTAssertEqual(FilmFrames.shared.slot(for: g).image, "")
        // A card that has gone.
        g.path = "smb://nas/c.mkv"
        let t = Task { await FilmFrames.shared.want(g, progress: 0.5, seconds: 1000, beside: s) }
        t.cancel()
        await t.value
    }
}
