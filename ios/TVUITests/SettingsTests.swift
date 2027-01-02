import XCTest

/// The settings, accounts and the first start, with the remote.
final class SettingsTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    /// What was on the screen when something went wrong.
    override func record(_ issue: XCTIssue) {
        MainActor.assumeIsolated { snap("FAILED " + name.filter(\.isLetter)) }
        super.record(issue)
    }

    /// Rows further down are only made when they come into sight.
    @MainActor private func seek(_ e: XCUIElement, _ way: XCUIRemote.Button = .down, most: Int = 26, file: StaticString = #filePath, line: UInt = #line) {
        _ = e.waitForExistence(timeout: 2)
        for _ in 0..<most where !(e.exists && holdsFocus(e)) { press(way) }
        XCTAssertTrue(e.exists && holdsFocus(e), "\(e) never got the focus", file: file, line: line)
    }

    @MainActor private func open(_ page: String, _ app: XCUIApplication) {
        // It may stand above what has the focus: from there 返回 came back to.
        let row = app.buttons["settings.\(page)"], on = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        _ = row.waitForExistence(timeout: 20)
        seek(row, on.exists && on.frame.midY > row.frame.midY ? .up : .down)
        press(.select)
        sleep(1)
    }

    /// Every page: something has the focus, and 返回 comes back to its row.
    @MainActor func testEveryPage() {
        let app = launch(["-fresh", "-lab", "SMB,Jellyfin,IPTV", "-home", "-tab", "settings"])
        XCTAssertTrue(app.buttons["settings.account"].waitForExistence(timeout: 40))
        sleep(1)
        snap("root")
        func look(_ p: String) {
            open(p, app)
            sleep(1)
            snap(p)
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists, "\(p): nothing has the focus")
            press(.down, 6)
            snap(p + "-down")
            press(.menu)
            XCTAssertTrue(app.buttons["settings.\(p)"].waitForExistence(timeout: 5))
            sleep(1)
            XCTAssertTrue(holdsFocus(app.buttons["settings.\(p)"]), "\(p): back on its row")
        }
        for p in ["account", "appearance", "playback", "subtitles", "danmaku", "library", "live", "network", "data", "about"] { look(p) }
        // Two stand on the page of the subtitles.
        open("subtitles", app)
        for p in ["online", "translation"] { look(p) }
    }

    @MainActor private func type(_ text: String, into e: XCUIElement, _ app: XCUIApplication, clears: Int = 0) {
        focus(e, .down)
        press(.select)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: clears) + text)
        press(.menu)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
    }

    /// What is changed is seen at once, and is still there after the app came back.
    @MainActor func testChangesStay() {
        let app = launch(["-fresh", "-tab", "settings"])
        open("subtitles", app)
        seek(app.buttons["subtitles.size"], .down)
        press(.right, 6)
        seek(app.buttons["subtitles.color"], .down)
        press(.right, 2)
        seek(app.buttons["subtitles.opacity"], .down)
        press(.left, 4)
        sleep(1)
        snap("subtitles-fade")
        XCTAssertEqual(app.buttons["subtitles.opacity"].value as? String, "60%")
        seek(app.buttons["subtitles.background"])
        press(.select)
        sleep(1)
        snap("subtitles-large")
        XCTAssertEqual(app.buttons["subtitles.size"].value as? String, "52")
        seek(app.buttons["subtitles.second"], .down)
        sleep(1)
        snap("subtitles-second")
        press(.select)
        sleep(1)
        snap("subtitles-menu")
        press(.menu)
        sleep(1)
        press(.menu)
        sleep(1)
        seek(app.buttons["settings.playback"], .up)
        press(.select); sleep(1)
        let back = app.buttons["settings.playback.seekBackLabel"]
        seek(back, .down)
        press(.right, 8)
        XCTAssertEqual(back.value as? String, "关键帧", "the last of the steps")
        press(.left, 1)
        XCTAssertEqual(back.value as? String, "60 秒", "left goes back, not into the sidebar")
        seek(app.buttons["playback.audio"], .down)
        press(.select)
        seek(app.buttons["language.add.ja"], .down)
        press(.select)
        seek(app.buttons["language.add.en"], .up)
        press(.select)
        sleep(1)
        snap("languages")
        press(.up, 12)
        seek(app.buttons["language.en"], .down)
        press(.select)
        sleep(1)
        snap("languages-menu")
        press(.select) // 上移
        sleep(1)
        XCTAssertLessThan(app.buttons["language.en"].frame.minY, app.buttons["language.ja"].frame.minY)
        press(.menu, 2)
        sleep(4) // written, and kept
        app.terminate()
        let again = launch(["-tab", "settings"])
        open("subtitles", again)
        XCTAssertEqual(again.buttons["subtitles.size"].value as? String, "52")
        XCTAssertEqual(again.buttons["subtitles.opacity"].value as? String, "60%")
    }

    /// The language changes the page one is on.
    @MainActor func testLanguage() {
        let app = launch(["-fresh", "-tab", "settings"])
        seek(app.buttons["settings.language"], .down)
        press(.select)
        sleep(1)
        snap("language-menu")
        press(.down, 2)
        press(.select)
        sleep(2)
        XCTAssertEqual(app.buttons["settings.playback"].label, "Playback")
        XCTAssertTrue(holdsFocus(app.buttons["settings.language"]), "still on the row")
        sleep(1)
        snap("english")
        // Another one, and a language that was there before.
        for (way, times, name) in [(XCUIRemote.Button.up, 1, "播放"), (.up, 1, "播放"), (.down, 2, "Playback")] {
            press(.select)
            sleep(1)
            press(way, times)
            press(.select)
            sleep(2)
            XCTAssertEqual(app.buttons["settings.playback"].label, name)
            XCTAssertTrue(holdsFocus(app.buttons["settings.language"]), "still on the row")
        }
        for p in ["playback", "subtitles", "library", "network"] { open(p, app); sleep(1); snap("en-" + p); press(.menu); sleep(1) }
    }

    /// 返回 out of a flow: the row that opened it has the focus again.
    @MainActor func testBackFromAFlow() {
        let app = launch(["-fresh", "-tab", "settings"])
        open("account", app)
        for id in ["account.create", "account.signIn"] {
            let row = app.buttons[id]
            seek(row, id == "account.create" ? .down : .up)
            press(.select)
            XCTAssertTrue(app.buttons[id == "account.create" ? "account.save" : "sync.add.WebDAV"].waitForExistence(timeout: 10))
            sleep(1)
            press(.menu)
            sleep(2)
            XCTAssertTrue(row.exists && row.hasFocus, id)
        }
    }

    /// A first account, a second one, who is watching at the next start, and away with it.
    @MainActor func testLocalAccounts() {
        let app = launch(["-fresh", "-tab", "settings"])
        open("account", app)
        snap("account-none")
        seek(app.buttons["account.create"], .down)
        press(.select)
        sleep(1)
        snap("account-create")
        type("Anna Lab", into: app.textFields["account.name"], app, clears: 20)
        XCTAssertEqual(app.textFields["account.username"].value as? String, "Anna_Lab")
        seek(app.buttons["face.🍿"], .down)
        press(.select)
        sleep(1)
        snap("account-face")
        seek(app.buttons["account.save"], .down)
        press(.select)
        XCTAssertTrue(app.staticTexts["account.name"].waitForExistence(timeout: 10))
        sleep(1)
        snap("account-local")
        seek(app.buttons["account.add"], .down)
        press(.select)
        type("Ben", into: app.textFields["account.name"], app, clears: 20)
        seek(app.buttons["account.save"], .down)
        press(.select)
        sleep(3)
        snap("account-two")
        app.terminate()
        let again = launch(["-tab", "settings"])
        XCTAssertTrue(again.buttons["who.Anna Lab"].waitForExistence(timeout: 30))
        sleep(1)
        XCTAssertTrue(holdsFocus(again.buttons["who.Ben"]), "the one of the last time")
        snap("who")
        seek(again.buttons["who.Anna Lab"], .left)
        press(.select)
        XCTAssertTrue(again.buttons["settings.switch"].waitForExistence(timeout: 20))
        sleep(1)
        snap("who-chosen")
        // As at every start: the sidebar is open.
        closeSidebar(again)
        open("account", again)
        seek(again.buttons["account.row.Ben"], .down)
        press(.select)
        sleep(1)
        snap("account-menu")
        press(.down)
        press(.select)
        sleep(1)
        snap("account-remove")
        press(.right)
        press(.select)
        XCTAssertTrue(again.buttons["account.row.Ben"].waitForNonExistence(timeout: 15))
        sleep(1)
        snap("account-one")
    }

    /// 搜索 leads to the row itself, on whichever page it stands.
    @MainActor func testSearchLeadsToARow() {
        let app = launch(["-fresh", "-tab", "search"])
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 30))
        sleep(2)
        app.typeText("cuti")
        let hit = app.buttons["hit.粗体"]
        XCTAssertTrue(hit.waitForExistence(timeout: 15))
        sleep(1)
        snap("search-setting")
        seek(hit)
        press(.select)
        sleep(2)
        snap("search-row")
        XCTAssertTrue(holdsFocus(app.buttons["subtitles.bold"]))
        press(.down)
        sleep(2)
        XCTAssertFalse(holdsFocus(app.buttons["subtitles.bold"]), "it doesn't hold on to it")
    }

    /// The pages below the pages.
    @MainActor func testDeeperPages() {
        let app = launch(["-fresh", "-tab", "settings"])
        open("subtitles", app)
        seek(app.buttons["subtitles.font"])
        press(.select)
        sleep(2)
        press(.down, 3)
        press(.select)
        sleep(1)
        snap("fonts")
        press(.menu); sleep(1); press(.menu); sleep(1)
        open("danmaku", app)
        seek(app.buttons["danmaku.words"])
        press(.select)
        type("剧透", into: app.textFields["danmaku.word"], app)
        seek(app.buttons["danmaku.addWord"])
        press(.select)
        XCTAssertTrue(app.buttons["剧透"].waitForExistence(timeout: 5))
        sleep(1)
        snap("words")
        press(.menu); sleep(1); press(.menu); sleep(1)
        open("library", app)
        seek(app.buttons["library.sources"])
        press(.select)
        seek(app.buttons["source.bangumi"])
        press(.select)
        sleep(1)
        snap("sources-menu")
        press(.select) // 上移
        sleep(1)
        XCTAssertLessThan(app.buttons["source.bangumi"].frame.minY, app.buttons["source.tmdb"].frame.minY)
        snap("sources")
        press(.menu)
        sleep(1)
        seek(app.buttons["library.mirrors"])
        press(.select)
        type("http://127.0.0.1:9/nothing", into: app.textFields["mirrors.tmdbApi"], app)
        seek(app.buttons["mirrors.save"])
        press(.select)
        sleep(6)
        snap("mirrors-wrong")
        press(.menu); sleep(1); press(.menu); sleep(1)
        open("about", app)
        seek(app.buttons["about.repo"])
        sleep(1)
        snap("about-code")
        press(.select)
        sleep(1)
        snap("about-large")
        press(.menu)
        sleep(1)
        XCTAssertTrue(holdsFocus(app.buttons["about.repo"]))
        seek(app.buttons["about.licenses"])
        press(.select)
        sleep(1)
        snap("licenses")
        press(.down, 2)
        press(.select)
        sleep(1)
        press(.down, 2)
        snap("license")
        press(.menu); sleep(1); press(.menu); sleep(1)
        seek(app.buttons["about.guide"], .up)
        press(.select)
        XCTAssertTrue(app.buttons["guide.zh-CN"].waitForExistence(timeout: 10))
        sleep(1)
        press(.menu)
        XCTAssertTrue(app.buttons["guide.zh-CN"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["about.guide"].waitForExistence(timeout: 5), "back in the settings")
    }

    /// A local account goes to a folder of the lab, gets a password, syncs, says
    /// what went wrong, comes back, and meets itself there.
    @MainActor func testLocalAccountGoesToTheCloud() throws {
        let lab = try XCTUnwrap(ProcessInfo.processInfo.environment["LAB"]), place = URL(filePath: lab + "/media/labsync-tv"), fm = FileManager.default
        try? fm.removeItem(at: place)
        try fm.createDirectory(at: place, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: place) }
        let app = launch(["-fresh", "-lab", "WebDAV", "-tab", "settings"])
        open("account", app)
        seek(app.buttons["account.create"])
        press(.select)
        seek(app.buttons["account.save"])
        press(.select)
        seek(app.buttons["account.enable"])
        press(.select)
        sleep(1)
        snap("cloud-where")
        seek(app.buttons["sync.server.Lab WebDAV"])
        press(.select)
        seek(app.buttons["sync.folder.labsync-tv"])
        press(.select)
        XCTAssertTrue(app.buttons["sync.use"].waitForExistence(timeout: 15))
        sleep(1)
        snap("cloud-empty-folder")
        seek(app.buttons["sync.use"], .up)
        press(.select)
        XCTAssertTrue(app.buttons["account.sync"].waitForExistence(timeout: 30))
        sleep(2)
        snap("cloud-on")
        seek(app.buttons["account.password"])
        press(.select)
        sleep(1)
        snap("password")
        type("geheim7", into: app.secureTextFields["password.new"], app)
        type("geheim8", into: app.secureTextFields["password.again"], app)
        sleep(1)
        snap("password-differs")
        seek(app.secureTextFields["password.again"], .up)
        type("geheim7", into: app.secureTextFields["password.again"], app, clears: 10)
        seek(app.buttons["password.save"])
        press(.select)
        XCTAssertTrue(app.buttons["account.password"].waitForExistence(timeout: 20))
        sleep(1)
        snap("password-set")
        try fm.removeItem(at: place)
        try Data().write(to: place) // a file where the folder was
        seek(app.buttons["account.sync"], .up)
        press(.select)
        sleep(8)
        snap("sync-failed")
        try fm.removeItem(at: place)
        try fm.createDirectory(at: place, withIntermediateDirectories: false)
        press(.select)
        sleep(6)
        snap("sync-again")
        seek(app.buttons["account.stop"])
        press(.select)
        sleep(1)
        snap("stop")
        press(.right)
        press(.select)
        XCTAssertTrue(app.buttons["account.enable"].waitForExistence(timeout: 15))
        sleep(1)
        XCTAssertTrue(holdsFocus(app.buttons["account.enable"]), "on what took its place")
        press(.select)
        seek(app.buttons["sync.server.Lab WebDAV"])
        press(.select)
        seek(app.buttons["sync.folder.labsync-tv"])
        press(.select)
        seek(app.buttons["sync.use"], .up, most: 8)
        press(.select)
        XCTAssertTrue(app.buttons["account.merge"].waitForExistence(timeout: 20))
        sleep(1)
        snap("conflict")
        seek(app.buttons["account.merge"], .up)
        press(.select)
        sleep(6)
        snap("merged")
        XCTAssertTrue(app.buttons["account.sync"].waitForExistence(timeout: 20))
        // What was changed is in the cloud once the app was left.
        func cloud() -> Data { (try? fm.contentsOfDirectory(at: place, includingPropertiesForKeys: nil).first { $0.pathExtension == "json" }.map { try Data(contentsOf: $0) }) ?? Data() }
        press(.menu)
        sleep(1)
        open("playback", app)
        seek(app.buttons["playback.autoNext"])
        press(.select)
        sleep(1)
        let before = cloud()
        XCTAssertFalse(before.isEmpty)
        XCUIRemote.shared.press(.home)
        sleep(8)
        XCTAssertNotEqual(cloud(), before)
    }

    /// The shelves of the home page: their order, and which ones show.
    @MainActor func testHomeLayout() {
        let app = launch(["-fresh", "-lab", "Jellyfin,SMB", "-home", "-tab", "settings"])
        open("appearance", app)
        let films = app.buttons["home.shelf.电影"].firstMatch, first = app.buttons["home.shelf.测试片"].firstMatch
        XCTAssertTrue(films.waitForExistence(timeout: 30))
        sleep(2)
        seek(films)
        press(.select)
        sleep(1)
        snap("home-menu")
        press(.select) // 上移
        sleep(1)
        XCTAssertLessThan(films.frame.minY, first.frame.minY)
        press(.select)
        sleep(1)
        press(.down) // 下移, then 隐藏
        press(.select)
        sleep(1)
        snap("home-hidden")
        XCTAssertEqual(films.value as? String, "隐藏")
        press(.menu)
        sleep(1)
        press(.down, 12)
        sleep(1)
        snap("root-end")
    }

    /// The longer words of English on the pages with the most of them.
    /// 正在播放 comes and goes at the end of the bar: what has the focus keeps it.
    /// Here the music ends by itself on an opened page, for a channel in IPTV.
    @MainActor func testMusicLeavesTheFocusAlone() {
        let song = "lab-smb:/音乐/回环乐队/127.0.0.1 (2024)/05 再见，连接.flac" // two minutes, the last of its folder
        func begin(_ tab: String) -> XCUIApplication {
            let app = launch(["-fresh", "-lab", "SMB,IPTV", "-tab", tab, "-play", song, "-at", "50"]), title = app.staticTexts["player.title"]
            XCTAssertTrue(title.waitForExistence(timeout: 60))
            sleep(1)
            press(.menu)
            XCTAssertTrue(title.waitForNonExistence(timeout: 10))
            sleep(1)
            openSidebar(app)
            XCTAssertNotNil(sidebarRow("正在播放", app))
            // The sidebar was open behind the player since the start: on tvOS 26 not on this page's row.
            choose(tab == "settings" ? "设置" : "IPTV", app)
            snap("music-\(tab)")
            return app
        }
        var app = begin("settings")
        let over = Date.now.addingTimeInterval(75)
        open("playback", app)
        let end = app.buttons["playback.end"]
        seek(end)
        // The film's end closes the player, and the music's with it: chosen, not only the default.
        for way in [XCUIRemote.Button.down, .up] { press(.select); sleep(1); press(way); press(.select); sleep(1) }
        XCTAssertTrue(holdsFocus(end))
        sleep(UInt32(max(1, over.timeIntervalSinceNow)))
        snap("music-settings-over")
        XCTAssertTrue(holdsFocus(end), "the row has it when the music ends")
        press(.menu)
        sleep(1)
        XCTAssertTrue(holdsFocus(app.buttons["settings.playback"]))
        press(.menu)
        sleep(1)
        snap("music-settings-bar")
        openSidebar(app)
        XCTAssertNil(sidebarRow("正在播放", app), "its row went with the music")
        app.terminate()

        app = begin("live")
        let first = app.buttons["channel.实验一台"], second = app.buttons["channel.实验二台"]
        focus(first, .down, most: 4)
        focus(second, .right, most: 2)
        press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["player.bar"].firstMatch.waitForExistence(timeout: 20))
        sleep(6)
        snap("music-live-channel")
        for _ in 0..<4 where app.descendants(matching: .any)["player.bar"].firstMatch.exists { press(.menu); sleep(2) }
        snap("music-live-back")
        XCTAssertTrue(holdsFocus(second), "back on its card, though the tab is gone")
        openSidebar(app)
        XCTAssertNil(sidebarRow("正在播放", app))
    }

    @MainActor func testTraditional() {
        let app = launch(["-fresh", "-lab", "SMB,Jellyfin,IPTV", "-home", "-tab", "settings"], language: "zh-Hant")
        XCTAssertTrue(app.buttons["settings.playback"].waitForExistence(timeout: 40))
        XCTAssertTrue(app.staticTexts["設定"].firstMatch.exists)
        snap("hant-root")
        for p in ["account", "appearance", "playback", "subtitles", "danmaku", "library", "live", "network", "data"] { open(p, app); sleep(1); snap("hant-" + p); press(.menu); sleep(1) }
        open("subtitles", app)
        for p in ["online", "translation"] { open(p, app); sleep(1); snap("hant-" + p); press(.menu); sleep(1) }
    }

    @MainActor func testEnglish() {
        let app = launch(["-fresh", "-lab", "SMB,IPTV", "-tab", "settings"], language: "en")
        for p in ["account", "danmaku", "live", "data"] { open(p, app); sleep(1); snap("english-" + p); press(.menu); sleep(1) }
        open("account", app)
        seek(app.buttons["account.create"])
        press(.select)
        sleep(1)
        snap("english-create")
        seek(app.buttons["account.save"])
        press(.select)
        XCTAssertTrue(app.buttons["account.enable"].waitForExistence(timeout: 15))
        sleep(1)
        snap("english-account")
        choose("IPTV", app)
        snap("english-live")
    }
}
