import XCTest

/// The sidebar and 返回, as the TV app has them. Needs the lab.
final class SidebarTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// From a row 返回 leads to the page's top, then opens the sidebar; a choice there opens its page.
    @MainActor func testBackAndChoose() {
        let app = launch(["-fresh", "-lab", "Jellyfin,SMB,IPTV", "-home", "-played", "-tab", "home"])
        let play = app.buttons["hero.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 40))
        sleep(2); snap("side-0-start")
        XCTAssertTrue(holdsFocus(play), "the choice closes the sidebar")
        press(.down); sleep(1); snap("side-1-row1")
        press(.down); sleep(1); snap("side-2-row2")
        press(.menu); sleep(2); snap("side-3-back1")
        XCTAssertTrue(holdsFocus(play), "返回 leads to the top first")
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 2))
        // From far down as well, where the top is long out of sight.
        press(.down, 5); sleep(1); snap("side-3-far")
        XCTAssertFalse(holdsFocus(play))
        press(.menu); sleep(2); snap("side-3-back from far")
        XCTAssertTrue(holdsFocus(play), "from every row")
        press(.menu); sleep(2); snap("side-4-back2")
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 2))
        press(.down); press(.select); sleep(3); snap("side-5-chosen")
        XCTAssertTrue(app.staticTexts["播放记录"].firstMatch.exists, "one below 首页 is 我的")
    }

    /// Down from 播放 of a series leads to the episode, 返回 to the top and then to the page before.
    @MainActor func testSeries() {
        let app = launch(["-fresh", "-lab", "Jellyfin", "-home", "-tab", "home", "-show", "lab-jellyfin/绝命毒师"])
        XCTAssertTrue(app.buttons["detail.play"].waitForExistence(timeout: 40))
        let play = app.buttons["detail.play"], episode = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'episode.'"))
        let on = NSPredicate(format: "hasFocus == true")
        sleep(4); snap("series-0")
        XCTAssertTrue(holdsFocus(play))
        press(.down); sleep(2); snap("series-1-down")
        XCTAssertTrue(episode.matching(on).firstMatch.exists, "the episode to go on with, not the seasons")
        press(.up); sleep(1); snap("series-2-up")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'season.'")).matching(on).firstMatch.exists, "the seasons are one step up")
        press(.down); press(.down); sleep(2); snap("series-3-people")
        press(.menu); sleep(2); snap("series-4-back")
        XCTAssertTrue(holdsFocus(play), "返回 leads to the top first")
        press(.menu); sleep(2); snap("series-5-home")
        XCTAssertTrue(app.buttons["hero.play"].exists, "then to the page before")
        app.terminate()
    }
}
