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
        app.staticTexts["正在重新刮削"].firstMatch.appear()
        snap("show matched again")
    }
}
