import XCTest

/// Needs the lab (ios/testlab/lab.sh start).
final class FirstStepTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func open(_ app: XCUIApplication, _ path: String...) {
        for p in path {
            focus(app.buttons["folder.\(p)"], .down, most: 30)
            press(.select)
        }
    }

    @MainActor private func seconds(_ app: XCUIApplication) -> Int {
        app.staticTexts["player.time"].label.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }

    @MainActor private func playTheFilmWithTracks(_ app: XCUIApplication) {
        open(app, "测试", "字幕")
        focus(app.buttons["film.多音轨多字幕.mkv"], .down)
        press(.playPause) // a press opens its page
    }

    @MainActor func testServersAndFolders() {
        let app = launch(["-fresh", "-lab", "SMB,WebDAV"])
        XCTAssertTrue(app.buttons["server.lab-smb"].waitForExistence(timeout: 30))
        sleep(1)
        if !holdsFocus(app.buttons["server.lab-smb"]) { press(.down) }
        XCTAssertTrue(holdsFocus(app.buttons["server.lab-smb"]), "the first server has the focus")
        snap("servers")
        focus(app.buttons["server.lab-webdav"], .right)
        press(.select)
        XCTAssertTrue(app.buttons["folder.测试"].waitForExistence(timeout: 20))
        sleep(1)
        snap("folder")
        press(.menu)
        XCTAssertTrue(app.buttons["server.lab-smb"].waitForExistence(timeout: 10))
    }

    @MainActor func testPlaysAFilm() {
        let app = launch(["-fresh", "-lab", "SMB"])
        focus(app.buttons["server.lab-smb"], .left)
        press(.select)
        playTheFilmWithTracks(app)
        let bar = app.descendants(matching: .any)["player.bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 20))
        sleep(5)
        snap("playing")
        press(.select) // pause, with the controls
        XCTAssertTrue(app.staticTexts["player.time"].waitForExistence(timeout: 5))
        let at = seconds(app)
        XCTAssertGreaterThan(at, 1)
        snap("paused")
        sleep(3)
        XCTAssertEqual(seconds(app), at, "it stands still")
        press(.right, 3)
        sleep(2)
        XCTAssertGreaterThan(seconds(app), at + 12)
        snap("jumped")
        XCUIRemote.shared.press(.right, forDuration: 2.5)
        sleep(1)
        snap("search")
        let there = seconds(app)
        press(.select) // goes there, and on
        sleep(4)
        press(.select)
        XCTAssertGreaterThanOrEqual(seconds(app), there)
        // The tracks have tests of their own (`PlayerTests`).
        press(.select)
        sleep(1)
        press(.menu, 2)
        XCTAssertTrue(app.buttons["film.多音轨多字幕.mkv"].waitForExistence(timeout: 10), "back in the folder")
        sleep(1)
        snap("seen")
    }

    /// What the system may do at any time: everything the app wrote to disk is gone.
    @MainActor func testTheSystemEmptiesTheCaches() throws {
        var app = launch(["-fresh", "-lab", "SMB"])
        focus(app.buttons["server.lab-smb"], .left)
        press(.select)
        playTheFilmWithTracks(app)
        XCTAssertTrue(app.descendants(matching: .any)["player.bar"].waitForExistence(timeout: 20))
        sleep(4)
        press(.right, 4)
        sleep(3)
        // Once if the bar is away by itself, else twice.
        for _ in 0..<2 where app.descendants(matching: .any)["player.bar"].exists { press(.menu); sleep(1) }
        XCTAssertTrue(app.buttons["film.多音轨多字幕.mkv"].waitForExistence(timeout: 10))
        sleep(5) // the keeper looks every three seconds
        app.terminate()
        let caches = try containerOfTheApp().appending(path: "Library/Caches")
        XCTAssertTrue(FileManager.default.fileExists(atPath: caches.appending(path: "data/state.json").path))
        for f in try FileManager.default.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil) { try FileManager.default.removeItem(at: f) }
        app = launch([])
        focus(app.buttons["server.lab-smb"], .left)
        press(.select)
        playTheFilmWithTracks(app)
        XCTAssertTrue(app.descendants(matching: .any)["player.bar"].waitForExistence(timeout: 20))
        sleep(3)
        press(.select)
        XCTAssertGreaterThan(seconds(app), 30, "it goes on where it was, with the password that was kept")
    }

    /// 电视 on the remote while a film plays: it waits, and stays where it was.
    @MainActor func testLeavingPauses() {
        let app = launch(["-fresh", "-lab", "SMB"])
        focus(app.buttons["server.lab-smb"], .left)
        press(.select)
        playTheFilmWithTracks(app)
        XCTAssertTrue(app.descendants(matching: .any)["player.bar"].waitForExistence(timeout: 20))
        sleep(5)
        press(.home)
        sleep(6)
        app.activate()
        XCTAssertTrue(app.descendants(matching: .any)["player.bar"].waitForExistence(timeout: 20))
        sleep(2)
        press(.right) // brings the controls
        let at = seconds(app)
        XCTAssertLessThan(at, 22, "it went on without anybody")
        sleep(3)
        let still = seconds(app)
        press(.select)
        sleep(4)
        press(.select)
        XCTAssertGreaterThan(seconds(app), still + 1, "and goes on")
    }

    @MainActor func testTheEndLeadsBack() {
        let app = launch(["-fresh", "-lab", "SMB"])
        focus(app.buttons["server.lab-smb"], .left)
        press(.select)
        open(app, "labsync-sub")
        focus(app.buttons["film.Short.mp4"], .down)
        press(.playPause) // a press opens its page
        XCTAssertTrue(app.descendants(matching: .any)["player.bar"].waitForExistence(timeout: 20))
        for _ in 0..<8 where app.descendants(matching: .any)["player.bar"].exists { press(.right, 3); sleep(2) }
        XCTAssertTrue(app.buttons["film.Short.mp4"].waitForExistence(timeout: 60))
        XCTAssertTrue(app.descendants(matching: .any)["player.bar"].waitForNonExistence(timeout: 10))
    }

    @MainActor func testABrokenFilmSaysSo() {
        let app = launch(["-fresh", "-lab", "SMB"])
        focus(app.buttons["server.lab-smb"], .left)
        press(.select)
        open(app, "测试", "损坏")
        focus(app.buttons["film.不是视频.mkv"], .down)
        press(.playPause) // a press opens its page
        XCTAssertTrue(app.staticTexts["player.problem"].waitForExistence(timeout: 40))
        sleep(1)
        snap("broken")
        press(.menu)
        XCTAssertTrue(app.buttons["film.不是视频.mkv"].waitForExistence(timeout: 10))
    }

    @MainActor func testRemovesAServer() {
        let app = launch(["-fresh", "-lab", "SMB,WebDAV"])
        focus(app.buttons["server.lab-smb"], .left)
        XCUIRemote.shared.press(.select, forDuration: 1.5)
        sleep(2)
        snap("context")
        let remove = app.descendants(matching: .any)["移除"].firstMatch
        focus(remove, .down)
        press(.select)
        sleep(1)
        snap("asks")
        press(.right) // 取消 has the focus
        press(.select)
        XCTAssertTrue(app.buttons["server.lab-smb"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["server.lab-webdav"].exists)
    }
}
