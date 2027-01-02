import XCTest

/// Up from a folder deep down, in one go. Needs the lab.
final class PathTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    override func record(_ issue: XCTIssue) {
        MainActor.assumeIsolated { snap("FAILED " + name.filter(\.isLetter)) }
        super.record(issue)
    }

    @MainActor private func deep() -> XCUIApplication {
        let app = launch(["-fresh", "-lab", "SMB"])
        focus(app.buttons["server.lab-smb"], .down); press(.select)
        for f in ["音乐", "回环乐队"] { focus(app.buttons["folder." + f], .down, most: 20); press(.select) }
        let album = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'folder.127'")).firstMatch
        focus(album, .down, most: 20); press(.select)
        XCTAssertTrue(app.buttons["trail.回环乐队"].waitForExistence(timeout: 15))
        sleep(2)
        return app
    }

    /// By the path over the title: the folder is as it was left, and 返回 goes on from there.
    @MainActor func testByThePath() {
        let app = deep()
        snap("path")
        press(.up)
        sleep(1)
        snap("up")
        let first = app.buttons["trail.Lab SMB"]
        XCTAssertTrue(holdsFocus(app.buttons["trail.回环乐队"]), "up from the list is the path, the nearest folder")
        focus(app.buttons["folder.more"], .right, most: 6)
        focus(first, .left, most: 8)
        snap("path focused")
        press(.select)
        let music = app.buttons["folder.音乐"]
        XCTAssertTrue(music.waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertTrue(holdsFocus(music), "the folder one had gone into")
        press(.menu)
        XCTAssertTrue(app.buttons["server.lab-smb"].waitForExistence(timeout: 10), "nothing is left in between")
    }

    /// From the middle of a list, behind a long press.
    @MainActor func testBehindALongPress() {
        let app = deep()
        XCUIRemote.shared.press(.select, forDuration: 1.2)
        let back = app.descendants(matching: .any)["返回到"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        for _ in 0..<12 where !holdsFocus(back) { press(.down) }
        press(.select); sleep(1)
        snap("back to")
        press(.down) // 音乐, below 回环乐队; the path behind the menu has one of that name too
        press(.select)
        XCTAssertTrue(app.buttons["folder.回环乐队"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["trail.Lab SMB"].exists)
    }
}
