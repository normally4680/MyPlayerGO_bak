import XCTest

/// 日历 on the television, against the lab's look-alikes of Bangumi and
/// 飞牛影视 (`ios/testlab/lab.sh start online`).
final class CalendarTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        for p in ["18666/control?reset=1", "18667/control?reset=1&confirm=1"] { _ = try? Data(contentsOf: URL(string: "http://127.0.0.1:" + p)!) }
    }
    override func record(_ issue: XCTIssue) {
        MainActor.assumeIsolated { snap("FAILED " + name.filter(\.isLetter)) }
        super.record(issue)
    }

    @MainActor func testTheWeekAndAShow() {
        let app = launch(["-fresh", "-lab", "Online,Feiniu", "-home", "-show", "calendar"])
        let today = (Calendar(identifier: .gregorian).component(.weekday, from: .now) + 5) % 7 + 1
        let own = app.buttons["airing.庆余年"].firstMatch
        let any = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'airing.'")).firstMatch
        XCTAssertTrue(any.waitForExistence(timeout: 60))
        sleep(4)
        XCTAssertTrue(holdsFocus(app.buttons["day.\(today)"]), "today has the focus")
        snap("calendar today")
        let was = any.identifier
        press(today == 7 ? .left : .right)
        sleep(4)
        XCTAssertNotEqual(any.identifier, was, "another day's")
        snap("calendar another day")
        press(today == 7 ? .right : .left)
        sleep(3)
        XCTAssertEqual(any.identifier, was)
        for _ in 0..<8 where !holdsFocus(own) {
            press(.down)
            for _ in 0..<6 where !holdsFocus(own) { press(.right) }
            // To the first of the row, no further: there the sidebar opens.
            let has = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            for _ in 0..<6 where !holdsFocus(own) && has.exists && has.frame.minX > 200 { press(.left) }
        }
        XCTAssertTrue(holdsFocus(own))
        press(.select)
        let play = app.buttons["detail.play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 30))
        sleep(3)
        snap("airing")
        XCTAssertTrue(holdsFocus(play))
        press(.down)
        sleep(2)
        snap("airing episodes")
        press(.up)
        sleep(1)
        focus(play, .left)
        press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["player.bar"].firstMatch.waitForExistence(timeout: 20))
        sleep(6)
        snap("airing plays")
    }

    /// It has its own place in the sidebar.
    @MainActor func testFromTheSidebar() {
        let app = launch(["-fresh", "-lab", "Online", "-tab", "library"])
        choose("日历", app)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'airing.'")).firstMatch.waitForExistence(timeout: 60))
        sleep(4)
        snap("calendar from the sidebar")
    }

    /// Where shows are from, and a day in one grid by time; kept over a start.
    @MainActor func testRegionsAndByTime() {
        let app = launch(["-fresh", "-lab", "Online", "-show", "calendar"])
        let shows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'airing.放送动画'"))
        XCTAssertTrue(shows.firstMatch.waitForExistence(timeout: 60))
        sleep(3)
        XCTAssertTrue(app.staticTexts["接下来"].exists || app.staticTexts["今天已播"].exists)
        let menu = app.buttons["calendar.filter"]
        press(.up)
        for _ in 0..<8 where !holdsFocus(menu) { press(.right) }
        XCTAssertTrue(holdsFocus(menu))
        press(.select); sleep(1)
        snap("calendar menu")
        let japan = app.descendants(matching: .any)["日本"].firstMatch
        for _ in 0..<8 where !holdsFocus(japan) { press(.up) }
        for _ in 0..<8 where !holdsFocus(japan) { press(.down) }
        XCTAssertTrue(holdsFocus(japan))
        press(.select); sleep(2)
        XCTAssertTrue(shows.firstMatch.waitForNonExistence(timeout: 10), "none from Japan")
        snap("calendar without Japan")
        app.terminate()

        let again = launch(["-lab", "Online", "-show", "calendar"])
        XCTAssertTrue(again.buttons["calendar.filter"].waitForExistence(timeout: 40))
        sleep(4)
        let there = again.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'airing.放送动画'"))
        XCTAssertFalse(there.firstMatch.exists, "kept")
        func choose(_ name: String) {
            for _ in 0..<4 where !holdsFocus(again.buttons["calendar.filter"]) { press(.up) }
            for _ in 0..<8 where !holdsFocus(again.buttons["calendar.filter"]) { press(.right) }
            press(.select); sleep(1)
            let row = again.descendants(matching: .any)[name].firstMatch
            for _ in 0..<8 where !holdsFocus(row) { press(.up) }
            for _ in 0..<8 where !holdsFocus(row) { press(.down) }
            XCTAssertTrue(holdsFocus(row), name)
            press(.select); sleep(2)
            if again.descendants(matching: .any)["日本"].firstMatch.exists { press(.menu); sleep(1) }
        }
        choose("日本")
        choose("按时间")
        XCTAssertTrue(there.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(again.staticTexts["接下来"].exists || again.staticTexts["今天已播"].exists, "one grid")
        snap("calendar by time")
    }
}
