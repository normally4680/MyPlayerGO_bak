import XCTest

/// 自定义刮削源 and 模糊成人海报, against the lab's look-alike
/// (`ios/testlab/lab.sh start online`): its one film is rated as one for
/// adults, the picture is a poster of the lab.
final class OwnSourceTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    private let server = "实验室资料库", film = "实验室的影片"

    @MainActor private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    @MainActor private func start(_ more: [String]) -> XCUIApplication { launch(more + ["-lab", "SMB", "-home", "-AppleLanguages", "(zh-Hans)"]) }

    @MainActor private func turns(_ e: XCUIElement, _ to: String) -> Bool {
        for _ in 0..<20 { if e.value as? String == to { return true }; usleep(250_000) }
        return false
    }

    @MainActor private func sources(_ app: XCUIApplication) {
        any(app, "library.sources").found(in: app).settled().tap()
        app.buttons["source.add"].firstMatch.appear().settled()
    }

    @MainActor func testAddsMatchesAndBlurs() {
        var app = start(["-fresh", "-open", "myplayergo://settings/library"])
        sources(app)
        snap("sources")
        app.buttons["source.add"].firstMatch.tap()
        let address = app.textFields["source.address"].firstMatch.appear().settled()
        XCTAssertFalse(app.buttons["source.save"].firstMatch.isEnabled)
        address.tap(); address.typeText("127.0.0.1:18667/source")
        let token = app.secureTextFields.firstMatch
        token.tap(); token.typeText("wrong")
        app.buttons["source.test"].firstMatch.tap()
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '拒绝了请求'")).firstMatch.appear(15)
        snap("source wrong token")
        app.buttons["source.save"].firstMatch.tap()
        sleep(3)
        XCTAssertTrue(address.exists, "a source that refuses isn't kept")
        token.tap(); token.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "lab-source")
        app.buttons["source.test"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", server)).firstMatch.appear(15)
        snap("source answers")
        app.buttons["source.save"].firstMatch.tap()
        app.buttons["source.own." + server].firstMatch.appear(15)
        sleep(2)
        snap("sources with one")
        let on = app.switches["source.switch." + server].firstMatch
        XCTAssertEqual(on.value as? String, "1")
        on.settled().tap()
        XCTAssertTrue(turns(on, "0"))
        on.tap()
        XCTAssertTrue(turns(on, "1"))
        app.terminate()

        app = start(["-show", "files:Arrival"])
        app.buttons["detail.more"].appear(60).settled().tap()
        app.buttons["修正匹配"].appear().tap()
        app.textFields["match.query"].appear()
        _ = app.buttons["match.candidate"].firstMatch.waitForExistence(timeout: 40)
        app.buttons.matching(NSPredicate(format: "label CONTAINS '资料来源'")).firstMatch.appear().tap()
        app.buttons[server].firstMatch.appear().tap()
        let hit = app.buttons.matching(identifier: "match.candidate").matching(NSPredicate(format: "label BEGINSWITH %@", film)).firstMatch.appear(30)
        XCTAssertTrue(hit.label.contains(server), hit.label)
        sleep(2)
        snap("source found")
        hit.tap()
        let use = app.buttons["match.use"].firstMatch.appear()
        sleep(2)
        use.tap()
        XCTAssertTrue(use.waitForNonExistence(timeout: 30))
        app.staticTexts[film].firstMatch.appear(15)
        sleep(3)
        snap("source film")
        app.buttons["detail.favorite"].firstMatch.settled().tap()
        sleep(2)
        app.terminate()

        app = start(["-open", "myplayergo://settings/library"])
        let blur = app.switches["library.blurAdult"].firstMatch.found(in: app)
        XCTAssertEqual(blur.value as? String, "0")
        snap("blur setting")
        blur.switches.firstMatch.tap()
        XCTAssertTrue(turns(blur, "1"))
        sleep(2)
        app.terminate()

        app = start(["-open", "myplayergo://favorites"])
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", film)).firstMatch.appear(40).settled()
        sleep(3)
        snap("blurred among the favourites")
        card.tap()
        app.buttons["detail.play"].firstMatch.appear(20)
        sleep(3)
        snap("clear on its own page")
        app.terminate()

        app = start(["-open", "myplayergo://settings/library"])
        sources(app)
        app.buttons["source.own." + server].firstMatch.tap()
        app.buttons["source.remove"].firstMatch.appear().settled()
        snap("source page")
        app.buttons["source.remove"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label == '移除'")).allElementsBoundByIndex.last!.tap()
        XCTAssertTrue(app.buttons["source.own." + server].firstMatch.waitForNonExistence(timeout: 10))
        app.buttons["source.add"].firstMatch.appear()
    }

    @MainActor private func add(_ address: String, _ name: String, _ app: XCUIApplication) {
        app.buttons["source.add"].firstMatch.settled().tap()
        let field = app.textFields["source.address"].firstMatch.appear().settled()
        field.tap(); field.typeText(address)
        let token = app.secureTextFields.firstMatch
        token.tap(); token.typeText("lab-source")
        let title = app.textFields["source.name"].firstMatch
        title.tap(); title.typeText(name)
        app.buttons["source.save"].firstMatch.tap()
        app.buttons["source.own." + name].firstMatch.appear(15)
        sleep(1)
    }

    /// Two of them: the second is dragged up, then gets another name; the start after it knows both.
    @MainActor func testEditsAndOrders() {
        var app = start(["-fresh", "-open", "myplayergo://settings/library"])
        sources(app)
        add("127.0.0.1:18667/source", "First", app)
        add("localhost:18667/source", "Second", app)
        let first = app.buttons["source.own.First"].firstMatch, second = app.buttons["source.own.Second"].firstMatch
        XCTAssertLessThan(first.frame.minY, second.frame.minY)
        // The handle stands right of the switch.
        func handle(_ name: String, _ dy: CGFloat = 0) -> XCUICoordinate { app.switches["source.switch." + name].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: 22, dy: dy)) }
        handle("Second").press(forDuration: 0.8, thenDragTo: handle("First", -14), withVelocity: .slow, thenHoldForDuration: 0.4)
        sleep(3)
        snap("sources in another order")
        XCTAssertLessThan(second.frame.minY, first.frame.minY)
        second.settled().tap()
        let title = app.textFields["source.name"].firstMatch.appear().settled()
        XCTAssertFalse(app.buttons["source.save"].firstMatch.isEnabled, "nothing was changed")
        title.tap(); title.typeText("X")
        app.buttons["source.save"].firstMatch.tap()
        let renamed = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'source.own.' AND identifier CONTAINS 'X'")).firstMatch
        renamed.appear(15)
        app.terminate()
        app = start(["-open", "myplayergo://settings/library"])
        sources(app)
        renamed.appear(15)
        XCTAssertLessThan(renamed.frame.minY, app.buttons["source.own.First"].firstMatch.frame.minY)
        snap("sources after a start")
    }
}
