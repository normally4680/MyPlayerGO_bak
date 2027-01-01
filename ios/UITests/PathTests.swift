import XCTest

/// Up from a folder deep down, in one go: by the name in the bar. Needs the lab.
final class PathTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor func testByTheName() {
        let app = launch(["-fresh", "-lab", "SMB", "-AppleLanguages", "(zh-Hans)"])
        app.tab("媒体库").tap()
        app.staticTexts["Lab SMB"].firstMatch.appear(20).tap()
        app.staticTexts["音乐"].firstMatch.appear(20).tap()
        app.staticTexts["回环乐队"].firstMatch.appear(20).tap()
        let album = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '127.0.0.1'")).firstMatch.appear(20)
        album.tap()
        app.staticTexts["01 本机.flac"].firstMatch.appear(20)
        let bar = app.navigationBars.firstMatch
        bar.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH '127.0.0.1'")).firstMatch.appear().tap()
        let up = app.buttons["音乐"].firstMatch.appear()
        snap("folders above")
        up.tap()
        app.staticTexts["回环乐队"].firstMatch.appear(10)
        XCTAssertTrue(app.navigationBars["音乐"].waitForExistence(timeout: 5))
        snap("two up")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Lab SMB"].waitForExistence(timeout: 5), "back goes on from there")
    }
}
