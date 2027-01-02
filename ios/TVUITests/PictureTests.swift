import XCTest

/// Pictures out of the films, the suggestions' line, the light behind the pages. Needs the lab.
final class PictureTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// The share of the picture that isn't one flat dark colour.
    @MainActor private func hasPicture(_ e: XCUIElement) -> Bool {
        guard let i = e.screenshot().image.cgImage else { return false }
        let (w, h) = (24, 14)
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        // The upper half: the words are below the picture.
        let light = (0..<w * h / 2).map { max(px[$0 * 4], px[$0 * 4 + 1], px[$0 * 4 + 2]) }
        return Int(light.max() ?? 0) - Int(light.min() ?? 0) > 60
    }

    /// Nobody has a picture of these: they get one out of the film.
    @MainActor func testPlayedFilesHavePictures() {
        let app = launch(["-fresh", "-lab", "SMB,WebDAV", "-played", "-tab", "library"])
        let more = app.buttons["more.播放记录"]
        XCTAssertTrue(app.staticTexts["播放记录"].firstMatch.waitForExistence(timeout: 40))
        press(.down)
        for _ in 0..<24 where !holdsFocus(more) { press(.right) }
        XCTAssertTrue(holdsFocus(more))
        press(.select)
        XCTAssertTrue(app.buttons["history.clear"].waitForExistence(timeout: 15))
        sleep(25)
        snap("played")
        // The first two are Dolby Vision's Profile 5, which needs a part of the engine of its own.
        let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Dolby Vision P5'")).firstMatch
        XCTAssertTrue(hasPicture(first), "Profile 5 is grey")
        press(.down, 3); sleep(20)
        snap("played below")
        let card = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(card.exists && hasPicture(card), "the one in focus is grey")
    }

    /// Right from the buttons to the line, there from one to the next and back;
    /// from the first one to the buttons.
    @MainActor func testTheLineOfTheSuggestions() {
        let app = launch(["-fresh", "-lab", "Jellyfin,SMB", "-home", "-tab", "home"])
        let play = app.buttons["hero.play"], page = app.buttons["hero.page"], dots = app.descendants(matching: .any)["hero.dots"]
        XCTAssertTrue(dots.waitForExistence(timeout: 40))
        sleep(4)
        XCTAssertTrue(holdsFocus(play))
        press(.right, 3); sleep(1)
        XCTAssertFalse(holdsFocus(page), "the line has the focus")
        snap("line")
        func turned(from was: String, _ why: String) {
            let e = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", was), object: dots)
            XCTAssertEqual(XCTWaiter().wait(for: [e], timeout: 5), .completed, why)
        }
        let first = dots.label
        press(.right); turned(from: first, "the next one")
        let second = dots.label
        press(.right); turned(from: second, "and the next")
        XCTAssertFalse(holdsFocus(page))
        let third = dots.label
        press(.left); turned(from: third, "back")
        XCTAssertFalse(holdsFocus(page), "still on the line")
        snap("line back")
        for _ in 0..<12 where !holdsFocus(page) { press(.left); usleep(700_000) }
        XCTAssertTrue(holdsFocus(page), "from the first one to the buttons")
        press(.down); sleep(3)
        snap("rows in their light")
    }

    /// Beside its name in a folder and on its own page.
    @MainActor func testAFileShowsItsFilm() {
        let app = launch(["-fresh", "-lab", "SMB"])
        focus(app.buttons["server.lab-smb"], .down); press(.select)
        for f in ["测试", "格式"] { focus(app.buttons["folder." + f], .down, most: 20); press(.select) }
        let film = app.buttons["film.AV1 8bit 1080p24.mkv"]
        focus(film, .down, most: 20)
        sleep(12)
        snap("beside its name")
        press(.select)
        XCTAssertTrue(app.buttons["detail.play"].waitForExistence(timeout: 15))
        sleep(12)
        snap("on its page")
        press(.menu)
        XCTAssertTrue(film.waitForExistence(timeout: 10))
    }

    /// The other pages, for the eye.
    @MainActor func testMorePages() {
        let app = launch(["-fresh", "-lab", "Jellyfin,SMB,WebDAV,NFS,Emby", "-home", "-tab", "settings"])
        sleep(8)
        snap("page settings")
        press(.down, 4); press(.select); sleep(3); snap("page playback"); press(.menu); sleep(1)
        press(.menu); sleep(1); press(.left, 3); sleep(4); snap("page library")
        press(.down); sleep(3); snap("page library focused"); press(.down); sleep(3); snap("page library files")
        for _ in 0..<5 where !holdsFocus(app.buttons["servers.add"]) { press(.right) }
        press(.select); sleep(3); snap("page add"); press(.menu); sleep(2)
        press(.menu); sleep(1); press(.left, 2); sleep(3); snap("page home")
    }

    /// Every tab, for the eye.
    @MainActor func testTheLook() {
        let app = launch(["-fresh", "-lab", "Jellyfin,SMB,IPTV", "-home", "-played", "-tab", "home"])
        XCTAssertTrue(app.buttons["hero.play"].waitForExistence(timeout: 40))
        sleep(6)
        snap("look home")
        press(.down); sleep(1); snap("look home buttons")
        press(.down); sleep(3); snap("look home rows")
        press(.menu); sleep(2)
        for name in ["mine", "library", "live", "search", "settings"] {
            press(.right); sleep(4)
            snap("look \(name)")
            press(.down, name == "settings" ? 4 : 1); sleep(2)
            snap("look \(name) in")
            press(.menu); sleep(1)
        }
    }
}
