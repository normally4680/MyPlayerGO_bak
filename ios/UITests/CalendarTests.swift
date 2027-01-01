import XCTest

/// 日历, against the lab's look-alikes of Bangumi and 飞牛影视
/// (`ios/testlab/lab.sh start online`). The big pictures come from TMDB.
final class CalendarTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        for p in ["18666/control?reset=1", "18667/control?reset=1&confirm=1"] { _ = try? Data(contentsOf: URL(string: "http://127.0.0.1:" + p)!) }
    }
    override func record(_ issue: XCTIssue) {
        MainActor.assumeIsolated { snap("FAILED " + name.filter(\.isLetter)) }
        super.record(issue)
    }
    @MainActor private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// The week, another day, back; then a show that is here: its page, and it plays.
    @MainActor func testTheWeekAndAShow() {
        let app = launch(["-fresh", "-lab", "Online,Feiniu", "-home", "-AppleLanguages", "(zh-Hans)", "-open", "myplayergo://calendar"])
        app.buttons["day.1"].appear(40)
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'airing.'")).firstMatch.appear(40)
        sleep(6)
        snap("calendar today")
        // Without a time it stands last.
        app.buttons["airing.庆余年"].firstMatch.found(in: app, 40)
        let today = (Calendar(identifier: .gregorian).component(.weekday, from: .now) + 5) % 7 + 1, other = today == 3 ? 5 : 3
        app.buttons["day.\(other)"].tap()
        XCTAssertTrue(app.buttons["airing.庆余年"].firstMatch.waitForNonExistence(timeout: 10))
        sleep(5)
        snap("calendar another day")
        app.buttons["day.\(today)"].tap()
        app.buttons["airing.庆余年"].firstMatch.found(in: app).settled().tap()
        let play = app.buttons["detail.play"].firstMatch.appear(30)
        XCTAssertEqual(play.label, "播放第 1 集")
        sleep(3)
        snap("airing")
        app.swipeUp()
        any(app, "airing.ep.4").appear(10)
        sleep(1)
        snap("airing episodes")
        app.swipeDown()
        play.settled().tap()
        sleep(12)
        snap("airing plays")
        XCTAssertTrue(any(app, "player.picture").exists)
    }

    /// 我的 has today's; the toolbar's 在看 with somebody signed in.
    @MainActor func testMine() {
        let app = launch(["-fresh", "-lab", "Online", "-AppleLanguages", "(zh-Hans)", "-open", "myplayergo://settings/bangumi"])
        let field = app.secureTextFields.firstMatch.appear(30)
        field.settled().tap(); field.typeText("lab-token")
        app.buttons["watch.signIn"].firstMatch.tap()
        any(app, "watch.user").appear(15)
        app.terminate()
        let mine = launch(["-lab", "Online", "-AppleLanguages", "(zh-Hans)", "-open", "myplayergo://calendar"])
        mine.buttons["calendar.filter"].firstMatch.appear(40).settled().tap()
        mine.buttons["在看"].firstMatch.appear().tap()
        sleep(3)
        snap("calendar mine")
        XCTAssertTrue(mine.buttons["airing.庆余年"].firstMatch.exists)
        XCTAssertEqual(mine.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'airing.'")).count, 1)
        mine.navigationBars.buttons.firstMatch.tap()
        mine.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'airing.'")).firstMatch.found(in: mine)
        sleep(2)
        snap("mine with the calendar")
    }

    private func shows(_ app: XCUIApplication) -> XCUIElementQuery { app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'airing.'")) }

    /// The regions and one grid by time: for everybody, kept over a start; the
    /// last region can't be switched off.
    @MainActor func testRegionsAndByTime() {
        let start = ["-lab", "Online", "-AppleLanguages", "(zh-Hans)", "-open", "myplayergo://calendar"]
        let app = launch(["-fresh"] + start)
        shows(app).firstMatch.appear(40)
        app.buttons["airing.庆余年"].firstMatch.found(in: app, 40)
        XCTAssertTrue(app.staticTexts["时间未定"].exists)
        for _ in 0..<12 { app.swipeUp(velocity: .fast) }
        XCTAssertFalse(app.staticTexts["数据来自 Bangumi 和 bangumi-data"].exists)
        let menu = app.buttons["calendar.filter"].firstMatch, japan = app.buttons["日本"].firstMatch
        menu.settled().tap()
        japan.appear()
        snap("calendar menu")
        // The menu stays open for the next.
        japan.tap()
        for r in ["国产", "其他"] { app.buttons[r].firstMatch.appear().tap() }
        sleep(1)
        snap("calendar one region")
        XCTAssertFalse(app.buttons["欧美"].firstMatch.isEnabled)
        for r in ["国产", "其他"] { app.buttons[r].firstMatch.tap() }
        app.buttons["按时间"].firstMatch.tap()
        XCTAssertTrue(shows(app).matching(has("放送动画")).firstMatch.waitForNonExistence(timeout: 10))
        app.buttons["airing.庆余年"].firstMatch.appear()
        XCTAssertFalse(app.staticTexts["时间未定"].exists)
        sleep(1)
        snap("calendar without Japan")
        app.terminate()

        let again = launch(start)
        again.buttons["airing.庆余年"].firstMatch.appear(40)
        XCTAssertFalse(shows(again).matching(has("放送动画")).firstMatch.exists)
        again.buttons["calendar.filter"].firstMatch.settled().tap()
        again.buttons["日本"].firstMatch.appear().tap()
        again.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.9)).tap()
        shows(again).matching(has("放送动画")).firstMatch.appear()
        sleep(2)
        snap("calendar by time")
        XCTAssertFalse(again.staticTexts["今天已播"].exists || again.staticTexts["接下来"].exists || again.staticTexts["时间未定"].exists)
        again.swipeUp()
        sleep(1)
        snap("calendar by time further down")
        again.buttons["calendar.filter"].firstMatch.settled().tap()
        again.buttons["分组"].firstMatch.appear().tap()
        XCTAssertTrue(again.staticTexts["今天已播"].firstMatch.waitForExistence(timeout: 5) || again.staticTexts["接下来"].firstMatch.exists)
    }

    private func has(_ t: String) -> NSPredicate { NSPredicate(format: "label CONTAINS %@", t) }
}
