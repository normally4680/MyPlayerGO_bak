import XCTest

/// Shows and films made of files: their names with 显示刮削后的片名 off, and a
/// show matched again from its card. Needs the lab (ios/testlab/lab.sh start).
final class FileNameTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    override func record(_ issue: XCTIssue) {
        MainActor.assumeIsolated { snap("FAILED " + name.filter(\.isLetter)) }
        super.record(issue)
    }
    private func any(_ app: XCUIApplication, _ text: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }

    @MainActor func testWholeNames() {
        let film = "Arrival.2016.1080p.WEB-DL.H264.DDP5.1.mp4"
        let set = launch(["-fresh", "-lab", "SMB", "-home", "-tab", "settings"])
        focus(set.buttons["settings.library"], .down)
        press(.select); sleep(1)
        let row = set.buttons.matching(NSPredicate(format: "label CONTAINS '显示刮削后的片名'")).firstMatch
        focus(row, .down, most: 30)
        press(.select); sleep(2)
        snap("names setting")
        set.terminate()

        let page = launch(["-lab", "SMB", "-home", "-show", "files:Arrival"])
        let play = page.buttons["detail.play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 60))
        sleep(4)
        snap("names film")
        XCTAssertTrue(any(page, film).exists)
        focus(play, .down)
        press(.select)
        XCTAssertTrue(page.descendants(matching: .any)["player.bar"].firstMatch.waitForExistence(timeout: 25))
        sleep(20)
        press(.playPause) // paused, it stays
        let title = page.descendants(matching: .any)["player.title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertEqual(title.label, film)
        snap("names player")
        press(.playPause); sleep(4)
        page.terminate()

        let home = launch(["-lab", "SMB", "-home", "-tab", "home"])
        XCTAssertTrue(home.staticTexts["继续观看"].firstMatch.waitForExistence(timeout: 60))
        XCTAssertTrue(any(home, film).waitForExistence(timeout: 20))
        sleep(2)
        snap("names home")
    }

    @MainActor func testMatchesAShowAgain() {
        let app = launch(["-fresh", "-lab", "SMB", "-home", "-tab", "home"])
        let show = app.buttons.matching(NSPredicate(format: "label CONTAINS '绝命毒师' OR label CONTAINS 'Breaking Bad'")).firstMatch
        XCTAssertTrue(app.buttons["hero.play"].waitForExistence(timeout: 60))
        sleep(5)
        for _ in 0..<12 where !(show.exists && show.isHittable && show.frame.maxY < 1080) { press(.down); usleep(600_000) }
        // In sight isn't yet in its row; and not further left than its first card: there the sidebar opens.
        let has = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        // The rows still move while the films are being matched.
        for _ in 0..<3 where !holdsFocus(show) {
            for _ in 0..<3 where has.exists && show.exists && has.frame.midY < show.frame.minY { press(.down); usleep(600_000) }
            for _ in 0..<8 where show.exists && has.exists && !holdsFocus(show) && has.frame.midX < show.frame.midX { press(.right) }
            for _ in 0..<8 where show.exists && has.exists && !holdsFocus(show) && has.frame.midX > show.frame.midX { press(.left) }
        }
        XCTAssertTrue(has.exists, "somebody has the focus")
        XCTAssertTrue(holdsFocus(show))
        XCUIRemote.shared.press(.select, forDuration: 1.3)
        let again = app.descendants(matching: .any)["重新刮削"].firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 8))
        sleep(1)
        snap("show menu")
        for _ in 0..<8 where !holdsFocus(again) { press(.down) }
        press(.select)
        XCTAssertTrue(any(app, "正在重新刮削").waitForExistence(timeout: 8))
        snap("show matched again")
    }
}
