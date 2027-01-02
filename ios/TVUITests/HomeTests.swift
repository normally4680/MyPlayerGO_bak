import XCTest

/// The first pages with the remote. Needs the lab (ios/testlab/lab.sh start).
final class HomeTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func start(_ tab: String) -> XCUIApplication { launch(["-fresh", "-lab", "Jellyfin,SMB", "-home", "-tab", tab]) }
    private func any(_ app: XCUIApplication, _ prefix: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).firstMatch }

    /// From 播放 sideways, down to the rows, up again. (The films going by: MotionTests.)
    @MainActor func testSuggestionsAndRows() {
        let app = start("home")
        let play = app.buttons["hero.play"], page = app.buttons["hero.page"], dots = app.descendants(matching: .any)["hero.dots"]
        XCTAssertTrue(dots.waitForExistence(timeout: 40))
        sleep(3)
        XCTAssertTrue(holdsFocus(play), "播放 has the focus first")
        let at = play.frame.midY
        press(.right)
        XCTAssertTrue(holdsFocus(page))
        snap("home-hero")
        press(.down); sleep(2)
        XCTAssertFalse(holdsFocus(page))
        snap("home-rows")
        press(.up); sleep(2)
        XCTAssertTrue(holdsFocus(play) || holdsFocus(page), "up leads back to the suggestions")
        XCTAssertEqual(play.frame.midY, at, accuracy: 6, "the page is at its top again")
    }

    /// 我的: from the favourites to all of them, and back to the same card.
    @MainActor func testOwnThings() {
        let app = start("library")
        let more = app.buttons["more.收藏"]
        XCTAssertTrue(more.waitForExistence(timeout: 40))
        sleep(2)
        // 日历 may stand above the favourites.
        press(.down)
        let liked = app.staticTexts["收藏"].firstMatch, holder = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        for _ in 0..<3 where !(holder.exists && holder.frame.midY > liked.frame.minY) { press(.down) }
        for _ in 0..<20 where !holdsFocus(more) { press(.right) }
        XCTAssertTrue(holdsFocus(more))
        press(.select)
        XCTAssertTrue(app.staticTexts["收藏"].waitForExistence(timeout: 10))
        XCTAssertTrue(more.waitForNonExistence(timeout: 10))
        snap("favorites")
        press(.menu)
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertTrue(holdsFocus(more), "back where it was")
    }

    /// 媒体库: a server's own page and back to its card, then the folders
    /// under the servers. What a media server holds is on its own page only.
    @MainActor func testServersAndTheirLibraries() {
        let app = start("files")
        let server = app.buttons["server.lab-jellyfin"]
        XCTAssertTrue(server.waitForExistence(timeout: 40))
        sleep(4)
        XCTAssertTrue(holdsFocus(server))
        press(.select)
        XCTAssertTrue(app.buttons["hero.play"].waitForExistence(timeout: 20))
        sleep(2)
        snap("server-page")
        press(.menu)
        XCTAssertTrue(server.waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertTrue(holdsFocus(server), "back on its card")
        let folder = any(app, "folder.shelf.")
        for _ in 0..<8 where !folder.exists { press(.down); sleep(1) }
        XCTAssertTrue(folder.exists, "the folders of the home page")
        XCTAssertFalse(any(app, "library.").exists, "no libraries of a media server here")
        snap("library-rows")
    }
}
