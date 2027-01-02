import XCTest

/// .strm files (测试/STRM of the lab) on the pages: rows of a folder, films and
/// episodes of the library, played, and in the history.
@MainActor
final class StrmTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    private func any(_ app: XCUIApplication, _ t: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", t)).firstMatch }
    private let start = ["-lab", "SMB", "-home", "/测试/STRM", "-AppleLanguages", "(zh-Hans)"]

    func testFolder() {
        let app = launch(["-fresh"] + start + ["-open", "myplayergo://server/lab-smb"])
        let tests = app.cells.containing(NSPredicate(format: "label CONTAINS '测试'")).firstMatch.appear(40)
        for _ in 0..<4 where !tests.isHittable { app.swipeUp(velocity: .slow) }
        let folder = app.cells.containing(NSPredicate(format: "label CONTAINS 'STRM'")).firstMatch
        tests.tap(until: folder)
        let film = app.cells["row.指路 (2019).strm"]
        folder.tap(until: film)
        sleep(3)
        snap("strm folder")
        XCTAssertFalse(any(app, "0 字节").exists || any(app, "零").exists, "a size that says nothing")
        film.press(forDuration: 1.2)
        app.buttons["从头播放"].firstMatch.appear()
        sleep(1)
        snap("strm menu")
        XCTAssertFalse(app.buttons["下载"].exists, "a download of an address")
        app.buttons["从头播放"].firstMatch.tap()
        app.descendants(matching: .any)["player.picture"].firstMatch.appear(25)
        sleep(6)
        XCTAssertFalse(app.descendants(matching: .any)["player.problem"].exists)
        snap("strm plays")
    }

    func testLibrary() {
        let app = launch(["-fresh"] + start + ["-show", "files:寄生虫"])
        let play = app.buttons["detail.play"].firstMatch.appear(90)
        sleep(6)
        snap("strm film")
        XCTAssertFalse(app.buttons["detail.download"].exists)
        sleep(20)
        snap("strm film later")
        play.settled().tap()
        let picture = app.descendants(matching: .any)["player.picture"].firstMatch.appear(25), close = app.buttons["player.close"].firstMatch
        sleep(12)
        XCTAssertFalse(app.descendants(matching: .any)["player.problem"].exists)
        for _ in 0..<4 where !close.exists { picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.24)).tap(); _ = close.waitForExistence(timeout: 2) }
        snap("strm player")
        close.tap()
        sleep(3)
        app.terminate()

        let show = launch(start + ["-show", "files:Breaking Bad"])
        show.buttons["detail.play"].firstMatch.appear(60)
        sleep(3)
        snap("strm show")
        for _ in 0..<4 where !any(show, "S02E09").exists { show.swipeUp(velocity: .slow) }
        sleep(1)
        snap("strm episodes")
        show.terminate()

        let past = launch(start + ["-show", "history"])
        any(past, "寄生虫").appear(40)
        sleep(4)
        snap("strm history")
        past.terminate()

        let home = launch(start)
        any(home, "寄生虫").appear(60)
        sleep(4)
        snap("strm home")
    }
}
