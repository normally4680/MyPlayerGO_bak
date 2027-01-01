import XCTest

/// A film of a media server: what can be done while it is waited for, and the app left
/// and come back to. Needs the lab.
@MainActor
final class PlayerReturnTests: XCTestCase {
    override func setUp() { continueAfterFailure = true; XCUIDevice.shared.orientation = .portrait }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    private func controls(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let b = any(app, id)
        for _ in 0..<5 where !(b.exists && b.isHittable) { any(app, "player.picture").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap(); _ = b.waitForExistence(timeout: 2) }
        return b
    }
    /// The ring: around the play button, which says so, or alone.
    private func waits(_ app: XCUIApplication) -> Bool {
        let play = app.buttons["player.play"]
        return any(app, "player.waiting").exists || play.exists && ["正在载入", "Loading"].contains(play.value as? String ?? "")
    }
    private func waitsNoMore(_ app: XCUIApplication, _ seconds: Double) -> Bool {
        let end = Date.now.addingTimeInterval(seconds)
        while waits(app), Date.now < end { usleep(300_000) }
        return !waits(app)
    }
    nonisolated private func lab(_ query: String) {
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:18700/fail?" + query)!) { _, _, _ in done.signal() }.resume()
        _ = done.wait(timeout: .now() + 5)
    }
    private func seconds(_ app: XCUIApplication) -> Int {
        let t = controls(app, "player.scrubber").value as? String ?? ""
        return t.filter { $0.isNumber || $0 == ":" }.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }
    private func page() -> XCUIApplication {
        let app = launch(["-fresh", "-lab", "Jellyfin", "-AppleLanguages", "(zh-Hans)", "-show", "lab-jellyfin/星际穿越"])
        app.buttons["detail.play"].appear(40)
        sleep(2)
        return app
    }

    /// Pressed while the film is still being opened: it comes paused.
    func testPausedWhileItOpens() {
        // Also after a failure, which ends the test without its `defer`.
        addTeardownBlock { self.lab("proto=jellyfin&mode=ok") }
        let app = page()
        lab("proto=jellyfin&mode=slow&kbps=1500")
        app.buttons["detail.play"].tap()
        any(app, "player.picture").appear(20)
        let play = controls(app, "player.play")
        sleep(1)
        XCTAssertTrue(waits(app), "nothing says that it opens")
        snap("opens")
        XCTAssertTrue(play.isHittable, "nothing to press while it opens")
        XCTAssertEqual(controls(app, "player.time").value as? String, "未知", "a length nobody knows yet")
        XCTAssertEqual(play.label, "暂停")
        play.pressed()
        XCTAssertEqual(play.label, "播放")
        lab("proto=jellyfin&mode=ok")
        XCTAssertTrue(waitsNoMore(app, 30), "it never opened")
        sleep(3)
        snap("opened-paused")
        XCTAssertEqual(controls(app, "player.play").label, "播放", "it plays although it was paused")
        let at = seconds(app); sleep(2)
        XCTAssertEqual(seconds(app), at, "it moves although it was paused")
        controls(app, "player.play").pressed(); sleep(4)
        XCTAssertGreaterThan(seconds(app), at, "it doesn't play")
    }

    /// Longer away than the engine used to keep a paused film: it is there as it was left.
    func testComesBackAsItWasLeft() {
        let app = page()
        app.buttons["detail.play"].tap(until: any(app, "player.picture"))
        for _ in 0..<20 where waits(app) { sleep(1) }
        sleep(5)
        let title = controls(app, "player.title").frame, length = controls(app, "player.time").label, left = seconds(app)
        snap("left")
        XCUIDevice.shared.press(.home)
        sleep(25)
        app.activate()
        any(app, "player.picture").appear()
        var waited = false
        for i in 0..<4 { waited = waited || waits(app); snap("back-\(i)") }
        XCTAssertFalse(waited, "it is loaded again")
        func lettering() {
            let now = controls(app, "player.title").frame
            XCTAssertEqual(now.width, title.width, accuracy: 1, "the lettering has another size")
            XCTAssertEqual(now.height, title.height, accuracy: 1, "the lettering has another size")
        }
        lettering()
        XCTAssertEqual(controls(app, "player.time").label, length)
        let at = seconds(app)
        // An iPad has it in the small window meanwhile: there it plays on, and still does.
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertEqual(controls(app, "player.play").label, "暂停")
            XCTAssertGreaterThan(at, left + 15, "it stood still")
            return
        }
        XCTAssertEqual(controls(app, "player.play").label, "播放")
        XCTAssertGreaterThan(at, 2)
        controls(app, "player.play").pressed(); sleep(4)
        XCTAssertGreaterThan(seconds(app), at, "it doesn't go on")
        // Controls that come anew look for it anew.
        XCTAssertTrue(app.buttons["player.play"].waitForNonExistence(timeout: 9))
        lettering()
        snap("goes-on")
    }
}
