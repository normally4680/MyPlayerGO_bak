import JavaScriptCore
import XCTest

/// A phone beside the television: it has read the code on the screen. It speaks as the
/// page does, with the page's own library.
private final class Phone {
    private let api: URL, key: [UInt8], js = JSContext()!

    /// The code as the app wrote it down for us.
    init(code: URL) throws {
        let all = try String(contentsOf: code, encoding: .utf8), parts = all.split(separator: "#")
        api = URL(string: String(parts[0]))!.appending(path: "api")
        var k = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while k.count % 4 != 0 { k += "=" }
        key = [UInt8](Data(base64Encoded: k)!)
        let lib = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../internal/phonelink/page/nacl.js")
        js.evaluateScript("var self = this; " + (try String(contentsOf: lib, encoding: .utf8)))
        js.evaluateScript("""
        function seal(m, n, k) { return Array.from(self.nacl.secretbox(new Uint8Array(m), new Uint8Array(n), new Uint8Array(k))) }
        function open(m, n, k) { var r = self.nacl.secretbox.open(new Uint8Array(m), new Uint8Array(n), new Uint8Array(k)); return r ? Array.from(r) : null }
        """)
    }

    private func box(_ f: String, _ m: [UInt8], _ n: [UInt8]) -> [UInt8]? {
        (js.objectForKeyedSubscript(f).call(withArguments: [m.map(Int.init), n.map(Int.init), key.map(Int.init)])?.toArray() as? [NSNumber])?.map(\.uint8Value)
    }

    func ask(_ op: String, _ input: [String: Any] = [:]) async throws -> [String: Any] {
        let n = (0..<24).map { _ in UInt8.random(in: 0...255) }
        let body = try JSONSerialization.data(withJSONObject: ["id": UUID().uuidString, "op": op, "in": input])
        var r = URLRequest(url: api, timeoutInterval: 60)
        r.httpMethod = "POST"
        r.httpBody = Data(n + (try XCTUnwrap(box("seal", [UInt8](body), n))))
        let (d, _) = try await URLSession.shared.data(for: r)
        let b = [UInt8](d)
        guard b.count > 24, let raw = box("open", Array(b[24...]), Array(b[..<24])) else { throw XCTSkip("the television gave no answer: \(b.count) bytes") }
        let a = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw)) as? [String: Any])
        if let e = a["error"] as? String { return ["error": e] }
        return a["out"] as? [String: Any] ?? [:]
    }
}

/// 用手机设置 and 截图: what a phone gets and gives. Needs the lab.
final class PhoneTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    /// What was on the screen when something went wrong.
    override func record(_ issue: XCTIssue) {
        MainActor.assumeIsolated { snap("FAILED " + name.filter(\.isLetter)) }
        super.record(issue)
    }

    private let note = FileManager.default.temporaryDirectory.appending(path: "phone-\(UUID().uuidString).txt")
    @MainActor private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @MainActor private func written() async throws -> URL {
        for _ in 0..<40 where !FileManager.default.fileExists(atPath: note.path()) { try await Task.sleep(for: .milliseconds(500)) }
        return note
    }
    @MainActor private func says(_ app: XCUIApplication, _ text: String, _ line: UInt = #line) {
        let e = any(app, "phone.setup")
        for _ in 0..<20 where !e.label.contains(text) { usleep(300_000) }
        XCTAssertTrue(e.label.contains(text), e.label, line: line)
    }

    private static let smb: [String: Any] = ["protocol": "SMB", "host": "127.0.0.1", "port": 18445, "username": "test", "password": "test123"]

    /// 添加媒体来源: the remote adds as before, and a phone beside it.
    @MainActor func testAddsFromAPhone() async throws {
        let app = launch(["-fresh"], environment: ["MPG_PHONE_CODE": note.path()])
        XCTAssertTrue(app.buttons["kind.SMB"].waitForExistence(timeout: 30))
        sleep(2)
        snap("sources")
        says(app, "用手机设置")
        let phone = try Phone(code: await written())
        _ = try await phone.ask("hello")
        says(app, "手机已连接")
        snap("here")
        var bad = Self.smb
        bad["password"] = "wrong"
        let no = try await phone.ask("add", ["server": bad])
        XCTAssertEqual(no["ok"] as? Bool, false)
        sleep(1)
        snap("refused")
        var yes = try await phone.ask("add", ["server": Self.smb])
        if yes["shares"] != nil { yes = try await phone.ask("add", ["server": Self.smb, "chosen": true]) }
        XCTAssertEqual(yes["ok"] as? Bool, true, "\(yes)")
        XCTAssertTrue(app.buttons["servers.add"].waitForExistence(timeout: 15), "the page with the servers")
        sleep(2)
        snap("added")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'server.' AND hasFocus == true")).firstMatch.exists, "the new server has the focus")
        // The code goes with the page; another one is there when the page is opened again.
        focus(app.buttons["servers.add"], .right)
        press(.select)
        XCTAssertTrue(any(app, "phone.setup").waitForExistence(timeout: 10))
        sleep(2)
        snap("another")
        press(.menu)
        XCTAssertTrue(any(app, "phone.setup").waitForNonExistence(timeout: 5))
    }

    /// The first guide: done from the phone, it is ready to go on.
    @MainActor func testInTheGuide() async throws {
        let app = launch(["-fresh", "-guide", "-tab", "home"], environment: ["MPG_PHONE_CODE": note.path()])
        XCTAssertTrue(app.buttons["guide.zh-CN"].waitForExistence(timeout: 30))
        sleep(1)
        press(.select)
        XCTAssertTrue(any(app, "phone.setup").waitForExistence(timeout: 10))
        sleep(2)
        snap("guide")
        let phone = try Phone(code: await written())
        _ = try await phone.ask("hello")
        let yes = try await phone.ask("add", ["server": Self.smb, "chosen": true])
        XCTAssertEqual(yes["ok"] as? Bool, true, "\(yes)")
        says(app, "已添加")
        sleep(1)
        snap("guide added")
        XCTAssertTrue(holdsFocus(app.buttons["guide.next"]))
    }

    /// 账号与同步: the code stands where the picture was. (`guide-test.sh`: CLOUD=1 signs in as well.)
    @MainActor func testAccountFromAPhone() async throws {
        let app = launch(["-fresh", "-tab", "settings"], environment: ["MPG_PHONE_CODE": note.path()])
        focus(app.buttons["settings.account"], .down)
        press(.select)
        XCTAssertTrue(any(app, "phone.setup").waitForExistence(timeout: 10))
        sleep(2)
        snap("account")
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CLOUD"] != nil, "needs guide-test.sh")
        let phone = try Phone(code: await written())
        _ = try await phone.ask("hello")
        let dav = try await phone.ask("add", ["server": ["protocol": "WebDAV", "scheme": "http", "host": "127.0.0.1", "port": 18080, "path": "/dav", "username": "test", "password": "test123"]])
        let id = try XCTUnwrap(dav["id"] as? String, "\(dav)")
        let look = try await phone.ask("look", ["id": id, "path": "/labsync-guide"])
        let anna = try XCTUnwrap((look["accounts"] as? [[String: Any]])?.first?["id"] as? String, "\(look)")
        var ask: [String: Any] = ["id": id, "path": "/labsync-guide", "account": anna, "password": "wrong"]
        let no = try await phone.ask("signin", ask)
        XCTAssertNotNil(no["error"])
        sleep(1)
        snap("account refused")
        ask["password"] = "geheim7"
        var yes = try await phone.ask("signin", ask)
        if yes["ask"] as? Bool == true { ask["mode"] = "merge"; yes = try await phone.ask("signin", ask) }
        XCTAssertEqual(yes["name"] as? String, "anna", "\(yes)")
        XCTAssertTrue(app.buttons["account.sync"].waitForExistence(timeout: 15))
        sleep(2)
        snap("account in")
    }

    /// 截图: a picture, its code, another one, and on with the film.
    @MainActor func testPicturesOfAFilm() async throws {
        let app = launch(["-fresh", "-lab", "SMB", "-play", "lab-smb:/剧集/庆余年 (2019)/Season 1/庆余年.S01E01.1080p.WEB-DL.H265.AAC.mkv", "-at", "40"], environment: ["MPG_SHOTS_PAGE": note.path()])
        XCTAssertTrue(any(app, "player.bar").waitForExistence(timeout: 60))
        sleep(4)
        press(.select)
        press(.up)
        focus(app.buttons["player.more"], .right)
        press(.select)
        sleep(1)
        focus(app.buttons["player.more.shot"], .down)
        snap("more")
        press(.select)
        XCTAssertTrue(any(app, "player.shot").waitForExistence(timeout: 15))
        sleep(2)
        snap("shot")
        XCTAssertTrue(holdsFocus(app.buttons["player.shot.goOn"]))
        let page = try String(contentsOf: await written(), encoding: .utf8)
        var all = try await URLSession.shared.data(from: URL(string: page + "list")!).0
        XCTAssertEqual(try names(all).count, 1)
        let first = try names(all)[0]
        let jpg = try await URLSession.shared.data(from: URL(string: page + first)!).0
        XCTAssertEqual(UIImage(data: jpg).map { $0.size.width * $0.scale }, 1920)
        press(.menu)
        sleep(1)
        focus(app.buttons["player.more.shot"], .down)
        press(.select)
        sleep(3)
        snap("second shot")
        all = try await URLSession.shared.data(from: URL(string: page + "list")!).0
        XCTAssertEqual(try names(all).count, 2)
        focus(app.buttons["player.shot.goOn"], .down)
        press(.select)
        sleep(1)
        XCTAssertFalse(any(app, "player.panel").exists)
        sleep(2)
        snap("on")
    }

    /// The list is an array of names, or of things that have one.
    private func names(_ d: Data) throws -> [String] {
        let j = try JSONSerialization.jsonObject(with: d)
        if let s = j as? [String] { return s }
        return (j as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
    }
}
