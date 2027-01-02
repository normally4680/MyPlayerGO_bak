import XCTest

/// Trakt and Bangumi on the television, against the lab's look-alikes
/// (`ios/testlab/lab.sh start online`).
final class WatchingTests: XCTestCase {
    override func setUp() { continueAfterFailure = false; ask("/control?reset=1&confirm=1") }
    override func record(_ issue: XCTIssue) {
        MainActor.assumeIsolated { snap("FAILED " + name.filter(\.isLetter)) }
        super.record(issue)
    }

    @discardableResult private func ask(_ path: String) -> Data { (try? Data(contentsOf: URL(string: "http://127.0.0.1:18667" + path)!)) ?? Data() }
    private func told() -> [String] { (try? JSONDecoder().decode([String].self, from: ask("/told"))) ?? [] }
    @MainActor private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @MainActor private func type(_ text: String, into e: XCUIElement, _ app: XCUIApplication) {
        focus(e, .down)
        press(.select)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText(text)
        press(.menu)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
        usleep(500_000)
    }

    @MainActor func testTrakt() {
        ask("/control?confirm=0")
        let app = launch(["-fresh", "-lab", "Online,Feiniu", "-home", "-tab", "settings"])
        focus(app.buttons["settings.account"], .down)
        press(.select)
        focus(app.buttons["account.trakt"], .down)
        sleep(1)
        snap("account page")
        press(.select)
        XCTAssertTrue(app.buttons["watch.signIn"].waitForExistence(timeout: 10))
        sleep(1)
        press(.select)
        XCTAssertTrue(any(app, "watch.code").waitForExistence(timeout: 15))
        sleep(1)
        snap("trakt code")
        ask("/control?confirm=1")
        XCTAssertTrue(app.buttons["watch.sync"].waitForExistence(timeout: 20))
        sleep(2)
        snap("trakt signed in")
        XCTAssertTrue(holdsFocus(app.buttons["watch.sync"]))
        app.terminate()
        _ = told()

        let film = launch(["-lab", "Online,Feiniu", "-home", "-show", "lab-feiniu/降临"])
        focus(film.buttons["detail.play"].firstMatch, .down)
        press(.select)
        sleep(14)
        for _ in 0..<4 where !holdsFocus(film.buttons["detail.play"].firstMatch) { press(.menu); sleep(2) }
        sleep(5)
        let all = told()
        print("PROOF trakt", all)
        XCTAssertTrue(all.contains { $0.contains("/scrobble/start") && $0.contains("tt2543164") }, "\(all)")
        XCTAssertTrue(all.contains { $0.contains("/scrobble/") && !$0.contains("start") }, "\(all)")
    }

    @MainActor func testBangumi() {
        let app = launch(["-fresh", "-lab", "Online", "-tab", "settings"])
        focus(app.buttons["settings.account"], .down)
        press(.select)
        focus(app.buttons["account.bangumi"], .down)
        press(.select)
        let field = app.secureTextFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        sleep(1)
        snap("bangumi token")
        type("lab-token", into: field, app)
        focus(app.buttons["watch.signIn"], .down)
        press(.select)
        XCTAssertTrue(app.buttons["watch.sync"].waitForExistence(timeout: 15))
        sleep(2)
        snap("bangumi signed in")
    }
}
