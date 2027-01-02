import XCTest

final class SearchTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    override func record(_ issue: XCTIssue) {
        MainActor.assumeIsolated { snap("FAILED " + name.filter(\.isLetter)) }
        super.record(issue)
    }

    @MainActor private func start(_ more: String...) -> XCUIApplication {
        let app = launch(["-fresh", "-lab", "Jellyfin,SMB", "-home", "-tab", "search"] + more)
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 30))
        // The library is read and matched first.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'genre.'")).firstMatch.waitForExistence(timeout: 40))
        return app
    }

    @MainActor func testFindsByPinyinAndGoesOn() {
        let app = start()
        snap("keyboard")
        app.typeText("xjcy")
        let film = app.buttons["hit.星际穿越"].firstMatch
        XCTAssertTrue(film.waitForExistence(timeout: 15))
        sleep(3)
        snap("pinyin")
        for _ in 0..<5 where !holdsFocus(film) { press(.down) }
        XCTAssertTrue(holdsFocus(film), "down from the keyboard leads to the results")
        sleep(1)
        snap("on a result")
        press(.down)
        sleep(2)
        snap("second row")
        let has = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertLessThan(has.frame.maxY, 1080, "what has the focus is all to be seen")
    }

    /// Where to look, a page of TMDB, and what was looked for before.
    @MainActor func testScopesAndRecent() {
        let app = start()
        app.typeText("Dune")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hit.'")).firstMatch.waitForExistence(timeout: 20))
        press(.down)
        press(.right, 4)
        sleep(5)
        snap("only TMDB")
        press(.down)
        sleep(1)
        snap("only TMDB focused")
        press(.select)
        sleep(4)
        snap("a page of TMDB")
        press(.menu)
        sleep(2)
        snap("back from TMDB")
        // What led somewhere is offered again.
        press(.up, 2)
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5))
        XCTAssertTrue(app.buttons["recent.Dune"].waitForExistence(timeout: 10))
        sleep(2)
        snap("recent")
    }

    @MainActor func testChannels() {
        let app = launch(["-fresh", "-lab", "IPTV", "-tab", "search"])
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 30))
        sleep(6)
        app.typeText("shiyan") // 实验一台
        let hit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hit.'")).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 20))
        sleep(3)
        snap("channels")
        press(.down, 2)
        snap("on a channel")
        press(.select)
        XCTAssertTrue(app.searchFields.firstMatch.waitForNonExistence(timeout: 20) || app.descendants(matching: .any)["player.bar"].firstMatch.exists)
        sleep(5)
        snap("a channel plays")
    }

    @MainActor func testFilesAndNothing() {
        let app = start()
        app.typeText("Stranger")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hit.Stranger.Things'")).firstMatch.waitForExistence(timeout: 40))
        sleep(3)
        snap("files")
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "qqzzxxq")
        XCTAssertTrue(app.descendants(matching: .any)["search.none"].firstMatch.waitForExistence(timeout: 20))
        sleep(1)
        snap("nothing")
    }
}
