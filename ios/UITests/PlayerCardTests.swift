import XCTest

/// The cards that grow out of the player's round buttons.
@MainActor
final class PlayerCardTests: XCTestCase {
    override func setUp() { continueAfterFailure = true; XCUIDevice.shared.orientation = .portrait }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// The film that isn't there, paused and on its side: its controls stay.
    private func still(_ more: [String]) -> XCUIApplication {
        let app = launch(["-player-demo", "-player-paused", "-player-landscape"] + more)
        any(app, "player.picture").appear(30)
        sleep(4)
        return app
    }

    /// By a tap beside it, at the side where it leaves room.
    private func close(_ app: XCUIApplication, at x: CGFloat) {
        any(app, "player.card.close").coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
        XCTAssertTrue(any(app, "player.card").waitForNonExistence(timeout: 5), "the card didn't close")
        sleep(1)
    }

    /// How dark or bright a line there is (0 to 255) beside the card's rounded
    /// corner that lies on the button, where only the film is: nine to twelve points from the
    /// edge the card's arc begins five points in or more, a button's two or three. An edge that is still
    /// there is a line in between.
    private func edge(behind button: CGRect, of screen: CGSize, right: Bool, top: Bool) -> Int {
        guard let image = XCUIScreen.main.screenshot().image.cgImage else { XCTFail("no picture"); return 255 }
        let w = image.width, h = image.height, lies = (w < h) != (screen.width < screen.height)
        let scale = CGFloat(lies ? h : w) / screen.width
        var pixels = [UInt8](repeating: 0, count: w * h)
        let c = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        // The picture of a phone on its side is an upright one, with the top at its right.
        func light(_ x: CGFloat, _ y: CGFloat) -> Int {
            let x = Int(x * scale), y = Int(y * scale)
            return Int(lies ? pixels[x * w + w - 1 - y] : pixels[y * w + x])
        }
        var worst = 0
        for up in stride(from: CGFloat(9), through: 12, by: 1 / scale) {
            let y = top ? button.minY + up : button.maxY - up
            let line = stride(from: CGFloat(-2), through: 4, by: 1 / scale).map { light(right ? button.maxX - $0 : button.minX + $0, y) }
            for i in 3..<line.count - 3 { worst = max(worst, abs(line[i] - (line[i - 3] + line[i + 3]) / 2)) }
        }
        return worst
    }

    /// Liquid Glass doesn't go with its opacity: the button stood behind its card.
    func testGlassButtonGoesIntoItsCard() {
        let app = still(["-player-glass"]), screen = any(app, "player.picture").frame.size
        for (kind, width) in [("speed", 320), ("audio", 350), ("subtitles", 660), ("danmaku", 350), ("chapters", 700), ("picture", 320)] as [(String, CGFloat)] {
            let button = app.buttons[kind == "picture" ? "player.more" : "player." + kind].appear()
            let at = button.frame
            button.tap()
            if kind == "picture" { app.buttons.matching(NSPredicate(format: "label IN {'画面', 'Picture'}")).firstMatch.appear().tap() }
            let card = any(app, "player.card").appear()
            sleep(2)
            snap("glass-" + kind)
            // A card without room beside its button gives way: its corner lies elsewhere.
            if kind == "picture" || at.minX + width < screen.width - 62 {
                let step = edge(behind: at, of: screen, right: kind == "picture", top: kind == "picture")
                XCTAssertLessThan(step, 4, "\(kind): something stands behind the card's corner")
            }
            XCTAssertFalse(button.exists && button.isHittable, "\(kind): the button is still there to be touched")
            close(app, at: ["speed", "audio"].contains(kind) ? 0.97 : 0.1)
            snap("closed-" + kind)
            XCTAssertTrue(button.isHittable, "\(kind): the button didn't come back")
            XCTAssertEqual(button.frame, at, "\(kind): the button moved")
        }
        snap("glass-closed")
    }

    /// Many tracks: the list and what stands beside it each move alone.
    func testSubtitleColumnsScrollApart() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "one column there")
        let app = still(["-player-subtitles", "24"])
        app.buttons["player.subtitles"].appear().tap()
        let card = any(app, "player.card").appear()
        let off = app.buttons["player.subtitle.off"].appear().settled(), style = app.buttons["player.subtitles.style"].appear()
        let left = off.frame, right = style.frame
        XCTAssertGreaterThan(right.minX, left.maxX - 1, "not two columns")
        func drag(_ x: CGFloat, _ from: CGFloat, _ to: CGFloat) {
            card.coordinate(withNormalizedOffset: CGVector(dx: x, dy: from)).press(forDuration: 0.05, thenDragTo: card.coordinate(withNormalizedOffset: CGVector(dx: x, dy: to)), withVelocity: .slow, thenHoldForDuration: 0.2)
            sleep(1)
        }
        drag(0.25, 0.85, 0.2)
        snap("columns-left")
        XCTAssertLessThan(off.frame.minY, left.minY - 40, "the list doesn't scroll")
        XCTAssertEqual(style.frame.minY, right.minY, accuracy: 1, "the settings went along with the list")
        // To its end: the last track can be chosen.
        for _ in 0..<6 { drag(0.25, 0.85, 0.15) }
        let last = app.buttons["player.subtitle.123"].appear()
        XCTAssertTrue(card.frame.contains(CGPoint(x: last.frame.midX, y: last.frame.midY)), "the last track isn't reached")
        last.tap()
        XCTAssertTrue(last.isSelected)
        let list = last.frame
        drag(0.75, 0.9, 0.2)
        snap("columns-right")
        XCTAssertEqual(last.frame.minY, list.minY, accuracy: 1, "the list went along with the settings")
        let lowest = app.buttons.matching(NSPredicate(format: "label IN {'载入外挂字幕', 'Load External Subtitle', 'Load External Subtitles'}")).firstMatch
        if lowest.exists { XCTAssertLessThanOrEqual(lowest.frame.maxY, card.frame.maxY + 1, "the last setting is cut off") }
        XCTAssertLessThanOrEqual(card.frame.maxY, any(app, "player.picture").frame.maxY)
    }
}
