import XCTest

/// 网盘 on the television, against the lab's look-alike of the services
/// (`ios/testlab/lab.sh start drives`).
final class DriveTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    override func record(_ issue: XCTIssue) {
        MainActor.assumeIsolated { snap("FAILED " + name.filter(\.isLetter)) }
        super.record(issue)
    }
    override func tearDown() { lab("life=0s&rate=60&confirm=1") }

    @discardableResult private func ask(_ path: String) -> Data { (try? Data(contentsOf: URL(string: "http://127.0.0.1:18099" + path)!)) ?? Data() }
    private func lab(_ what: String) { ask("/control?" + what) }
    private func stats() -> [String: Int] { (try? JSONDecoder().decode([String: Int].self, from: ask("/stats"))) ?? [:] }
    @MainActor private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// A code, read and confirmed by the phone; folders, a film, on where it was.
    @MainActor func testSignsInAndPlays() {
        lab("confirm=0")
        let app = launch(["-fresh", "-lab", "网盘"])
        focus(app.buttons["kind.SMB"], .down)
        focus(app.buttons["kind.quark"], .down)
        snap("drives")
        press(.select)
        XCTAssertTrue(any(app, "drive.qr").waitForExistence(timeout: 20))
        sleep(1)
        snap("drive code")
        lab("confirm=1")
        XCTAssertTrue(app.buttons["folder.电影"].waitForExistence(timeout: 30), "the drive opens by itself")
        sleep(1)
        snap("drive opened")
        for f in ["测试", "字幕"] { focus(app.buttons["folder." + f], .down, most: 30); press(.select) }
        let film = app.buttons["film.多音轨多字幕.mkv"]
        focus(film, .down)
        _ = stats()
        press(.playPause)
        XCTAssertTrue(any(app, "player.bar").waitForExistence(timeout: 20))
        sleep(8)
        press(.right, 3)
        sleep(4)
        snap("drive film")
        let s = stats()
        print("PROOF drive film", s)
        XCTAssertLessThanOrEqual(s["links"] ?? 0, 2, "a link is used again")
        XCTAssertLessThanOrEqual(s["reads"] ?? 99, 12, "over few connections")
        XCTAssertLessThanOrEqual(s["peak"] ?? 99, 4)
        for _ in 0..<4 where any(app, "player.bar").exists { press(.menu); sleep(2) }
        XCTAssertTrue(film.waitForExistence(timeout: 10))
        for _ in 0..<6 where !app.buttons["servers.add"].exists { press(.menu); sleep(1) }
        sleep(1)
        snap("drive card")
    }

    /// The link runs out and every connection breaks, as after a night asleep.
    @MainActor func testGoesOnWithANewLink() {
        let app = launch(["-fresh", "-lab", "Quark"])
        let server = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'server.srv-'")).firstMatch
        XCTAssertTrue(server.waitForExistence(timeout: 30))
        focus(server, .down)
        press(.select)
        for f in ["测试", "字幕"] { focus(app.buttons["folder." + f], .down, most: 30); press(.select) }
        let film = app.buttons["film.多音轨多字幕.mkv"]
        focus(film, .down, most: 40)
        press(.playPause)
        XCTAssertTrue(any(app, "player.bar").waitForExistence(timeout: 20))
        sleep(4)
        lab("life=1s")
        lab("rate=1") // so that it isn't all there already
        for _ in 0..<3 {
            lab("cut=1")
            press(.right, 2)
            sleep(5)
        }
        XCTAssertFalse(app.buttons["player.retry"].exists)
        let a = XCUIScreen.main.screenshot().pngRepresentation
        sleep(2)
        XCTAssertNotEqual(a, XCUIScreen.main.screenshot().pngRepresentation, "the picture moves")
        snap("drive goes on")
        let s = stats()
        print("PROOF drive cut", s)
        XCTAssertGreaterThan(s["links"] ?? 0, 1)
    }

    /// Signed out by the drive: it says so, and the way back is a code.
    @MainActor func testTheSignInEnds() {
        let app = launch(["-fresh", "-lab", "Quark"])
        let server = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'server.srv-'")).firstMatch
        XCTAssertTrue(server.waitForExistence(timeout: 30))
        lab("out=1&confirm=0")
        sleep(21) // the folder that was just read is asked for again
        focus(server, .down)
        press(.select)
        XCTAssertTrue(any(app, "folder.trouble").waitForExistence(timeout: 20))
        sleep(1)
        snap("drive signed out")
        focus(app.buttons["folder.edit"], .right)
        press(.select)
        XCTAssertTrue(any(app, "drive.qr").waitForExistence(timeout: 20))
        sleep(1)
        snap("drive again")
        lab("confirm=1")
        XCTAssertTrue(app.buttons["folder.电影"].waitForExistence(timeout: 30), "open again")
        sleep(1)
        snap("drive back")
    }

    /// The others that show a code: each opens, and a film of it plays.
    @MainActor func testAliyun() { byCode("aliyun") }
    @MainActor func test115() { byCode("115") }
    @MainActor func testTianyi() { byCode("tianyi") }
    @MainActor func testPan123() { byCode("pan123") }
    @MainActor func testThunder() { byCode("thunder") }
    @MainActor func testPikPak() { byCode("pikpak") }

    @MainActor private func byCode(_ kind: String) {
        let app = launch(["-fresh", "-lab", "网盘"]), card = app.buttons["kind." + kind]
        focus(app.buttons["kind.SMB"], .down)
        focus(app.buttons["kind.quark"], .down)
        // Four in a row: along it, back to its first and on to the next. Not further to
        // the left: there the sidebar opens.
        for _ in 0..<3 where !holdsFocus(card) {
            for _ in 0..<3 where !holdsFocus(card) { press(.right) }
            if holdsFocus(card) { break }
            press(.left, 3)
            press(.down)
        }
        XCTAssertTrue(holdsFocus(card))
        sleep(1)
        snap("drives " + kind)
        press(.select)
        XCTAssertTrue(any(app, "drive.qr").waitForExistence(timeout: 20))
        snap("drive code " + kind)
        XCTAssertTrue(app.buttons["folder.电影"].waitForExistence(timeout: 30), "the drive opens by itself")
        for f in ["测试", "字幕"] { focus(app.buttons["folder." + f], .down, most: 30); press(.select) }
        focus(app.buttons["film.多音轨多字幕.mkv"], .down)
        _ = stats()
        press(.playPause)
        XCTAssertTrue(any(app, "player.bar").waitForExistence(timeout: 20))
        sleep(8)
        press(.right, 3)
        sleep(4)
        let a = XCUIScreen.main.screenshot().pngRepresentation
        sleep(2)
        XCTAssertNotEqual(a, XCUIScreen.main.screenshot().pngRepresentation, "the picture moves")
        snap("drive film " + kind)
        let s = stats()
        print("PROOF", kind, "film", s)
        XCTAssertGreaterThan(s["bytes"] ?? 0, 4_000_000)
        XCTAssertLessThanOrEqual(s["peak"] ?? 99, 4)
    }

    /// 百度 has a page only: the phone reads the code and signs in there. The
    /// phone is `DriveTests/testSignsInForTheTelevision`, run at the same time.
    @MainActor func testByThePhone() throws {
        let to = URL(filePath: "/tmp/mpg-tv-code.txt")
        try? FileManager.default.removeItem(at: to)
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PHONE"] == "1", "needs the phone beside it")
        let app = launch(["-fresh", "-lab", "网盘"])
        focus(app.buttons["kind.SMB"], .down)
        focus(app.buttons["kind.quark"], .down)
        focus(app.buttons["kind.baidu"], .right)
        press(.select)
        let code = any(app, "drive.qr")
        XCTAssertTrue(code.waitForExistence(timeout: 20))
        sleep(1)
        snap("drive by phone")
        try XCTUnwrap(code.value as? String).write(to: to, atomically: true, encoding: .utf8)
        XCTAssertTrue(app.buttons["folder.电影"].waitForExistence(timeout: 240), "the phone has signed in")
        sleep(1)
        snap("drive from the phone")
    }
}
