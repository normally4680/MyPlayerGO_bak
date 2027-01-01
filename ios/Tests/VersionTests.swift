import XCTest
@testable import MyPlayerGO

/// Several versions of one film on a media server, each a download of its own.
@MainActor
final class VersionTests: XCTestCase {
    func testTheVersionOfAnAddress() {
        for (address, want) in [("http://emby.example.invalid:8096/Videos/77/stream?static=true&api_key=x&MediaSourceId=mediasource_12", "mediasource_12"),
                                ("http://jelly.example.invalid/base/Videos/ab/stream.iso?MediaSourceId=c%2Bd", "c+d"),
                                ("http://plex.example.invalid:32400/library/parts/345/1700000000/file.mkv?download=1", "part:345"),
                                ("http://127.0.0.1:1/stream/smb/nas?path=media/a.mkv", ""), ("http://jelly.example.invalid/Videos/ab/stream", ""), ("", "")] {
            XCTAssertEqual(API.MediaItem.version(of: address), want, address)
        }
    }

    /// The film's page asks for the one picked there.
    func testAsksForThePickedOne() async throws {
        try await Lab.requireRunning()
        for (proto, port, password) in [("Emby", 18196, "test123"), ("Jellyfin", 18096, "test123"), ("Plex", 13240, "lab-plex-token")] {
            var s = Lab.server("Jellyfin")
            (s.id, s.protocol, s.port, s.password) = ("versions-\(port)", proto, port, password)
            s = try await Backend.shared.upsertServer(s)
            await AppModel.shared.refresh()
            var q = API.MSQuery()
            (q.types, q.recursive, q.limit) = (["Movie"], true, 60)
            var tried = 0
            for f in try await Backend.shared.msItems(s.id, q: q).items where tried < 2 {
                let film = ServerFilmModel(f)
                await film.load()
                guard film.sources.count > 1 else { continue }
                tried += 1
                var seen = Set<String>()
                for source in film.sources {
                    let r = API.DownloadRequest(try XCTUnwrap(film.download(source.id)))
                    XCTAssertEqual(r.streamUrl, source.streamUrl, "\(proto) \(f.name)")
                    XCTAssertEqual(r.sizeBytes, source.size, "\(proto) \(f.name)")
                    XCTAssertEqual(r.remoteId, film.owner(source).id, "\(proto) \(f.name)")
                    seen.insert(r.remoteId + "|" + API.MediaItem.version(of: r.streamUrl))
                }
                XCTAssertEqual(seen.count, film.sources.count, "\(proto) \(f.name): \(seen)")
            }
            // The lab's others have each film once.
            if proto == "Jellyfin" { XCTAssertGreaterThan(tried, 0, "\(proto) has no film in two versions") }
            try await Backend.shared.deleteServer(s.id)
        }
        await AppModel.shared.refresh()
    }

    /// One version here doesn't say that the other is.
    func testWhichOneIsHere() {
        func item(_ id: String, _ version: String) -> API.DownloadItem { var d = API.DownloadItem(); (d.id, d.serverId, d.remoteId, d.version, d.state) = (id, "s", "1", version, "done"); return d }
        func found(_ all: [API.DownloadItem], _ version: String) -> String? {
            let d = Downloads(defaults: UserDefaults(suiteName: "versions-test")!)
            var s = API.DownloadsState(), m = API.MediaItem()
            s.items = all
            (m.serverId, m.remoteId) = ("s", "1")
            d.take(s)
            return d.item(for: m, version: version)?.id
        }
        XCTAssertNil(found([item("a", "4k")], "hd"))
        XCTAssertEqual(found([item("a", "4k"), item("b", "hd")], "hd"), "b")
        XCTAssertEqual(found([item("a", "4k"), item("b", "hd")], ""), "a", "a list doesn't know the version")
        XCTAssertEqual(found([item("old", "")], "hd"), "old", "from before")
        XCTAssertEqual(found([item("old", ""), item("b", "hd")], "hd"), "b")
    }

    /// Played from 下载 it is that copy.
    func testPlaysThatCopy() async throws {
        for (proto, version) in [("Emby", "mediasource_12"), ("Plex", "part:345")] {
            var s = Lab.server("Jellyfin"), d = API.DownloadItem()
            (s.id, s.protocol, s.path) = ("copy-\(proto)", proto, "/base")
            s = try await Backend.shared.upsertServer(s)
            await AppModel.shared.refresh()
            (d.serverId, d.remoteId, d.path, d.version) = (s.id, "77", "/films/a.mkv", version)
            XCTAssertEqual(API.MediaItem.version(of: d.media.playablePath), version, d.media.playablePath)
            XCTAssertTrue(d.media.playablePath.hasPrefix("http://127.0.0.1:18096/base/"), d.media.playablePath)
            d.version = ""
            XCTAssertEqual(d.media.playablePath, "/films/a.mkv")
            try await Backend.shared.deleteServer(s.id)
        }
        await AppModel.shared.refresh()
    }
}
