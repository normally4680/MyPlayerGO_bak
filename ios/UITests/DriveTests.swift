import XCTest

/// 网盘 on the phone, against the lab's look-alike of the services
/// (`ios/testlab/lab.sh start drives`).
final class DriveTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    override func tearDown() { lab("life=0s&rate=60&confirm=1") }

    @discardableResult private func ask(_ path: String) -> Data { (try? Data(contentsOf: URL(string: "http://127.0.0.1:18099" + path)!)) ?? Data() }
    private func lab(_ what: String) { ask("/control?" + what) }
    private func stats() -> [String: Int] { (try? JSONDecoder().decode([String: Int].self, from: ask("/stats"))) ?? [:] }

    /// An iPad begins with the code, which a phone reads; the page is beside it.
    @MainActor private func onItsPage(_ app: XCUIApplication) {
        if UIDevice.current.userInterfaceIdiom == .pad { app.buttons["手机号登录"].firstMatch.appear(20).settled().tap() }
    }

    /// On the drive's page: the ticket it posts signs in, and the drive opens.
    @MainActor func testSignsInOnThePageAndPlays() {
        let app = launch(["-fresh", "-lab", "网盘", "-AppleLanguages", "(zh-Hans)"])
        app.buttons["添加媒体来源"].firstMatch.appear(20).tap(until: app.navigationBars["添加媒体来源"])
        let quark = app.buttons["add.quark"]
        quark.found(in: app)
        snap("drives")
        quark.tap()
        onItsPage(app)
        let go = app.webViews.buttons["登录"]
        go.appear(20)
        sleep(1)
        snap("drive page")
        go.tap()
        func folder(_ n: String) -> XCUIElement { app.cells.containing(NSPredicate(format: "label CONTAINS %@", n)).firstMatch }
        folder("测试").appear(30)
        sleep(1)
        snap("drive opened")
        folder("测试").tap(until: folder("字幕"))
        folder("字幕").tap(until: app.cells["row.多音轨多字幕.mkv"])
        app.cells["row.多音轨多字幕.mkv"].tap()
        _ = stats()
        app.buttons["detail.play"].firstMatch.appear(20).tap()
        sleep(9)
        snap("drive film")
        let s = stats()
        print("PROOF drive film", s)
        XCTAssertGreaterThan(s["bytes"] ?? 0, 4_000_000)
        XCTAssertLessThanOrEqual(s["peak"] ?? 99, 4)
        XCTAssertLessThanOrEqual(s["reads"] ?? 99, 12)
    }

    /// By a code, for UC; then its name, and signing in to it again.
    @MainActor func testCodeNameAndAgain() {
        lab("confirm=0")
        let app = launch(["-fresh", "-lab", "网盘", "-AppleLanguages", "(zh-Hans)"])
        app.buttons["添加媒体来源"].firstMatch.appear(20).tap(until: app.navigationBars["添加媒体来源"])
        let uc = app.buttons["add.uc"]
        uc.found(in: app)
        uc.tap()
        app.buttons["扫码登录"].firstMatch.appear(10).tap()
        app.descendants(matching: .any)["drive.qr"].firstMatch.appear(20)
        sleep(1)
        snap("drive code")
        lab("confirm=1")
        app.cells.containing(NSPredicate(format: "label CONTAINS '测试'")).firstMatch.appear(30)
        sleep(1)
        snap("uc opened")
    }

    @MainActor private func folder(_ app: XCUIApplication, _ n: String) -> XCUIElement { app.cells.containing(NSPredicate(format: "label CONTAINS %@", n)).firstMatch }
    @MainActor private func open(_ app: XCUIApplication, _ folders: String...) {
        let drive = folder(app, "夸克网盘")
        if !drive.waitForExistence(timeout: 30) { snap("no drive") }
        drive.appear().tap(until: folder(app, "测试"))
        for (n, f) in folders.enumerated() where n + 1 < folders.count { folder(app, f).tap(until: folder(app, folders[n + 1])) }
    }

    /// Signed out by the drive: it says so, and leads back in.
    @MainActor func testTheSignInEnds() {
        let app = launch(["-fresh", "-lab", "Quark", "-open", "myplayergo://files", "-AppleLanguages", "(zh-Hans)"])
        open(app, "测试", "字幕")
        lab("out=1&confirm=0")
        sleep(21)
        folder(app, "字幕").tap()
        let again = app.buttons["重新登录"].firstMatch.appear(20)
        sleep(1)
        snap("drive signed out")
        again.tap()
        onItsPage(app)
        app.webViews.buttons["登录"].appear(20)
        sleep(1)
        snap("drive again")
        app.webViews.buttons["登录"].tap()
        app.cells["row.多音轨多字幕.mkv"].appear(30)
        snap("drive back")
    }

    /// Away from the app while the link runs out and the connections break.
    @MainActor func testComesBackFromTheBackground() {
        let app = launch(["-fresh", "-lab", "Quark", "-open", "myplayergo://files", "-AppleLanguages", "(zh-Hans)"])
        open(app, "测试", "字幕")
        folder(app, "字幕").tap(until: app.cells["row.多音轨多字幕.mkv"])
        lab("rate=1.5")
        app.cells["row.多音轨多字幕.mkv"].tap()
        app.buttons["detail.play"].firstMatch.appear(20).tap()
        sleep(8)
        XCUIDevice.shared.press(.home)
        lab("life=1s")
        sleep(3)
        lab("cut=1")
        sleep(8)
        app.activate()
        let picture = app.descendants(matching: .any)["player.picture"].firstMatch.appear()
        sleep(1)
        let play = app.buttons["player.play"].firstMatch
        for _ in 0..<4 where !play.isHittable { picture.tap(); sleep(1) }
        if play.label == "播放" { play.tap() }
        sleep(12)
        let a = XCUIScreen.main.screenshot().pngRepresentation
        sleep(2)
        XCTAssertNotEqual(a, XCUIScreen.main.screenshot().pngRepresentation, "the picture moves")
        snap("drive after the background")
        XCTAssertGreaterThan(stats()["links"] ?? 0, 1)
    }

    /// A copy on the phone, and a folder on the home page with its posters.
    @MainActor func testDownloadsAndHome() {
        let app = launch(["-fresh", "-lab", "Quark", "-open", "myplayergo://files", "-AppleLanguages", "(zh-Hans)"])
        open(app, "测试", "字幕")
        folder(app, "字幕").tap(until: app.cells["row.多音轨多字幕.mkv"])
        app.cells["row.多音轨多字幕.mkv"].settled().press(forDuration: 1.1)
        app.buttons["下载"].firstMatch.appear().tap()
        sleep(6)
        app.navigationBars.buttons.firstMatch.tap()
        folder(app, "字幕").appear()
        app.navigationBars.buttons.firstMatch.tap()
        folder(app, "电影").appear().press(forDuration: 1.1)
        // Not the tab of an iPad, which is called 主页 too.
        app.buttons.matching(NSPredicate(format: "label CONTAINS '主页' AND label != '主页' OR label CONTAINS '首页'")).firstMatch.appear().tap()
        sleep(25)
        app.terminate()
        let again = launch(["-lab", "网盘", "-open", "myplayergo://downloads", "-AppleLanguages", "(zh-Hans)"])
        again.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'download.'")).firstMatch.appear(20)
        sleep(1)
        snap("drive downloaded")
        again.terminate()
        let home = launch(["-lab", "网盘", "-AppleLanguages", "(zh-Hans)"])
        sleep(15)
        snap("drive home")
        XCTAssertTrue(home.staticTexts["电影"].firstMatch.exists)
    }

    /// 百度 on its page, which leads to an address that is the ticket.
    @MainActor func testBaidu() {
        let app = launch(["-fresh", "-lab", "网盘", "-AppleLanguages", "(zh-Hans)"])
        app.buttons["添加媒体来源"].firstMatch.appear(20).tap(until: app.navigationBars["添加媒体来源"])
        app.buttons["add.baidu"].found(in: app).tap()
        let yes = app.webViews.buttons["授权"].appear(20)
        sleep(1)
        snap("baidu page")
        yes.tap()
        folder(app, "测试").appear(30).tap(until: folder(app, "字幕"))
        folder(app, "字幕").tap(until: app.cells["row.多音轨多字幕.mkv"])
        app.cells["row.多音轨多字幕.mkv"].tap()
        _ = stats()
        app.buttons["detail.play"].firstMatch.appear(20).tap()
        sleep(9)
        snap("baidu film")
        let s = stats()
        print("PROOF baidu film", s)
        XCTAssertGreaterThan(s["bytes"] ?? 0, 4_000_000)
        XCTAssertLessThanOrEqual(s["peak"] ?? 99, 4)
    }

    /// 迅雷 by its app, which may read the code out of the photos.
    @MainActor func testThunder() {
        lab("confirm=0")
        let app = launch(["-fresh", "-lab", "网盘", "-AppleLanguages", "(zh-Hans)"])
        app.buttons["添加媒体来源"].firstMatch.appear(20).tap(until: app.navigationBars["添加媒体来源"])
        app.buttons["add.thunder"].found(in: app).tap()
        app.descendants(matching: .any)["drive.qr"].firstMatch.appear(20)
        // Only where there may be no other screen to scan it from.
        XCTAssertEqual(app.buttons["drive.save"].exists, UIDevice.current.userInterfaceIdiom == .phone)
        sleep(1)
        snap("thunder code")
        lab("confirm=1")
        plays(app, "thunder")
    }

    @MainActor func test115() { byCode("115") }
    @MainActor func testPan123() { byCode("pan123") }
    @MainActor func testTianyi() { byCode("tianyi") }
    /// 阿里 lets one connection read, and refuses the second.
    @MainActor func testAliyun() {
        byCode("aliyun")
        let app = XCUIApplication(), picture = app.descendants(matching: .any)["player.picture"].firstMatch
        // A jump and back: each wants a connection elsewhere.
        for x in [0.85, 0.15] { picture.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.4)).doubleTap(); sleep(3) }
        let a = XCUIScreen.main.screenshot().pngRepresentation
        sleep(2)
        XCTAssertNotEqual(a, XCUIScreen.main.screenshot().pngRepresentation, "the picture moves")
        snap("aliyun after jumps")
        print("PROOF aliyun jumps", stats())
    }

    @MainActor private func byCode(_ kind: String) {
        lab("confirm=0")
        let app = launch(["-fresh", "-lab", "网盘", "-AppleLanguages", "(zh-Hans)"])
        app.buttons["添加媒体来源"].firstMatch.appear(20).tap(until: app.navigationBars["添加媒体来源"])
        app.buttons["add." + kind].found(in: app).tap()
        app.descendants(matching: .any)["drive.qr"].firstMatch.appear(20)
        sleep(1)
        snap(kind + " code")
        lab("confirm=1")
        plays(app, kind)
    }

    /// PikPak: its code is a page, opened here.
    @MainActor func testPikPak() {
        lab("confirm=0")
        let app = launch(["-fresh", "-lab", "网盘", "-AppleLanguages", "(zh-Hans)"])
        app.buttons["添加媒体来源"].firstMatch.appear(20).tap(until: app.navigationBars["添加媒体来源"])
        app.buttons["add.pikpak"].found(in: app).tap()
        app.buttons["drive.open"].appear(20)
        sleep(1)
        snap("pikpak code")
        app.buttons["drive.open"].tap()
        let yes = app.webViews.buttons["确认登录"].appear(20)
        sleep(1)
        snap("pikpak page")
        yes.tap()
        plays(app, "pikpak")
    }

    /// A film of the drive that has just been opened.
    @MainActor private func plays(_ app: XCUIApplication, _ name: String) {
        folder(app, "测试").appear(30)
        XCTAssertFalse(app.webViews.firstMatch.exists)
        folder(app, "测试").tap(until: app.cells["row.字幕"])
        // The covers of the folders beside it mustn't keep it waiting.
        app.cells["row.字幕"].settled().tap()
        let began = Date.now
        app.cells["row.多音轨多字幕.mkv"].appear(15)
        let took = Date.now.timeIntervalSince(began)
        print("PROOF \(name) folder opened after", String(format: "%.1f s", took))
        XCTAssertLessThan(took, 4)
        app.cells["row.多音轨多字幕.mkv"].settled().tap()
        _ = stats()
        app.buttons["detail.play"].firstMatch.appear(20).tap()
        sleep(9)
        snap(name + " film")
        let s = stats()
        print("PROOF", name, "film", s)
        XCTAssertGreaterThan(s["bytes"] ?? 0, 4_000_000)
        XCTAssertLessThanOrEqual(s["peak"] ?? 99, 4)
    }

    /// The code of `DriveTests/testByThePhone` of the television.
    @MainActor func testSignsInForTheTelevision() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PHONE"] == "1", "needs the television beside it")
        var code = ""
        for _ in 0..<120 where code.isEmpty { code = (try? String(contentsOfFile: "/tmp/mpg-tv-code.txt", encoding: .utf8)) ?? ""; sleep(1) }
        let app = launch(["-fresh", "-lab", "网盘", "-open", code, "-AppleLanguages", "(zh-Hans)"])
        let yes = app.buttons["tv.agree"].appear(30)
        sleep(1)
        snap("tv asks")
        yes.tap()
        app.webViews.buttons["授权"].appear(20)
        sleep(1)
        snap("tv page")
        app.webViews.buttons["授权"].tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForNonExistence(timeout: 20))
        sleep(1)
        snap("tv done")
        XCTAssertFalse(app.staticTexts["百度网盘"].exists, "nothing of it stays on the phone")
    }
}
