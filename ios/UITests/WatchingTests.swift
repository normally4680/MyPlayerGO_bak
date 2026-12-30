import XCTest

/// Trakt and Bangumi, against the lab's look-alikes
/// (`ios/testlab/lab.sh start online`).
final class WatchingTests: XCTestCase {
    override func setUp() { continueAfterFailure = false; ask("/control?reset=1&confirm=1") }

    @discardableResult private func ask(_ path: String) -> Data { (try? Data(contentsOf: URL(string: "http://127.0.0.1:18667" + path)!)) ?? Data() }
    private func told() -> [String] { (try? JSONDecoder().decode([String].self, from: ask("/told"))) ?? [] }
    @MainActor private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// A code confirmed on Trakt's page, a film that is told, the switch, out again.
    @MainActor func testTrakt() {
        ask("/control?confirm=0")
        let app = launch(["-fresh", "-lab", "Online,Feiniu", "-home", "-AppleLanguages", "(zh-Hans)", "-open", "myplayergo://settings/trakt"])
        app.buttons["watch.signIn"].appear(30).settled().tap()
        app.webViews.firstMatch.appear(20)
        sleep(2)
        snap("trakt page")
        ask("/control?confirm=1")
        XCTAssertTrue(app.webViews.firstMatch.waitForNonExistence(timeout: 20), "the page closes by itself")
        any(app, "watch.user").appear(10)
        sleep(2)
        snap("trakt signed in")
        app.terminate()
        _ = told()

        let film = launch(["-lab", "Online,Feiniu", "-home", "-AppleLanguages", "(zh-Hans)", "-show", "lab-feiniu/降临"])
        film.buttons["detail.play"].firstMatch.appear(40).settled().tap()
        sleep(12)
        let picture = any(film, "player.picture")
        for _ in 0..<4 where !film.buttons["player.close"].firstMatch.exists { picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap(); sleep(1) }
        film.buttons["player.close"].firstMatch.appear().tap()
        sleep(6)
        let all = told()
        print("PROOF trakt", all)
        XCTAssertTrue(all.contains { $0.contains("/scrobble/start") && $0.contains("tt2543164") }, "\(all)")
        XCTAssertTrue(all.contains { $0.contains("/scrobble/") && !$0.contains("start") }, "\(all)")
        film.terminate()

        let page = launch(["-lab", "Online,Feiniu", "-AppleLanguages", "(zh-Hans)", "-open", "myplayergo://settings/trakt"])
        page.switches["watch.servers"].firstMatch.appear(30).settled()
        page.switches["watch.servers"].firstMatch.switches.firstMatch.tap()
        sleep(1)
        snap("trakt without servers")
        page.buttons["watch.signOut"].firstMatch.tap()
        page.buttons["watch.signIn"].firstMatch.appear(10)
        sleep(2)
        XCTAssertTrue(told().contains("trakt revoke"))
    }

    /// A token for Bangumi: a wrong one says so.
    @MainActor func testBangumi() {
        let app = launch(["-fresh", "-lab", "Online", "-AppleLanguages", "(zh-Hans)", "-open", "myplayergo://settings/account"])
        app.buttons["account.bangumi"].firstMatch.found(in: app).settled()
        snap("account page")
        app.buttons["account.bangumi"].firstMatch.tap()
        let field = app.secureTextFields.firstMatch.appear(10)
        field.settled().tap(); field.typeText("nothing")
        snap("bangumi token")
        app.buttons["watch.signIn"].firstMatch.tap()
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS '令牌'")).firstMatch.appear(15)
        sleep(1)
        snap("bangumi refused")
        field.tap(); field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 10) + "lab-token")
        app.buttons["watch.signIn"].firstMatch.tap()
        any(app, "watch.user").appear(15)
        sleep(2)
        snap("bangumi signed in")
        app.navigationBars.buttons.firstMatch.tap()
        app.staticTexts["实验观众"].firstMatch.appear(10)
        snap("account page with both")
    }
}
