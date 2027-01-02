import XCTest

/// 直播 with the remote. Needs the lab.
final class LiveTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    /// What was on the screen when something went wrong.
    override func record(_ issue: XCTIssue) {
        MainActor.assumeIsolated { snap("FAILED " + name.filter(\.isLetter)) }
        super.record(issue)
    }
    @MainActor private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @MainActor func testWallAndGuide() {
        let app = launch(["-fresh", "-lab", "SMB,IPTV", "-tab", "live"])
        let first = app.buttons["channel.实验一台"]
        XCTAssertTrue(first.waitForExistence(timeout: 40))
        let chip = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'group.' AND hasFocus == true")).firstMatch
        for _ in 0..<3 where !chip.exists { press(.up) }
        XCTAssertTrue(chip.exists)
        snap("chips")
        press(.right, 3)
        press(.select)
        sleep(1)
        snap("group")
        // Not further than the first: there the sidebar opens.
        press(.left, 3)
        press(.select)
        focus(first, .down, most: 2)
        focus(app.buttons["channel.实验二台"], .right, most: 1)
        snap("wall-focus")
        XCUIRemote.shared.press(.select, forDuration: 1.2)
        sleep(1)
        snap("menu")
        press(.down)
        press(.select)
        sleep(1)
        snap("favourite")
        press(.up)
        focus(app.buttons["live.guide"], .right, most: 14)
        press(.select)
        sleep(2)
        snap("guide")
        press(.down)
        sleep(1)
        snap("guide-first")
        press(.down, 2)
        press(.right, 2)
        sleep(1)
        snap("guide-right")
        press(.down, 5)
        sleep(1)
        snap("guide-end")
        press(.right, 6)
        sleep(1)
        snap("guide-far")
        press(.up, 3)
        sleep(1)
        snap("guide-up")
        press(.select)
        sleep(1)
        snap("programme")
        press(.menu)
        sleep(1)
        snap("guide-back")
        XCUIRemote.shared.press(.select, forDuration: 1.2)
        sleep(1)
        snap("guide-menu")
    }

    @MainActor private func type(_ text: String, into e: XCUIElement, _ app: XCUIApplication, _ way: XCUIRemote.Button = .down) {
        focus(e, way)
        press(.select)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText(text)
        press(.menu)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
    }

    /// Without a source the tab says so and leads to one.
    @MainActor func testNoSource() {
        let app = launch(["-fresh", "-tab", "live"])
        let add = app.buttons["添加播放列表"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 30))
        sleep(1)
        snap("empty-tab")
        press(.down)
        XCTAssertTrue(holdsFocus(add))
        press(.select)
        type("127.0.0.1:18800/playlist.m3u", into: app.textFields["live.address"], app)
        focus(app.buttons["live.save"], .down)
        press(.select)
        XCTAssertTrue(app.buttons["channel.实验一台"].waitForExistence(timeout: 20))
        sleep(1)
        snap("first-source")
    }

    /// The first playlist from the settings, a wrong address first; then its
    /// channels, one channel's page, the search, and the playlist goes again.
    @MainActor func testAPlaylistComesAndGoes() {
        let app = launch(["-fresh", "-tab", "settings"])
        focus(app.buttons["settings.live"], .down, most: 24)
        press(.select)
        focus(app.buttons["live.sources.add"], .down)
        snap("no-source")
        press(.select)
        sleep(1)
        snap("editor")
        type("127.0.0.1:18800/nothing.m3u", into: app.textFields["live.address"], app)
        focus(app.buttons["live.save"], .down)
        press(.select)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'live.save' AND label CONTAINS '地址'")).firstMatch.waitForExistence(timeout: 20))
        sleep(1)
        snap("wrong")
        focus(app.textFields["live.address"], .up)
        press(.select)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40) + "127.0.0.1:18800/playlist.m3u")
        press(.menu)
        focus(app.buttons["live.save"], .down)
        press(.select)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'source.'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        sleep(2)
        snap("added")
        press(.up, 4)
        focus(row, .down)
        press(.select)
        sleep(1)
        snap("edit")
        press(.menu)
        sleep(1)
        choose("IPTV", app)
        focus(app.buttons["channel.实验一台"], .down)
        XCUIRemote.shared.press(.select, forDuration: 1.2)
        press(.down, 2)
        press(.select)
        XCTAssertTrue(app.buttons["channel.play"].waitForExistence(timeout: 10))
        sleep(1)
        snap("channel")
        press(.down, 4)
        sleep(1)
        snap("channel-down")
        press(.menu)
        sleep(1)
        press(.up)
        focus(app.buttons["live.search"], .right, most: 16)
        press(.select)
        sleep(2)
        snap("search")
        app.typeText("shiyan")
        sleep(2)
        snap("search-found")
        choose("设置", app)
        focus(app.buttons["settings.live"], .down, most: 24)
        press(.select)
        focus(row, .down)
        press(.select)
        focus(app.buttons["live.delete"], .down)
        press(.select)
        sleep(1)
        snap("delete")
        press(.right)
        press(.select)
        XCTAssertTrue(row.waitForNonExistence(timeout: 10))
        sleep(1)
        snap("gone")
    }

    /// A channel plays, and 返回 leads back to its card; it is among the last ones then.
    @MainActor func testPlaysAChannel() {
        let app = launch(["-fresh", "-lab", "IPTV", "-tab", "live"])
        let first = app.buttons["channel.实验一台"], second = app.buttons["channel.实验二台"]
        XCTAssertTrue(first.waitForExistence(timeout: 40))
        focus(first, .down, most: 3)
        focus(second, .right, most: 1)
        press(.select)
        XCTAssertTrue(any(app, "player.bar").waitForExistence(timeout: 20))
        sleep(6)
        snap("plays")
        for _ in 0..<3 where !second.isHittable { press(.menu); sleep(2) }
        snap("back-from-channel")
        XCTAssertTrue(holdsFocus(second), "back on its card")
        press(.up)
        focus(app.buttons["group.最近观看"], .right, most: 4)
        press(.select)
        sleep(2)
        snap("recent")
        XCTAssertTrue(second.exists)
        XCTAssertFalse(first.exists)
    }

    /// The channel is changed in the player: 返回 leads to the one it was left at,
    /// on the wall and in the guide.
    @MainActor func testComesBackToTheChannelLeft() {
        let app = launch(["-fresh", "-lab", "IPTV", "-tab", "live"])
        let first = app.buttons["channel.实验一台"], second = app.buttons["channel.实验二台"]
        func leave() { for _ in 0..<4 where any(app, "player.bar").exists { press(.menu); sleep(2) } }
        XCTAssertTrue(first.waitForExistence(timeout: 40))
        focus(first, .down, most: 3)
        press(.select)
        XCTAssertTrue(any(app, "player.bar").waitForExistence(timeout: 20))
        sleep(7) // the bar goes by itself
        press(.up)
        sleep(5)
        snap("changed")
        leave()
        snap("wall-after-change")
        XCTAssertTrue(holdsFocus(second), "on the card of the one it was left at")

        press(.up)
        focus(app.buttons["live.guide"], .right, most: 14)
        press(.select)
        sleep(2)
        let one = any(app, "guide.now.实验一台"), two = any(app, "guide.now.实验二台")
        focus(one, .down, most: 3)
        press(.select)
        XCTAssertTrue(any(app, "player.bar").waitForExistence(timeout: 20))
        sleep(7)
        press(.up)
        sleep(5)
        leave()
        snap("guide-after-change")
        XCTAssertTrue(holdsFocus(two), "on the row of the one it was left at")
        press(.up)
        XCTAssertTrue(holdsFocus(one), "and on from there")
    }
}
