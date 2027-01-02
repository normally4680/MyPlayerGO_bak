import XCTest

/// A film Emby has in two parts (`lab.sh start parts`): its page opens and
/// plays as that of any other.
@MainActor
final class MoviePartsTests: XCTestCase {
    func testItsPageAndThePlayer() throws {
        continueAfterFailure = false
        guard (try? Data(contentsOf: URL(string: "http://127.0.0.1:18198/control?mode=ok")!)) != nil else { throw XCTSkip("lab.sh start parts") }
        let app = launch(["-fresh", "-lab", "Parts", "-home", "-AppleLanguages", "(zh-Hans)", "-show", "lab-parts/千与千寻"])
        let play = app.buttons["detail.play"].firstMatch.appear(60)
        sleep(4)
        snap("parts page")
        play.settled().tap()
        let picture = app.descendants(matching: .any)["player.picture"].firstMatch.appear(25), close = app.buttons["player.close"].firstMatch
        sleep(8)
        XCTAssertFalse(app.descendants(matching: .any)["player.problem"].exists)
        for _ in 0..<4 where !close.exists { picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.24)).tap(); _ = close.waitForExistence(timeout: 2) }
        snap("parts player")
        close.tap()
        play.appear(10)
        sleep(2)
        snap("parts page again")
    }
}
