import XCTest

/// 自定义刮削源 and 模糊成人海报 on the television, against the lab's look-alike
/// (`ios/testlab/lab.sh start online`).
final class OwnSourceTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    private let server = "实验室资料库", film = "实验室的影片"

    @MainActor private func type(_ text: String, into e: XCUIElement, _ app: XCUIApplication) {
        focus(e, .down)
        press(.select)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText(text)
        press(.menu)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
        usleep(500_000)
    }

    @MainActor private func library(_ app: XCUIApplication) {
        focus(app.buttons["settings.library"], .down)
        press(.select)
    }

    @MainActor func testAddsMatchesAndBlurs() {
        var app = launch(["-fresh", "-lab", "SMB", "-home", "-tab", "settings"])
        library(app)
        focus(app.buttons["library.blurAdult"], .down)
        press(.select)
        sleep(1)
        XCTAssertEqual(app.buttons["library.blurAdult"].value as? String, "开启")
        snap("blur setting")
        focus(app.buttons["library.sources"], .down)
        press(.select)
        focus(app.buttons["source.add"], .down)
        press(.select)
        type("127.0.0.1:18667/source", into: app.textFields["source.address"].firstMatch, app)
        type("lab-source", into: app.secureTextFields.firstMatch, app)
        focus(app.buttons["source.test"], .down)
        press(.select)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", server)).firstMatch.waitForExistence(timeout: 15) || app.buttons["source.test"].label.contains(server))
        sleep(1)
        snap("source answers")
        focus(app.buttons["source.save"], .down)
        press(.select)
        XCTAssertTrue(app.buttons["source.own." + server].waitForExistence(timeout: 15))
        sleep(2)
        snap("sources with one")
        app.terminate()

        app = launch(["-lab", "SMB", "-home", "-show", "files:Arrival"])
        focus(app.buttons["detail.more"], .right)
        press(.select)
        sleep(1)
        focus(app.descendants(matching: .any)["修正匹配"].firstMatch, .down)
        press(.select)
        XCTAssertTrue(app.textFields["match.query"].waitForExistence(timeout: 20))
        _ = app.buttons["match.candidate"].firstMatch.waitForExistence(timeout: 40)
        sleep(1)
        snap("source to pick")
        focus(app.descendants(matching: .any)["match.source"].firstMatch, .down)
        press(.select)
        sleep(2)
        snap("sources to pick from")
        press(.down, 5) // after the usual four
        press(.select)
        sleep(1)
        XCTAssertEqual(app.descendants(matching: .any)["match.source"].firstMatch.value as? String, server)
        let hit = app.buttons.matching(identifier: "match.candidate").matching(NSPredicate(format: "label CONTAINS %@", film)).firstMatch
        if !hit.waitForExistence(timeout: 5) { focus(app.buttons["match.search"], .down); press(.select) }
        XCTAssertTrue(hit.waitForExistence(timeout: 30))
        sleep(1)
        snap("source found")
        focus(hit, .right)
        press(.select)
        XCTAssertTrue(app.buttons["match.use"].waitForExistence(timeout: 10))
        sleep(2)
        press(.select)
        XCTAssertTrue(app.buttons["detail.more"].waitForExistence(timeout: 30))
        sleep(4)
        snap("clear on its own page")
        focus(app.buttons["detail.favorite"].firstMatch, holdsFocus(app.buttons["detail.play"]) ? .right : .left)
        press(.select)
        sleep(2)
        app.terminate()

        app = launch(["-lab", "SMB", "-home", "-tab", "library"])
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", film)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60))
        for _ in 0..<6 where !(card.frame.minY > 60 && card.frame.maxY < 1080) { press(.down) }
        sleep(3)
        snap("blurred among the favourites")
        app.terminate()

        app = launch(["-lab", "SMB", "-tab", "settings"])
        library(app)
        focus(app.buttons["library.sources"], .down)
        press(.select)
        focus(app.buttons["source.own." + server], .down)
        press(.select)
        sleep(1)
        snap("source menu")
        press(.down) // 关闭, 编辑刮削源
        press(.select)
        focus(app.buttons["source.remove"], .down)
        snap("source page")
        press(.select)
        sleep(1)
        press(.right) // 取消 has the focus
        press(.select)
        XCTAssertTrue(app.buttons["source.own." + server].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["source.add"].waitForExistence(timeout: 10))
    }

    @MainActor private func add(_ address: String, _ name: String, _ app: XCUIApplication) {
        focus(app.buttons["source.add"], .down)
        press(.select)
        type(address, into: app.textFields["source.address"].firstMatch, app)
        type("lab-source", into: app.secureTextFields.firstMatch, app)
        type(name, into: app.textFields["source.name"].firstMatch, app)
        focus(app.buttons["source.save"], .down)
        press(.select)
        XCTAssertTrue(app.buttons["source.own." + name].waitForExistence(timeout: 15))
        sleep(1)
    }

    /// Two of them: the second goes up, then gets another name; the start after it knows both.
    @MainActor func testEditsAndOrders() {
        var app = launch(["-fresh", "-lab", "SMB", "-tab", "settings"])
        library(app)
        focus(app.buttons["library.sources"], .down)
        press(.select)
        add("127.0.0.1:18667/source", "First", app)
        add("localhost:18667/source", "Second", app)
        let first = app.buttons["source.own.First"], second = app.buttons["source.own.Second"]
        XCTAssertLessThan(first.frame.minY, second.frame.minY)
        focus(second, .up)
        press(.select)
        sleep(1)
        press(.select) // up
        sleep(3)
        XCTAssertLessThan(second.frame.minY, first.frame.minY)
        snap("sources in another order")
        focus(second, .up)
        press(.select)
        sleep(1)
        press(.down, 2) // down, 关闭, 编辑刮削源
        press(.select)
        type("X", into: app.textFields["source.name"].firstMatch, app)
        focus(app.buttons["source.save"], .down)
        press(.select)
        let renamed = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'source.own.' AND identifier CONTAINS 'X'")).firstMatch
        XCTAssertTrue(renamed.waitForExistence(timeout: 15))
        app.terminate()
        app = launch(["-lab", "SMB", "-tab", "settings"])
        library(app)
        focus(app.buttons["library.sources"], .down)
        press(.select)
        XCTAssertTrue(renamed.waitForExistence(timeout: 15))
        XCTAssertLessThan(renamed.frame.minY, app.buttons["source.own.First"].frame.minY)
        snap("sources after a start")
    }
}
