import XCTest

/// The pages about one work. Needs the lab (ios/testlab/lab.sh start).
final class DetailTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    override func record(_ issue: XCTIssue) {
        MainActor.assumeIsolated { snap("FAILED " + name.filter(\.isLetter)) }
        super.record(issue)
    }

    @MainActor private func show(_ what: String, on servers: String = "Jellyfin,SMB") -> XCUIApplication {
        let app = launch(["-fresh", "-lab", servers, "-home", "-tab", "home", "-show", what])
        XCTAssertTrue(app.buttons["detail.play"].waitForExistence(timeout: 60), "the page of \(what)")
        sleep(5)
        closeSidebar(app)
        XCTAssertTrue(holdsFocus(app.buttons["detail.play"]), "播放 has the focus at first")
        return app
    }
    @MainActor private func episode(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.buttons["episode.\(id)"].firstMatch }

    /// From the last row back to the poster on the wall, with all of it.
    @MainActor func testDownAndBackUp() {
        let app = show("lab-jellyfin/银翼杀手2049")
        let at = app.buttons["detail.play"].frame
        snap("film")
        press(.down, 6)
        sleep(1)
        snap("film-foot")
        XCTAssertTrue(holdsFocus(app.buttons["detail.mediainfo"]))
        press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["detail.reader"].firstMatch.waitForExistence(timeout: 5))
        press(.down)
        press(.menu)
        for _ in 0..<8 where !holdsFocus(app.buttons["detail.play"]) { press(.up) }
        sleep(1)
        XCTAssertEqual(app.buttons["detail.play"].frame.midY, at.midY, accuracy: 4, "the first screen is whole again")
    }

    @MainActor func testSeasonsAndEpisodes() {
        let app = show("lab-jellyfin/绝命毒师")
        press(.down)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'episode.' AND hasFocus == true")).firstMatch.exists, "down leads to the episode to go on with")
        press(.up)
        XCTAssertTrue(holdsFocus(app.buttons["season.第 1 季"]), "the seasons are one step up")
        press(.right)
        XCTAssertTrue(episode(app, "S02E01").waitForExistence(timeout: 10), "the season follows the focus")
        press(.down)
        XCTAssertTrue(holdsFocus(episode(app, "S02E01")))
        press(.right)
        press(.select)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '第 2 季第 2 集'")).firstMatch.waitForExistence(timeout: 10), "the episode's own page")
        sleep(2)
        snap("episode")
        press(.menu)
        sleep(2)
        XCTAssertTrue(holdsFocus(episode(app, "S02E02")), "back where it was")
    }

    /// A special by its name (S00E01): the last tab, not what one begins with, its page
    /// says what it is, and it hasn't the first episode's name. Needs TMDB.
    @MainActor func testSpecials() {
        let app = show("files:Breaking Bad", on: "SMB"), play = app.buttons["detail.play"]
        for _ in 0..<60 where !play.label.contains("S0") { sleep(1) }
        XCTAssertTrue(play.label.contains("S01E01"), play.label)
        sleep(6) // the other matches
        press(.down)
        press(.up)
        let special = app.buttons["season.特别篇"], second = app.buttons["season.第 2 季"]
        focus(special, .right, most: 4)
        XCTAssertGreaterThan(special.frame.minX, second.frame.minX, "the specials stand last")
        sleep(2)
        snap("specials")
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'episode.'"))
        XCTAssertEqual(card.count, 1)
        XCTAssertFalse(["试播", "向导"].contains { card.firstMatch.label.contains($0) }, card.firstMatch.label)
        press(.down)
        XCTAssertTrue(holdsFocus(card.firstMatch))
        press(.select)
        XCTAssertTrue(app.staticTexts["特别篇第 1 集"].firstMatch.waitForExistence(timeout: 15))
        sleep(1)
        snap("special page")
    }

    /// In the middle of a long series: its season and episode are what one comes to.
    @MainActor func testTwentySeasons() {
        let app = show("demo:seasons")
        snap("seasons")
        press(.down)
        XCTAssertTrue(holdsFocus(episode(app, "S13E09")))
        press(.up)
        XCTAssertTrue(holdsFocus(app.buttons["season.第 13 季"]))
        press(.up)
        XCTAssertTrue(holdsFocus(app.buttons["detail.play"]))
    }

    @MainActor func testALongStoryOpens() {
        let app = show("demo:long")
        snap("long")
        press(.up)
        XCTAssertTrue(holdsFocus(app.buttons["detail.story"]))
        press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["detail.reader"].firstMatch.waitForExistence(timeout: 5))
        press(.menu)
        sleep(1)
        XCTAssertTrue(holdsFocus(app.buttons["detail.story"]))
    }

    /// 返回 never leaves the app from a person's page: not before anything is
    /// there, not with nothing on it.
    @MainActor func testPeopleLeadBack() {
        var app = show("lab-jellyfin/银翼杀手2049")
        press(.down)
        press(.select)
        usleep(200_000)
        press(.menu)
        sleep(2)
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertTrue(app.buttons["detail.play"].exists)
        press(.select)
        XCTAssertTrue(app.buttons["detail.story"].waitForExistence(timeout: 20))
        sleep(2)
        snap("person")
        press(.select) // the first of the works
        XCTAssertTrue(app.buttons["detail.play"].waitForExistence(timeout: 10))
        app.terminate()
        app = launch(["-fresh", "-lab", "Jellyfin", "-tab", "home", "-show", "person:没有人认识的人"])
        XCTAssertTrue(app.descendants(matching: .any)["person.empty"].firstMatch.waitForExistence(timeout: 30))
        snap("nobody")
        press(.menu)
        sleep(2)
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// Takes a match away, looks for another by hand, uses it. The sources are on the net.
    @MainActor func testMatchesAgain() {
        let app = show("files:沙丘")
        focus(app.buttons["detail.more"], .right)
        press(.select)
        sleep(1)
        focus(app.descendants(matching: .any)["移除匹配"].firstMatch, .down)
        press(.select)
        XCTAssertTrue(app.staticTexts["还没有匹配"].waitForExistence(timeout: 10))
        press(.select)
        sleep(1)
        focus(app.descendants(matching: .any)["修正匹配"].firstMatch, .down)
        press(.select)
        XCTAssertTrue(app.buttons["match.candidate"].firstMatch.waitForExistence(timeout: 40))
        snap("match")
        press(.right)
        press(.select)
        XCTAssertTrue(app.buttons["match.use"].waitForExistence(timeout: 10))
        sleep(1)
        press(.select)
        XCTAssertTrue(app.buttons["detail.more"].waitForExistence(timeout: 30), "back on the film's page")
        XCTAssertTrue(app.staticTexts["还没有匹配"].waitForNonExistence(timeout: 10))
    }

    /// What is looked for and where is chosen in menus over the page.
    @MainActor func testChoosesWhereToLook() {
        let app = show("files:沙丘")
        focus(app.buttons["detail.more"], .right)
        press(.select)
        sleep(1)
        focus(app.descendants(matching: .any)["修正匹配"].firstMatch, .down)
        press(.select)
        XCTAssertTrue(app.buttons["match.candidate"].firstMatch.waitForExistence(timeout: 40))
        for (row, choice) in [("match.source", "Bangumi"), ("match.kind", "剧集")] {
            let e = app.descendants(matching: .any)[row].firstMatch
            focus(e, .down)
            press(.select)
            sleep(1)
            snap("choice of \(row)")
            press(.down, 2)
            press(.select)
            sleep(2)
            XCTAssertEqual(e.value as? String, choice)
            XCTAssertTrue(app.textFields["match.query"].exists, "still the same page")
            for _ in 0..<4 where !holdsFocus(app.textFields["match.query"].firstMatch) { press(.up) }
        }
        snap("chosen")
        focus(app.buttons["match.custom"], .down)
        press(.select)
        XCTAssertTrue(app.textFields["custom.title"].waitForExistence(timeout: 10))
        focus(app.descendants(matching: .any)["custom.kind"].firstMatch, .down)
        press(.select)
        sleep(1)
        snap("choice of custom.kind")
        press(.down)
        press(.select)
        sleep(1)
        XCTAssertEqual(app.descendants(matching: .any)["custom.kind"].firstMatch.value as? String, "剧集")
        snap("custom")
    }

    @MainActor func testPlaysAndComesBack() {
        let app = show("lab-plex/降临", on: "Plex")
        snap("plex")
        press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["player.bar"].waitForExistence(timeout: 30))
        sleep(4)
        for _ in 0..<3 where app.descendants(matching: .any)["player.bar"].exists { press(.menu); sleep(1) }
        XCTAssertTrue(holdsFocus(app.buttons["detail.play"]))
    }
}
