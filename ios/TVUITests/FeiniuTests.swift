import XCTest

/// 飞牛影视 on the television, against the lab's look-alike
/// (`ios/testlab/lab.sh start online`).
final class FeiniuTests: XCTestCase {
    override func setUp() { continueAfterFailure = false; ask("/control?reset=1") }
    override func record(_ issue: XCTIssue) {
        MainActor.assumeIsolated { snap("FAILED " + name.filter(\.isLetter)) }
        super.record(issue)
    }

    @discardableResult private func ask(_ path: String) -> Data { (try? Data(contentsOf: URL(string: "http://127.0.0.1:18666" + path)!)) ?? Data() }
    private func stats() -> [String: Int] { (try? JSONDecoder().decode([String: Int].self, from: ask("/stats"))) ?? [:] }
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

    /// Added from the list of kinds.
    @MainActor func testAdds() {
        let app = launch(["-fresh"])
        focus(app.buttons["kind.Jellyfin"], .down, most: 6)
        focus(app.buttons["kind.飞牛影视"], .right)
        sleep(1)
        snap("feiniu kinds")
        press(.select)
        XCTAssertTrue(app.textFields["server.host"].waitForExistence(timeout: 20))
        sleep(1)
        type("127.0.0.1:18666", into: app.textFields["server.host"], app)
        type("test", into: app.textFields["server.user"], app)
        type("test123", into: app.secureTextFields["server.password"], app)
        snap("feiniu editor")
        focus(app.buttons["server.connect"], .down, most: 6)
        press(.select)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '降临'")).firstMatch.waitForExistence(timeout: 30))
        sleep(3)
        snap("feiniu home")
    }

    @MainActor func testPlaysAndAShow() {
        let app = launch(["-fresh", "-lab", "Feiniu", "-home", "-show", "lab-feiniu/降临"])
        XCTAssertTrue(app.buttons["detail.play"].firstMatch.waitForExistence(timeout: 40))
        sleep(3)
        snap("feiniu film")
        _ = stats()
        focus(app.buttons["detail.play"].firstMatch, .down)
        press(.select)
        sleep(14)
        snap("feiniu plays")
        for _ in 0..<4 where !holdsFocus(app.buttons["detail.play"].firstMatch) { press(.menu); sleep(2) }
        sleep(3)
        let s = stats()
        print("PROOF feiniu film", s)
        XCTAssertGreaterThan(s["reads"] ?? 0, 0)
        XCTAssertGreaterThan(s["record"] ?? 0, 0)
        app.terminate()
        let show = launch(["-lab", "Feiniu", "-home", "-show", "lab-feiniu/庆余年"])
        XCTAssertTrue(show.buttons["detail.play"].firstMatch.waitForExistence(timeout: 40))
        sleep(3)
        press(.down, 2)
        sleep(1)
        snap("feiniu show")
    }

    @MainActor func testWall() {
        let app = launch(["-fresh", "-lab", "Feiniu", "-home", "-show", "lab-feiniu/电影"])
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '流浪地球'")).firstMatch.waitForExistence(timeout: 40))
        sleep(3)
        snap("feiniu wall")
    }
}
