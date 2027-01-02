import XCTest

/// What stands above the home screen's apps, and what a choice there does.
final class ShelfTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    override func record(_ issue: XCTIssue) {
        MainActor.assumeIsolated { snap("FAILED " + name.filter(\.isLetter)) }
        super.record(issue)
    }

    @MainActor func testTheHomeScreen() throws {
        let app = launch(["-fresh", "-lab", "Jellyfin,SMB", "-home", "-tab", "home"])
        XCTAssertTrue(app.staticTexts["继续观看"].firstMatch.waitForExistence(timeout: 60))
        sleep(20)
        press(.home); sleep(4)
        // The simulator has two apps of its own before it.
        press(.right, 2); sleep(6)
        snap("home screen")
        press(.up); sleep(2); snap("home screen up")
        press(.up); sleep(3); snap("home screen in")
        sleep(6); snap("home screen waits")
        press(.right); sleep(3); snap("home screen next")
        sleep(6); snap("home screen next waits")
        press(.down); sleep(2); snap("home screen down")
    }

    /// The links the row has, from outside and with the app away.
    @MainActor func testLinks() throws {
        let app = launch(["-fresh", "-lab", "SMB", "-home", "-tab", "home"])
        XCTAssertTrue(app.buttons["hero.play"].waitForExistence(timeout: 60))
        sleep(6)
        let film = "smb://127.0.0.1/media/电影/Arrival (2016)/Arrival.2016.1080p.WEB-DL.H264.DDP5.1.mp4"
        func link(_ what: String) -> URL { var c = URLComponents(); (c.scheme, c.host, c.queryItems) = ("myplayergo", what, [.init(name: "server", value: "lab-smb"), .init(name: "file", value: film)]); return c.url! }
        app.open(link("page"))
        XCTAssertTrue(app.buttons["detail.play"].firstMatch.waitForExistence(timeout: 20))
        sleep(2)
        snap("link page")
    }
}
