import XCTest

/// 飞牛影视, against the lab's look-alike (`ios/testlab/lab.sh start online`).
final class FeiniuTests: XCTestCase {
    override func setUp() { continueAfterFailure = false; ask("/control?reset=1") }

    @discardableResult private func ask(_ path: String) -> Data { (try? Data(contentsOf: URL(string: "http://127.0.0.1:18666" + path)!)) ?? Data() }
    private func stats() -> [String: Int] { (try? JSONDecoder().decode([String: Int].self, from: ask("/stats"))) ?? [:] }
    private func has(_ t: String) -> NSPredicate { NSPredicate(format: "label CONTAINS %@", t) }

    /// Added by hand: a wrong password says so, the right one opens its home.
    @MainActor func testAdds() {
        let app = launch(["-fresh", "-lab", "none", "-AppleLanguages", "(zh-Hans)"])
        app.buttons["添加媒体来源"].firstMatch.appear(20).tap(until: app.navigationBars["添加媒体来源"])
        app.buttons["add.飞牛影视"].found(in: app)
        snap("feiniu kinds")
        app.buttons["add.飞牛影视"].tap()
        let host = app.textFields["server.host"].appear()
        host.tap(); host.typeText("127.0.0.1")
        app.textFields["server.port"].tap(); app.textFields["server.port"].typeText("18666")
        app.textFields["server.user"].tap(); app.textFields["server.user"].typeText("test")
        let password = app.secureTextFields["server.password"]
        password.tap(); password.typeText("wrong\n")
        app.descendants(matching: .any)["server.failed"].firstMatch.appear(20)
        snap("feiniu wrong password")
        password.tap(); password.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "test123\n")
        app.descendants(matching: .any)["server.ok"].firstMatch.appear(20)
        snap("feiniu tested")
        app.buttons["server.save"].tap()
        app.descendants(matching: .any).matching(has("降临")).firstMatch.appear(30)
        sleep(2)
        snap("feiniu home")
    }

    /// Its library with the orders it knows, a film played and reported, a show.
    @MainActor func testBrowsesAndPlays() {
        let app = launch(["-fresh", "-lab", "Feiniu", "-home", "-AppleLanguages", "(zh-Hans)", "-show", "lab-feiniu/电影"])
        app.buttons["wall.sort"].firstMatch.appear(40).settled().tap()
        app.buttons["评分"].firstMatch.appear()
        XCTAssertFalse(app.buttons["随机"].exists)
        snap("feiniu orders")
        app.buttons["名称"].firstMatch.tap()
        sleep(3)
        snap("feiniu wall")
        app.terminate()
        ask("/control?token=gone")
        let film = launch(["-lab", "Feiniu", "-home", "-AppleLanguages", "(zh-Hans)", "-show", "lab-feiniu/降临"])
        let play = film.buttons["detail.play"].firstMatch.appear(40)
        sleep(2)
        snap("feiniu film")
        _ = stats()
        play.settled().tap()
        sleep(14)
        snap("feiniu plays")
        let picture = film.descendants(matching: .any)["player.picture"].firstMatch
        for _ in 0..<4 where !film.buttons["player.close"].firstMatch.exists { picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap(); sleep(1) }
        film.buttons["player.close"].firstMatch.appear().tap()
        sleep(4)
        let s = stats()
        print("PROOF feiniu film", s)
        XCTAssertGreaterThan(s["reads"] ?? 0, 0)
        XCTAssertGreaterThan(s["record"] ?? 0, 0, "the place is told to the server")
    }

    @MainActor func testAShow() {
        let app = launch(["-fresh", "-lab", "Feiniu", "-home", "-AppleLanguages", "(zh-Hans)", "-show", "lab-feiniu/庆余年"])
        app.buttons["detail.play"].firstMatch.appear(40)
        sleep(2)
        snap("feiniu show")
        app.swipeUp()
        app.descendants(matching: .any).matching(has("第 2 集")).firstMatch.appear(20)
        sleep(1)
        snap("feiniu episodes")
        app.terminate()
        let home = launch(["-lab", "Feiniu", "-home", "-AppleLanguages", "(zh-Hans)"])
        home.descendants(matching: .any).matching(has("降临")).firstMatch.appear(30)
        sleep(3)
        snap("feiniu on the home page")
    }

    /// The backend can't download from it: no way in offers it, and the same
    /// places of a server it can do.
    @MainActor func testNoDownloads() {
        for (server, film, show, there) in [("Feiniu", "降临", "庆余年", false), ("Jellyfin", "星际穿越", "怪奇物语", true)] {
            let id = "lab-" + server.lowercased()
            let app = launch(["-fresh", "-lab", server, "-home", "-AppleLanguages", "(zh-Hans)", "-show", "\(id)/\(film)"])
            app.buttons["detail.play"].firstMatch.appear(40)
            sleep(2)
            snap("downloads \(server) film")
            XCTAssertEqual(app.descendants(matching: .any)["detail.download"].firstMatch.exists, there, "\(server): a film's page")
            app.terminate()
            let page = launch(["-lab", server, "-home", "-AppleLanguages", "(zh-Hans)", "-show", "\(id)/\(show)"])
            page.buttons["detail.play"].firstMatch.appear(40)
            sleep(3)
            page.buttons["detail.more"].firstMatch.appear().settled().tap()
            page.buttons["复制名称"].firstMatch.appear()
            snap("downloads \(server) show menu")
            XCTAssertEqual(page.buttons["下载本季"].exists, there, "\(server): a show's menu")
            page.terminate()
            let wall = launch(["-lab", server, "-home", "-AppleLanguages", "(zh-Hans)", "-show", "\(id)/电影"])
            wall.buttons["wall.sort"].firstMatch.appear(40)
            sleep(2)
            wall.descendants(matching: .any).matching(has(film)).firstMatch.found(in: wall).settled().press(forDuration: 1.2)
            wall.buttons["查看详情"].firstMatch.appear()
            snap("downloads \(server) card menu")
            XCTAssertEqual(wall.buttons["下载"].exists, there, "\(server): a card's menu")
            wall.terminate()
        }
    }
}
