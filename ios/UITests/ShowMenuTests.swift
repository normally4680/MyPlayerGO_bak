import XCTest

/// The menu of a show's card in the library.
final class ShowMenuTests: XCTestCase {
    @MainActor func testMatchesAShowAgain() {
        continueAfterFailure = false
        let app = launch(["-fresh", "-lab", "SMB", "-home", "-AppleLanguages", "(zh-Hans)"])
        let show = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '绝命毒师' OR label CONTAINS 'Breaking Bad'")).firstMatch
        for _ in 0..<8 where !(show.waitForExistence(timeout: 6) && show.isHittable) { app.swipeUp(velocity: 600) }
        show.settled().press(forDuration: 1.2)
        let again = app.buttons["重新刮削"].firstMatch.appear()
        snap("show menu")
        again.tap()
        // It stays for two seconds, and waitForExistence begins to look after one.
        let said = app.staticTexts["正在重新刮削"].firstMatch, end = Date.now.addingTimeInterval(8)
        var isSaid = said.exists
        while !isSaid, Date.now < end { usleep(100_000); isSaid = said.exists }
        XCTAssertTrue(isSaid, "it doesn't say that it matches again")
        snap("show matched again")
    }

    /// S00E01 is a special by itself, with its own name and picture. Needs TMDB.
    @MainActor func testASpecialByItsName() {
        continueAfterFailure = false
        let app = launch(["-fresh", "-lab", "SMB", "-home", "-AppleLanguages", "(zh-Hans)", "-show", "files:Breaking Bad"])
        let play = app.buttons["detail.play"].firstMatch.appear(60)
        for _ in 0..<60 where !play.label.contains("S0") { sleep(1) }
        XCTAssertTrue(play.label.contains("S01E01"), play.label)
        sleep(4)
        let tab = app.buttons["season.0"].firstMatch.found(in: app).settled()
        XCTAssertTrue(app.buttons["season.1"].firstMatch.label.contains("3"), "the special isn't counted there")
        tab.tap()
        sleep(3)
        snap("special by name")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '向导'")).firstMatch.exists, "it has the first episode's name")
    }

    /// A file put into season 0 by hand: its page, the show's page and what
    /// comes next take it for a special.
    @MainActor func testASpecial() {
        continueAfterFailure = false
        let start = ["-lab", "SMB", "-home", "-AppleLanguages", "(zh-Hans)"]
        let app = launch(["-fresh"] + start + ["-show", "files:Breaking Bad"])
        let play = app.buttons["detail.play"].firstMatch.appear(60)
        sleep(6) // the matches
        app.terminate()

        let folder = launch(start + ["-open", "myplayergo://server/lab-smb"])
        let file = folder.cells["row.Breaking.Bad.S00E01.Good.Cop.Bad.Cop.720p.mkv"]
        for (here, next) in [("剧集", "Breaking Bad"), ("Breaking Bad", "Specials")] {
            folder.cells.containing(NSPredicate(format: "label CONTAINS %@", here)).firstMatch.found(in: folder).tap(until: folder.cells.containing(NSPredicate(format: "label CONTAINS %@", next)).firstMatch)
        }
        folder.cells.containing(NSPredicate(format: "label CONTAINS 'Specials'")).firstMatch.tap(until: file)
        file.tap(until: folder.buttons["detail.play"].firstMatch)
        folder.buttons["detail.more"].firstMatch.settled().tap()
        folder.buttons["自定义信息"].firstMatch.appear().tap()
        let season = folder.textFields.matching(NSPredicate(format: "label CONTAINS '第几季'")).firstMatch.found(in: folder).settled()
        season.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).doubleTap() // its frame is the whole row
        sleep(1)
        season.typeText("0")
        XCTAssertEqual(season.value as? String, "0")
        snap("special form")
        folder.buttons["custom.save"].firstMatch.tap()
        folder.staticTexts["特别篇第 1 集"].firstMatch.appear(15)
        sleep(1)
        snap("special page")
        folder.terminate()

        let show = launch(start + ["-show", "files:Breaking Bad"])
        play.appear(60)
        for _ in 0..<60 where !play.label.contains("S0") { sleep(1) } // its match comes from the net
        XCTAssertTrue(play.label.contains("S01E01"), play.label)
        let tab = show.buttons["season.0"].firstMatch.found(in: show).settled()
        XCTAssertGreaterThan(tab.frame.minX, show.buttons["season.2"].firstMatch.frame.minX, "the specials stand last")
        tab.tap()
        sleep(2)
        snap("special tab")
    }
}
