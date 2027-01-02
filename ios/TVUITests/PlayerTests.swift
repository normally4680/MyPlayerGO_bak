import XCTest

/// The player as a person uses it with the remote. Needs the lab.
final class PlayerTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    /// What was on the screen when something went wrong.
    override func record(_ issue: XCTIssue) {
        MainActor.assumeIsolated { snap("FAILED " + name.filter(\.isLetter)) }
        super.record(issue)
    }

    private static let show = "lab-smb:/剧集/庆余年 (2019)/Season 1/庆余年.S01E01.1080p.WEB-DL.H265.AAC.mkv"
    private static let tracks = "lab-smb:/测试/字幕/多音轨多字幕.mkv"

    @MainActor private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// Opens a film at a place, and waits until it runs.
    @MainActor private func film(_ path: String, at seconds: Int, _ more: [String] = []) -> XCUIApplication {
        let app = launch(["-fresh", "-lab", "SMB", "-play", path, "-at", "\(seconds)"] + more)
        XCTAssertTrue(any(app, "player.bar").waitForExistence(timeout: 60))
        sleep(4)
        return app
    }

    /// A card has the focus on one of its rows as soon as it is there.
    @MainActor private func cardHasFocus(_ app: XCUIApplication) -> Bool {
        any(app, "player.panel").descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch.waitForExistence(timeout: 3)
    }

    @MainActor private func seconds(_ app: XCUIApplication) -> Int {
        app.staticTexts["player.time"].label.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }

    @MainActor func testBarJumpsAndButtons() {
        let app = film(Self.tracks, at: 30)
        press(.select)
        XCTAssertTrue(app.staticTexts["player.time"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["player.ends"].exists)
        XCTAssertTrue(app.staticTexts["player.chapter"].exists)
        let at = seconds(app)
        press(.right, 3)
        snap("jumped")
        sleep(2)
        XCTAssertGreaterThan(seconds(app), at + 20, "quick clicks add up")
        // Up to the buttons, along them, and down again.
        press(.up)
        XCTAssertTrue(holdsFocus(app.buttons["player.subtitles"]), "the first of them has the focus")
        snap("buttons")
        press(.right, 5)
        XCTAssertTrue(holdsFocus(app.buttons["player.more"]))
        press(.down)
        XCTAssertTrue(any(app, "player.bar").hasFocus)
        press(.playPause) // on
        sleep(1)
        press(.menu)
        XCTAssertTrue(app.staticTexts["player.time"].waitForNonExistence(timeout: 3), "back takes the controls away first")
        XCTAssertTrue(any(app, "player.bar").exists)
    }

    @MainActor func testSubtitlesAndSound() {
        let app = film(Self.tracks, at: 20)
        press(.select)
        press(.up)
        press(.select)
        XCTAssertTrue(any(app, "player.panel").waitForExistence(timeout: 5))
        sleep(1)
        press(.down)
        press(.select)
        sleep(1)
        snap("subtitles")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.subtitle.' AND isSelected == true")).count, 1)
        focus(app.buttons["player.subtitles.delay"], .down)
        press(.right, 3)
        XCTAssertTrue("\(app.buttons["player.subtitles.delay"].value ?? "")".contains("0.3"), "\(app.buttons["player.subtitles.delay"].value ?? "")")
        press(.select) // back to nothing
        XCTAssertTrue("\(app.buttons["player.subtitles.delay"].value ?? "")".contains("0.0"))
        focus(app.buttons["player.subtitles.size"], .down)
        press(.right, 4)
        snap("size")
        focus(app.buttons["player.subtitles.second"], .down)
        press(.select)
        sleep(1)
        press(.down, 2)
        press(.select)
        sleep(2)
        snap("second")
        press(.menu)
        sleep(1)
        focus(app.buttons["player.subtitles.style"], .down)
        press(.select)
        sleep(1)
        focus(app.buttons["player.style.color"], .down)
        press(.right, 2)
        sleep(1)
        snap("style")
        // All the desktop has, the brightness over HDR first.
        focus(app.buttons["player.style.hdr"], .up)
        if !app.buttons["player.style.brightness"].exists { press(.select); sleep(1) }
        focus(app.buttons["player.style.brightness"], .down, most: 2)
        press(.left, 4); sleep(1)
        XCTAssertEqual(app.buttons["player.style.brightness"].value as? String, "80%")
        snap("style brightness")
        focus(app.buttons["player.style.italic"], .down)
        focus(app.buttons["player.style.scaleX"], .down)
        press(.right, 3); sleep(1)
        snap("style stretched")
        press(.menu, 2)
        sleep(1)
        XCTAssertTrue(holdsFocus(app.buttons["player.subtitles"]), "the focus is where it came from")
        press(.right)
        press(.select)
        sleep(1)
        press(.down)
        press(.select)
        sleep(2)
        snap("sound")
        focus(app.buttons["player.audio.delay"], .down)
        press(.right, 2)
        sleep(2)
        press(.menu)
        press(.playPause)
        sleep(3)
        XCTAssertFalse(app.staticTexts["player.problem"].exists)
        snap("after")
    }

    @MainActor func testSpeedAndMore() {
        let app = film(Self.tracks, at: 20)
        press(.select)
        press(.up)
        press(.right, 2)
        XCTAssertTrue(holdsFocus(app.buttons["player.speed"]))
        press(.select)
        sleep(1)
        focus(app.buttons["player.speed.1.5"], .down)
        press(.select)
        snap("speed")
        press(.menu)
        sleep(1)
        focus(app.buttons["player.more"], .right)
        press(.select)
        sleep(1)
        XCTAssertTrue(cardHasFocus(app), "more")
        focus(app.buttons["player.more.aspect"], .down)
        press(.select)
        focus(app.buttons["player.more.statistics"], .down)
        press(.select)
        XCTAssertTrue(any(app, "player.statistics").waitForExistence(timeout: 5))
        focus(app.buttons["player.more.sleep"], .up)
        press(.select)
        sleep(1)
        focus(app.buttons["player.sleep.30"], .down)
        press(.select)
        sleep(1)
        snap("more")
        XCTAssertTrue(holdsFocus(app.buttons["player.more.sleep"]), "back on the row that led there")
        focus(app.buttons["player.more.information"], .down)
        press(.select)
        sleep(2)
        press(.down, 3)
        snap("information")
        press(.menu, 2)
        sleep(1)
        XCTAssertTrue(holdsFocus(app.buttons["player.more"]))
    }

    @MainActor func testChaptersAndHeldSearch() {
        let app = film(Self.show, at: 40)
        press(.down) // the bar
        press(.down) // the chapters
        XCTAssertTrue(any(app, "player.chapter.2").waitForExistence(timeout: 5))
        sleep(3)
        XCTAssertTrue(holdsFocus(any(app, "player.chapter.2")), "it opens at the chapter that runs")
        snap("chapters")
        press(.up)
        XCTAssertTrue(any(app, "player.bar").hasFocus)
        XCTAssertTrue(any(app, "player.chapter.2").waitForNonExistence(timeout: 3))
        press(.down)
        sleep(1)
        press(.right)
        press(.select)
        sleep(2)
        press(.playPause)
        XCTAssertGreaterThanOrEqual(seconds(app), 124, "the credits begin at 2:05")
        XCUIRemote.shared.press(.left, forDuration: 3)
        sleep(1)
        snap("search")
        let there = seconds(app)
        XCTAssertLessThan(there, 118)
        press(.menu) // stays where it was
        sleep(1)
        XCTAssertGreaterThanOrEqual(seconds(app), 120)
    }

    /// Parts are skipped with a click, and the next episode comes from its card.
    /// Down to the names, sideways from one to the other, down into the pictures; then the
    /// wheel for a finger, and a jump from keyframe to keyframe.
    @MainActor func testBetweenChaptersAndEpisodes() {
        let app = launch(["-fresh", "-lab", "SMB", "-home", "-show", "files:庆余年", "-finger"])
        let play = app.buttons["detail.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 60))
        // The names below the line come with the matches.
        for _ in 0..<40 where !play.label.contains("S0") { sleep(1) }
        sleep(6); press(.select)
        XCTAssertTrue(any(app, "player.bar").waitForExistence(timeout: 30))
        sleep(6); press(.playPause); sleep(1)
        press(.down); sleep(1)
        XCTAssertTrue(holdsFocus(app.buttons["player.shelf.chapters"]))
        XCTAssertTrue(any(app, "player.chapter.0").exists)
        press(.right); sleep(1)
        XCTAssertTrue(holdsFocus(app.buttons["player.shelf.episodes"]))
        XCTAssertTrue(any(app, "player.episode.0").exists)
        snap("episodes below the line")
        press(.down); sleep(1)
        XCTAssertTrue(holdsFocus(any(app, "player.episode.0")), "the one that plays")
        press(.up); sleep(1)
        XCTAssertTrue(holdsFocus(app.buttons["player.shelf.episodes"]), "back on its name")
        press(.left); press(.select); sleep(1)
        XCTAssertTrue(holdsFocus(any(app, "player.chapter.0")), "a press leads in too")
        press(.menu); sleep(1)
        XCTAssertTrue(any(app, "player.bar").hasFocus)
        finger("ring"); sleep(1)
        XCTAssertTrue(any(app, "player.wheel").exists)
        snap("the wheel")
        sleep(4)
        XCTAssertFalse(any(app, "player.wheel").exists, "it goes with the finger")
    }

    @MainActor func testSkipsAndTheNextEpisode() {
        let app = film(Self.show, at: 12)
        XCTAssertTrue(any(app, "player.skip").waitForExistence(timeout: 8))
        snap("skip")
        press(.select)
        sleep(2)
        press(.playPause)
        XCTAssertTrue(app.staticTexts["player.time"].waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(seconds(app), 29)
        XCTAssertFalse(any(app, "player.skip").exists)
        press(.playPause)
        press(.down, 2)
        sleep(1)
        press(.right, 3) // the preview
        press(.select)
        XCTAssertTrue(any(app, "player.next").waitForExistence(timeout: 10))
        press(.menu) // the controls; the card stays
        sleep(1)
        snap("next")
        press(.select)
        sleep(5)
        press(.playPause)
        sleep(1)
        snap("second episode")
        XCTAssertTrue(app.staticTexts["player.title"].label.contains("S01E02") || app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'S01E02'")).count > 0)
        XCTAssertLessThan(seconds(app), 20)
    }

    /// Whoever watches the credits isn't thrown into the next one.
    @MainActor func testTheNextOneWavedAway() {
        let app = film(Self.show, at: 138)
        XCTAssertTrue(any(app, "player.next").waitForExistence(timeout: 12))
        press(.menu)
        XCTAssertTrue(any(app, "player.next").waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["player.end.play"].waitForExistence(timeout: 30))
        sleep(1)
        snap("end")
        XCTAssertTrue(holdsFocus(app.buttons["player.end.play"]))
        press(.select)
        XCTAssertTrue(app.buttons["player.end.play"].waitForNonExistence(timeout: 10))
    }

    @MainActor func testComments() {
        let app = film(Self.show, at: 40, ["-danmaku"])
        press(.select)
        press(.up)
        focus(app.buttons["player.danmaku"], .right)
        press(.select)
        sleep(2)
        snap("comments")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '条弹幕'")).firstMatch.waitForExistence(timeout: 10) || any(app, "player.danmaku.state").label.contains("条弹幕"))
        focus(app.buttons["player.danmaku.change"], .down)
        press(.select)
        XCTAssertTrue(app.buttons["player.danmaku.result"].firstMatch.waitForExistence(timeout: 15))
        snap("comments search")
        focus(app.buttons["player.danmaku.result"].firstMatch, .down)
        press(.select)
        XCTAssertTrue(app.buttons["player.danmaku.episode"].firstMatch.waitForExistence(timeout: 15))
        sleep(1)
        press(.down)
        press(.select)
        XCTAssertTrue(app.buttons["player.danmaku.style"].waitForExistence(timeout: 10), "back at the first card")
        sleep(1)
        focus(app.buttons["player.danmaku.style"], .down)
        press(.select)
        sleep(1)
        XCTAssertTrue(cardHasFocus(app), "the comments' style")
        press(.right, 4)
        sleep(2)
        snap("comments style")
    }

    @MainActor func testAChannel() {
        let app = launch(["-fresh", "-lab", "IPTV", "-channel", "0"])
        XCTAssertTrue(any(app, "player.bar").waitForExistence(timeout: 60))
        sleep(8)
        press(.select)
        XCTAssertTrue(app.staticTexts["player.title"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["player.title"].label, "实验一台")
        snap("channel")
        press(.menu)
        sleep(1)
        press(.up) // the next one
        sleep(6)
        press(.select)
        sleep(1)
        XCTAssertEqual(app.staticTexts["player.title"].label, "实验二台")
        press(.menu)
        sleep(1)
        press(.left) // the list over the picture
        XCTAssertTrue(app.buttons["player.channel.2"].waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertTrue(holdsFocus(app.buttons["player.channel.2"]))
        snap("channels")
        press(.down, 6) // off the air
        press(.select)
        sleep(3)
        snap("connecting")
        sleep(25)
        press(.right)
        sleep(1)
        snap("off the air")
        XCTAssertTrue(any(app, "player.nosignal").exists)
        XCTAssertTrue(any(app, "player.bar").hasFocus)
        press(.left)
        XCTAssertTrue(app.buttons["player.channel.8"].waitForExistence(timeout: 10), "one gets away from it")
        press(.menu, 3)
    }

    /// The lab's own switch, as the iPhone's tests use it.
    private func lab(_ what: String) -> Data? {
        var got: Data?
        let done = expectation(description: what)
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:18700/\(what)")!) { d, _, _ in got = d; done.fulfill() }.resume()
        wait(for: [done], timeout: 5)
        return got
    }

    /// FTP goes in the middle of a film and comes back. What was read before
    /// lies in the cache, so the app should be freshly installed.
    @MainActor func testTheServerGoesAndComesBack() throws {
        let all = lab("status").flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [[String: Any]]
        guard all?.first(where: { $0["name"] as? String == "ftp" })?["connections"] as? Int == 0 else { throw XCTSkip("someone else is on FTP") }
        addTeardownBlock { _ = self.lab("fail?proto=ftp&mode=ok") }
        let app = launch(["-fresh", "-lab", "FTP", "-play", "lab-ftp:/电影/星际穿越 (2014)/Interstellar.2014.2160p.UHD.BluRay.REMUX.HDR.HEVC.80Mbps.mkv", "-at", "200"])
        XCTAssertTrue(any(app, "player.bar").waitForExistence(timeout: 60))
        _ = lab("fail?proto=ftp&mode=slow&kbps=50000")
        sleep(6)
        _ = lab("fail?proto=ftp&mode=drop")
        XCTAssertTrue(app.staticTexts["player.problem"].waitForExistence(timeout: 120))
        XCTAssertFalse(app.staticTexts["player.problem"].label.contains("file not open"))
        sleep(1)
        snap("gone")
        XCTAssertTrue(holdsFocus(app.buttons["player.retry"]))
        _ = lab("fail?proto=ftp&mode=ok")
        press(.select)
        XCTAssertTrue(app.staticTexts["player.problem"].waitForNonExistence(timeout: 15))
        XCTAssertTrue(any(app, "player.bar").waitForExistence(timeout: 30))
        sleep(6)
        XCTAssertFalse(app.staticTexts["player.problem"].exists)
        press(.select)
        XCTAssertGreaterThan(seconds(app), 195, "goes on where it was")
        snap("back again")
    }

    /// The simulator's remote has no surface: the app moves a finger of its own.
    private func finger(_ name: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName("mpg.finger.\(name)" as CFString), nil, nil, true)
    }

    @MainActor func testAFingerOnTheRing() {
        let app = film(Self.show, at: 60, ["-finger"])
        press(.playPause)
        XCTAssertTrue(app.staticTexts["player.time"].waitForExistence(timeout: 5))
        let at = seconds(app)
        finger("tremble")
        finger("swipe")
        sleep(1)
        XCTAssertEqual(seconds(app), at, "neither is a turn")
        finger("ring")
        sleep(4)
        snap("ring")
        XCTAssertGreaterThan(seconds(app), at + 12, "two turns of ten seconds")
        XCTAssertTrue(any(app, "player.bar").hasFocus)
        press(.menu)
        sleep(1)
        XCTAssertEqual(Double(seconds(app)), Double(at), accuracy: 1, "taken back")
        finger("ringback")
        sleep(4)
        press(.select)
        sleep(2)
        press(.playPause)
        XCTAssertLessThan(seconds(app), at - 5, "the click goes there")
    }

    @MainActor func testAFingerThatRests() {
        let app = film(Self.show, at: 40, ["-finger"])
        finger("restleft")
        sleep(1)
        XCTAssertFalse(any(app, "player.hurry").exists)
        sleep(4)
        finger("rest")
        XCTAssertTrue(any(app, "player.hurry").waitForExistence(timeout: 2))
        snap("faster")
        XCTAssertTrue(any(app, "player.hurry").waitForNonExistence(timeout: 6), "lifted")
        press(.playPause)
        finger("rest")
        sleep(2)
        XCTAssertFalse(any(app, "player.hurry").exists, "paused")
    }

    /// The brightest point of the screen, 0 to 1.
    @MainActor private func brightest() -> Double {
        guard let i = XCUIScreen.main.screenshot().image.cgImage else { return 0 }
        var dots = [UInt8](repeating: 0, count: 160 * 90)
        let c = CGContext(data: &dots, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 160, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        c?.draw(i, in: CGRect(x: 0, y: 0, width: 160, height: 90))
        return Double(dots.max() ?? 0) / 255
    }

    /// How long the screen stays black from now on.
    @MainActor private func blackness(most: Double = 12) -> Double {
        let began = Date.now
        while Date.now.timeIntervalSince(began) < most { if brightest() > 0.04 { break } }
        return Date.now.timeIntervalSince(began)
    }

    /// 匹配内容: nothing is shown and then cut off, neither before the film nor after it.
    @MainActor func testBlackWhileTheDisplayChanges() {
        let app = launch(["-fresh", "-lab", "SMB", "-play", Self.show, "-at", "40", "-modeswitch", "5"])
        // Seen up to a second after it is there, and the page before it fades: of the
        // five seconds these measure about three. Without the curtain it was 0.3.
        XCTAssertTrue(any(app, "player.bar").waitForExistence(timeout: 60))
        usleep(500_000)
        XCTAssertGreaterThan(blackness(), 2.3, "until the television is ready")
        snap("film")
        sleep(3)
        press(.menu)
        usleep(300_000)
        let dark = blackness()
        XCTAssertGreaterThan(dark, 2.3, "until it is as it was")
        XCTAssertLessThan(dark, 5, "but not for ever")
        sleep(1)
        snap("page")
        XCTAssertFalse(any(app, "player.bar").exists)
    }

    @MainActor func testABrokenFile() {
        let app = launch(["-fresh", "-lab", "SMB", "-play", "lab-smb:/测试/损坏/截断的 没有 moov.mp4"])
        XCTAssertTrue(app.staticTexts["player.problem"].waitForExistence(timeout: 60))
        sleep(1)
        snap("broken")
        XCTAssertTrue(holdsFocus(app.buttons["player.retry"]))
        press(.right)
        press(.select)
        XCTAssertTrue(app.staticTexts["player.problem"].waitForNonExistence(timeout: 10))
    }
}
