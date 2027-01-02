import XCTest

/// Walks through what moves, for a recording beside it (`simctl io recordVideo`).
final class MotionTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// The suggestions go by, a card grows into its page and goes back into its place.
    @MainActor func testCardsAndSuggestions() {
        let app = launch(["-fresh", "-lab", "Jellyfin,SMB", "-home", "-played", "-tab", "home"])
        let play = app.buttons["hero.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 40))
        sleep(4)
        press(.right, 2)
        XCTAssertTrue(holdsFocus(app.buttons["hero.next"]))
        let dots = app.descendants(matching: .any)["hero.dots"], was = dots.label
        press(.select); sleep(2)
        XCTAssertNotEqual(dots.label, was)
        // On to the right the line of dots has the focus, and goes both ways.
        press(.right); sleep(1); snap("motion dots")
        let second = dots.label
        press(.right); sleep(2)
        XCTAssertNotEqual(dots.label, second, "right goes on")
        press(.left); sleep(2)
        XCTAssertEqual(dots.label, second, "left goes back")
        press(.down, 4); sleep(2)
        let card = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(card.exists)
        let name = card.label
        press(.right); sleep(1)
        press(.select); sleep(3)
        XCTAssertTrue(app.buttons["detail.play"].waitForExistence(timeout: 10))
        snap("motion page")
        XCTAssertTrue(holdsFocus(app.buttons["detail.play"]), "播放 has the focus, not the story")
        press(.menu); sleep(3)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists, "back on a card beside \(name)")
        snap("motion back")
    }

    /// A panel springs out of its button and goes back into it; the settings.
    @MainActor func testPanelsAndSettings() {
        let app = launch(["-fresh", "-lab", "SMB", "-play", "lab-smb:/测试/字幕/多音轨多字幕.mkv", "-at", "20"])
        XCTAssertTrue(app.descendants(matching: .any)["player.bar"].firstMatch.waitForExistence(timeout: 40))
        sleep(3)
        press(.select); sleep(1); snap("m controls")
        press(.up); sleep(1); snap("m buttons")
        press(.select); sleep(2); snap("m subtitles")
        press(.menu); sleep(2)
        press(.right); press(.select); sleep(2); snap("m sound")
        press(.menu); sleep(1)
        press(.right, 4); press(.select); sleep(2); snap("m more")
        let info = app.descendants(matching: .any)["player.more.information"].firstMatch
        for _ in 0..<8 where !holdsFocus(info) { press(.down) }
        press(.select); sleep(2); snap("m information")
        press(.menu); sleep(2); snap("m more again")
        press(.select); sleep(2)
        press(.menu); sleep(1)
        press(.menu); sleep(1)
        press(.down); press(.down); sleep(2); snap("m chapters")
        app.terminate()
        let set = launch(["-lab", "SMB,Jellyfin", "-home", "-tab", "settings"])
        sleep(2); snap("m settings")
        press(.down, 3); press(.select); sleep(2); snap("m playback top"); press(.down, 2); sleep(1); snap("m playback")
        set.terminate()
    }
}
