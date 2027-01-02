import XCTest

/// 显示刮削后的片名 off: files show their whole name on every page.
@MainActor
final class ShownTitleTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    private func any(_ app: XCUIApplication, _ t: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", t)).firstMatch }

    func testFilesByTheirNames() {
        let film = "Arrival.2016.1080p.WEB-DL.H264.DDP5.1.mp4", episode = "Breaking.Bad.S01E02.Cat's.in.the.Bag.1080p.BluRay.x264.DD5.1.mkv"
        let start = ["-lab", "SMB", "-home", "-AppleLanguages", "(zh-Hans)"]
        let set = launch(["-fresh"] + start + ["-open", "myplayergo://settings/library"])
        let toggle = set.switches["显示刮削后的片名"].firstMatch.found(in: set, 40).settled()
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        sleep(2)
        XCTAssertEqual(toggle.value as? String, "0")
        set.terminate()

        let page = launch(start + ["-show", "files:Arrival"])
        let play = page.buttons["detail.play"].firstMatch.appear(60)
        sleep(4)
        snap("names film")
        XCTAssertTrue(any(page, film).exists)
        play.settled().tap()
        let title = page.descendants(matching: .any)["player.title"].firstMatch, picture = page.descendants(matching: .any)["player.picture"].firstMatch.appear(25)
        sleep(22)
        for _ in 0..<4 where !title.exists { picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.24)).tap(); _ = title.waitForExistence(timeout: 2) }
        XCTAssertEqual(title.label, film)
        snap("names player")
        page.buttons["player.close"].firstMatch.tap()
        sleep(3)
        page.terminate()

        let show = launch(start + ["-show", "files:Breaking Bad"])
        show.buttons["detail.play"].firstMatch.appear(60)
        sleep(6) // the matches come and may put the episodes in another order
        for _ in 0..<4 where !any(show, episode).exists { show.swipeUp(velocity: .slow) }
        any(show, episode).appear(20)
        sleep(1)
        snap("names episodes")
        show.terminate()

        let past = launch(start + ["-show", "history"])
        any(past, film).appear(40)
        sleep(2)
        snap("names history")
        past.terminate()

        let home = launch(start)
        home.staticTexts["继续观看"].firstMatch.appear(60)
        any(home, film).appear(20)
        sleep(3)
        snap("names home")
        home.swipeUp()
        sleep(2)
        snap("names posters")
        home.buttons["搜索"].firstMatch.tap()
        let field = home.searchFields.firstMatch.appear()
        field.tap(); field.typeText("Arrival")
        any(home, film).appear(20)
        sleep(1)
        snap("names search")
    }
}
