import CryptoKit
import XCTest
@testable import MyPlayerGO

final class BackendTests: XCTestCase {
    func testStateDecodes() async throws {
        let s = try await Backend.shared.getState()
        XCTAssertFalse(s.gatewayBase.isEmpty)
        XCTAssertFalse(s.settings.language.isEmpty)
    }

    func testErrorsArrive() async {
        do {
            _ = try await Backend.shared.listDirectory("nothing", path: "/")
            XCTFail("no error")
        } catch { XCTAssertFalse(error.localizedDescription.isEmpty) }
    }

    func testEveryTextHasEveryLanguage() {
        XCTAssertGreaterThan(StringTable.shared.entries.count, 2000)
        for (key, row) in StringTable.shared.entries {
            XCTAssertEqual(row.count, 3, key)
            XCTAssertFalse(row[0].isEmpty || row[2].isEmpty, key) // English may need no word (a counter)
        }
    }

    @MainActor func testPlurals() {
        Language.shared.code = .english
        defer { Language.shared.code = .chinese }
        XCTAssertEqual(L("browser.itemsCount", ["count": 1]), "1 item")
        XCTAssertEqual(L("browser.itemsCount", ["count": 3]), "3 items")
        Language.shared.code = .chinese
        XCTAssertEqual(L("browser.itemsCount", ["count": 3]), "3 项")
    }

    /// A PC of the same account may be set to another language, some day to one the app's screens don't have.
    @MainActor func testLanguageOfAPC() async throws {
        let model = AppModel.shared, before = model.settings.language
        defer { model.settings.language = before; Language.shared.code = .chinese }
        model.settings.language = "zh-CN" // a simulator in English has "en-US" already
        model.settings.language = "en-US"
        XCTAssertEqual(Language.shared.code, .english)
        model.settings.language = "zh-TW"
        XCTAssertEqual(Language.shared.code, .traditional)
        XCTAssertEqual(L("shell.servers"), "伺服器")
        model.settings.language = "ja-JP"
        XCTAssertEqual(Language.shared.code, .chinese)
        XCTAssertEqual(model.settings.language, "ja-JP", "the PC's setting stays")
    }

    @MainActor func testLanguageOfThePhone() {
        for (tag, want) in [("zh-Hans-CN", Language.Code.chinese), ("zh-CN", .chinese), ("zh-Hans-HK", .chinese), ("zh", .chinese), ("zh-Hant-TW", .traditional), ("zh-Hant", .traditional),
                            ("zh-TW", .traditional), ("zh-HK", .traditional), ("zh-Hant-MO", .traditional), ("en-GB", .english), ("de-DE", .chinese)] {
            XCTAssertEqual(Language.Code.of(tag), want, tag)
        }
    }

    @MainActor func testExportLeavesSecretsOut() throws {
        let config: [String: Any] = ["servers": [["protocol": "SMB", "host": "nas", "password": "geheim"]], "settings": ["tmdbKey": "geheim", "theme": "dark"], "iptv": ["url": "geheim"]]
        let out = String(decoding: try DataSettings.withoutSecrets(config), as: UTF8.self)
        XCTAssertFalse(out.contains("geheim"))
        XCTAssertTrue(out.contains("nas") && out.contains("dark") && out.contains("needsLogin"))
    }

    /// Sign-ins inside addresses, and what is made of such addresses.
    @MainActor func testExportLeavesSignedAddressesOut() throws {
        func played(_ path: String, id: String = "", remote: String = "", server: String = "") -> [String: Any] {
            ["mediaId": id.isEmpty ? path : id, "path": path, "title": "Film", "remoteId": remote, "serverId": server, "playedAt": 1]
        }
        let signed = [
            "https://lab:geheim@films.example.invalid/a.mkv", "https://geheim@films.example.invalid/a.mkv", "http://lab:ge/heim@films.example.invalid/a.mkv", "sftp://lab:geheim@nas.example.invalid/a.mkv",
            "https://films.example.invalid/a b.mkv?x=1&access_token=geheim", "https://films.example.invalid/a.mkv?X-Amz-Signature=geheim&X-Amz-Date=1", "https://films.example.invalid/a.mkv?sign=geheim",
            "https://films.example.invalid/a.mkv#token=geheim", "http://127.0.0.1:1/stream/link?target=https%3A%2F%2Flab%3Ageheim%40films.example.invalid%2Fa.mkv", "rtsp://lab:geheim@cam.example.invalid/1",
        ]
        let plain = [
            "https://films.example.invalid/a.mkv", "https://films.example.invalid/a b.mkv?quality=4k&page=2", "http://[::1]:8096/a.mkv", "http://nas.example.invalid:5005/dav/%E5%BD%B1/a.mkv",
            "smb://nas.example.invalid/media/What? key=1.mkv", "sftp://lab@nas.example.invalid:22/media/me@home.mkv", "nfs://nas.example.invalid/media/a.mkv", "/var/mobile/token=1/a.mkv", "smb://nas.example.invalid/monkey/keyboard.mkv",
        ]
        let stream = "http://jelly.example.invalid:8096/Videos/ab12/stream?static=true&X-Emby-Token=geheim&MediaSourceId=ab12"
        let hashed = "media-0c5d5e7b6b31"
        let config: [String: Any] = [
            "servers": [["id": "dav", "protocol": "WebDAV", "host": "lab:geheim@dav.example.invalid", "address": "http://lab:geheim@dav.example.invalid/dav", "path": "/dav", "lines": [["host": "lab:geheim@two.example.invalid"]]],
                        ["id": "open", "protocol": "WebDAV", "host": "open.example.invalid", "address": "http://open.example.invalid/dav"]],
            "profiles": [["id": "me", "syncEnabled": true, "username": "lab", "syncTarget": "WebDAV https://lab:geheim@sync.example.invalid/dav", "syncHost": "sync.example.invalid"]],
            "history": signed.map { played($0) } + plain.map { played($0) } + [played(stream, id: "jf-ab12", remote: "ab12", server: "jf"), played("http://lab:geheim@jelly.example.invalid/Videos/cd34/stream", id: "jf-cd34", remote: "cd34", server: "jf")],
            "songs": [["path": signed[0], "title": "Song"], ["path": plain[0], "title": "Song"]],
            "pins": [["id": "p1", "path": "https://lab:geheim@films.example.invalid/dir"], ["id": "p2", "path": "/films"]],
            "favoriteIds": [signed[4], "jf-ab12", plain[0], Self.mediaID(signed[0])], "watched": signed + plain + [Self.mediaID(signed[6]), hashed],
            "settings": ["theme": "dark", "proxyMode": "custom", "proxyUrl": "http://lab:geheim@proxy.example.invalid:8080", "tmdbApiUrl": "https://tmdb.example.invalid/3", "bangumiApiUrl": "https://bgm.example.invalid/?key=geheim",
                         "scrapeSources": [["id": "own", "url": "https://meta.example.invalid"], ["id": "own2", "url": "https://meta.example.invalid/?token=geheim"]]],
        ]
        let data = try DataSettings.withoutSecrets(config), out = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(out.contains("geheim"), out.split(separator: "\n").filter { $0.contains("geheim") }.joined(separator: "\n"))
        XCTAssertFalse(out.contains("ge\\/heim"))
        let d = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        func paths(_ k: String) -> [String] { (d[k] as? [[String: Any]] ?? []).compactMap { $0["path"] as? String } }
        // No record that couldn't play, and none lost that can.
        XCTAssertEqual(paths("history"), plain + ["http://jelly.example.invalid:8096/Videos/ab12/stream?static=true&MediaSourceId=ab12"])
        XCTAssertEqual(paths("songs"), [plain[0]])
        XCTAssertEqual(paths("pins"), ["/films"])
        XCTAssertEqual(d["favoriteIds"] as? [String], ["jf-ab12", plain[0]])
        XCTAssertEqual(d["watched"] as? [String], plain + [hashed])
        // The servers stay, and ask for their sign-in.
        let servers = try XCTUnwrap(d["servers"] as? [[String: Any]])
        XCTAssertEqual(servers.map { $0["host"] as? String }, ["dav.example.invalid", "open.example.invalid"])
        XCTAssertEqual(servers[0]["address"] as? String, "http://dav.example.invalid/dav")
        XCTAssertEqual(servers.map { $0["needsLogin"] as? Bool }, [true, nil])
        XCTAssertEqual((d["profiles"] as? [[String: Any]])?.first?["syncTarget"] as? String, "WebDAV https://sync.example.invalid/dav")
        let settings = try XCTUnwrap(d["settings"] as? [String: Any])
        XCTAssertEqual(Set(settings.keys), ["theme", "tmdbApiUrl", "scrapeSources"])
        XCTAssertEqual((settings["scrapeSources"] as? [[String: Any]])?.count, 1)
    }

    private static func mediaID(_ p: String) -> String { "media-" + Insecure.SHA1.hash(data: Data(p.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined() }
}
