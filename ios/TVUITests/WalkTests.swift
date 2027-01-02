import XCTest

/// One evening with a new Apple TV, never started again: a server typed in, a
/// folder on the home page, a film, a song, a channel, the search, the settings.
/// The pictures are for looking at them one after another. Needs the lab.
final class WalkTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    override func record(_ issue: XCTIssue) {
        MainActor.assumeIsolated { snap("FAILED walk") }
        super.record(issue)
    }

    @MainActor private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @MainActor private func type(_ text: String, into e: XCUIElement, _ app: XCUIApplication, _ way: XCUIRemote.Button = .down) {
        focus(e, way)
        press(.select)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText(text)
        press(.menu)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
        usleep(500_000)
    }

    @MainActor private func tab(_ name: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) { choose(name, app, file: file, line: line) }

    private var step = 0
    @MainActor private func look(_ what: String) { step += 1; snap(String(format: "walk %02d ", step) + what) }

    @MainActor func testAnEvening() {
        let app = launch(["-fresh", "-guide", "-tab", "home"])
        XCTAssertTrue(app.buttons["guide.zh-CN"].waitForExistence(timeout: 30))
        sleep(2); look("welcome")
        press(.select)
        sleep(1); look("sources")
        focus(app.buttons["guide.addServer"], .right)
        press(.select)
        focus(app.buttons["kind.SMB"], .down)
        press(.select)
        type("127.0.0.1:18445", into: app.textFields["server.host"], app)
        type("test", into: app.textFields["server.user"], app)
        type("test123", into: app.secureTextFields["server.password"], app)
        look("server typed")
        focus(app.buttons["server.connect"], .down)
        press(.select)
        XCTAssertTrue(app.buttons["guide.next"].waitForExistence(timeout: 20))
        sleep(2); look("server added")
        press(.select)
        sleep(1); look("done")
        press(.select)
        sleep(4)
        XCTAssertTrue(isInSidebar(app)); look("home with nothing on it")

        // The server's folder goes to the home page.
        tab("媒体库", app)
        look("files")
        let server = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'server.srv-'")).firstMatch
        focus(server, .down)
        press(.select)
        let films = app.buttons["folder.电影"]
        focus(films, .down)
        sleep(2); look("on a folder")
        XCUIRemote.shared.press(.select, forDuration: 1.2)
        sleep(1); look("folder menu")
        press(.select) // 加入首页, the first of the system's menu
        sleep(1); look("added to the home page")
        tab("首页", app)
        sleep(20); look("home filled")
        press(.down)
        sleep(2); look("home first card")
        press(.down, 2)
        sleep(2); look("home further down")

        // A film from the folder, a part of it, and back.
        tab("媒体库", app)
        focus(server, .down)
        press(.select)
        for f in ["测试", "字幕"] { focus(app.buttons["folder." + f], .down, most: 30); press(.select) }
        let film = app.buttons["film.多音轨多字幕.mkv"]
        focus(film, .down)
        press(.select)
        XCTAssertTrue(film.waitForNonExistence(timeout: 10))
        sleep(3); look("page of the film")
        press(.select)
        XCTAssertTrue(any(app, "player.bar").waitForExistence(timeout: 20))
        sleep(2); look("film begins")
        sleep(8); look("film goes on")
        press(.right, 3)
        sleep(1); look("jumped")
        sleep(6)
        press(.menu)
        sleep(2)
        if any(app, "player.bar").exists { press(.menu) }
        sleep(3); look("back on its page")
        XCTAssertTrue(app.staticTexts["没有找到影片信息"].waitForExistence(timeout: 20) || !app.staticTexts["正在查找影片信息"].exists, "it says when nothing was found")
        press(.menu)
        XCTAssertTrue(film.waitForExistence(timeout: 10))
        sleep(1); look("back in the folder")
        XCTAssertTrue(holdsFocus(film), "back where it was")
        tab("首页", app)
        sleep(3); look("home goes on watching")

        // A song, and on with it through the app.
        tab("媒体库", app)
        focus(server, .down)
        press(.select)
        for f in ["音乐", "回环乐队", "127.0.0.1 (2024)"] { focus(app.buttons["folder." + f], .down, most: 30); press(.select) }
        focus(app.buttons["film.02 端口之歌.flac"], .down, most: 30)
        press(.select)
        XCTAssertTrue(app.staticTexts["player.title"].waitForExistence(timeout: 20))
        sleep(4); look("song")
        press(.menu)
        sleep(2); look("folder with the song going on")
        tab("我的", app)
        look("mine")
        press(.down)
        sleep(1); look("mine first card")
        XCTAssertFalse(holdsFocus(app.buttons["more.播放记录"]), "the first card, not the last")

        // Television.
        tab("IPTV", app)
        look("no channels yet")
        focus(app.buttons["添加播放列表"].firstMatch, .down)
        press(.select)
        XCTAssertTrue(app.textFields["live.address"].waitForExistence(timeout: 10))
        type("127.0.0.1:18800/playlist.m3u", into: app.textFields["live.address"], app)
        focus(app.buttons["live.save"], .down)
        press(.select)
        let first = app.buttons["channel.实验一台"]
        XCTAssertTrue(first.waitForExistence(timeout: 40))
        sleep(3); look("channels")
        focus(first, .down, most: 4)
        press(.select)
        XCTAssertTrue(any(app, "player.bar").waitForExistence(timeout: 20))
        sleep(6); look("channel plays")
        for _ in 0..<3 where !first.isHittable { press(.menu); sleep(2) }
        look("back on the wall")
        XCTAssertTrue(holdsFocus(first), "back on its card")

        // The search knows all of it.
        tab("搜索", app)
        look("search")
        app.typeText("shiyan")
        sleep(4); look("search channels")
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "bwbj")
        sleep(4); look("search a film")

        // Settings, another language and back.
        tab("设置", app)
        look("settings")
        focus(app.buttons["settings.language"], .down, most: 8)
        press(.select)
        press(.down)
        press(.select)
        sleep(2); look("settings traditional")
        press(.select)
        press(.up)
        press(.select)
        sleep(2); look("settings again")
        XCTAssertEqual(app.buttons["settings.playback"].label, "播放")
        XCTAssertTrue(holdsFocus(app.buttons["settings.language"]), "still on the row")
    }
}
