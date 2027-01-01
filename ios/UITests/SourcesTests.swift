import XCTest

@MainActor
final class SourcesTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// Without a source the home has one button, which adds one.
    private func add(_ app: XCUIApplication) {
        app.buttons.matching(NSPredicate(format: "label IN {'添加媒体来源', 'Add Source'}")).firstMatch.appear(20)
            .tap(until: app.navigationBars.matching(NSPredicate(format: "identifier IN {'添加媒体来源', 'Add Source'}")).firstMatch)
    }

    /// Adds the lab's SMB server by hand, browses it and comes back.
    func testAddAndBrowseSMB() {
        let app = launch(["-fresh"])
        add(app)
        app.buttons["add.SMB"].found(in: app)
        snap("add-source")
        app.buttons["add.SMB"].tap()
        let host = app.textFields["server.host"].appear()
        host.tap(); host.typeText("127.0.0.1")
        app.textFields["server.port"].tap(); app.textFields["server.port"].typeText("18445")
        app.textFields["server.path"].tap(); app.textFields["server.path"].typeText("media")
        app.textFields["server.user"].tap(); app.textFields["server.user"].typeText("test")
        app.secureTextFields["server.password"].tap(); app.secureTextFields["server.password"].typeText("test123\n")
        app.descendants(matching: .any)["server.ok"].firstMatch.appear(20)
        snap("server-tested")
        app.buttons["server.save"].tap()
        let folder = app.cells.containing(NSPredicate(format: "label CONTAINS '测试'")).firstMatch.appear(20)
        snap("browse-root")
        let format = app.cells.containing(NSPredicate(format: "label CONTAINS '格式'")).firstMatch
        folder.tap(until: format)
        format.tap(until: app.cells["row.H264 AAC 1080p24.mp4"])
        snap("browse-files")
        app.navigationBars.buttons.firstMatch.tap()
    }

    func testWrongPassword() {
        let app = launch(["-fresh"])
        add(app)
        app.buttons["add.SMB"].found(in: app).settled().tap()
        let host = app.textFields["server.host"].appear()
        host.tap(); host.typeText("127.0.0.1")
        app.textFields["server.port"].tap(); app.textFields["server.port"].typeText("18445")
        app.textFields["server.user"].tap(); app.textFields["server.user"].typeText("test")
        app.secureTextFields["server.password"].tap(); app.secureTextFields["server.password"].typeText("wrong\n")
        app.descendants(matching: .any)["server.failed"].firstMatch.appear(20)
        snap("server-failed")
    }

    /// Films copied over the cable (`scripts/copy-films.sh`): their folder is
    /// offered, a film plays, after a restart too. Needs 测试片 in the app's
    /// documents: TEST_RUNNER_FILMS=1 says it is there.
    func testFilmsFromTheCable() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FILMS"] == "1", "no films in the app's folder")
        let app = launch(["-fresh", "-AppleLanguages", "(zh-Hans)"])
        add(app)
        app.buttons["add.SMB"].found(in: app)
        let folder = app.buttons["add.copied.测试片"].found(in: app).settled()
        snap("cable-1-add")
        folder.tap()
        let hdr = app.cells.containing(NSPredicate(format: "label CONTAINS 'HDR'")).firstMatch.appear(20)
        snap("cable-3-folder")
        plays(app, hdr, "cable-4-plays")
        app.terminate()
        let again = launch(["-open", "myplayergo://files", "-AppleLanguages", "(zh-Hans)"])
        again.cells["row.测试片"].appear(20).tap()
        plays(again, again.cells.containing(NSPredicate(format: "label CONTAINS 'HDR'")).firstMatch.appear(20), "cable-5-again")
    }

    /// A folder with a film in the phone's own storage, as Files shows it: a simulator lets us.
    private func folderOnThePhone() throws {
        let groups = URL(filePath: NSHomeDirectory()).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Shared/AppGroup")
        for g in (try? FileManager.default.contentsOfDirectory(at: groups, includingPropertiesForKeys: nil)) ?? [] {
            let about = NSDictionary(contentsOf: g.appending(path: ".com.apple.mobile_container_manager.metadata.plist"))
            guard about?["MCMMetadataIdentifier"] as? String == "group.com.apple.FileProvider.LocalStorage" else { continue }
            let folder = g.appending(path: "File Provider Storage/Lab Folder")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let film = folder.appending(path: "Lab Film.mp4")
            if !FileManager.default.fileExists(atPath: film.path) { try FileManager.default.copyItem(at: URL(filePath: labFolder + "/media/千项/第 1 项.mp4"), to: film) }
            return
        }
        throw XCTSkip("the phone's own storage isn't to be seen from here")
    }

    /// In the system's picker: from wherever it opens into Lab Folder.
    private func intoTheFolder(_ app: XCUIApplication) {
        let folder = app.cells.matching(NSPredicate(format: "label BEGINSWITH 'Lab Folder'")).firstMatch, film = app.cells.matching(NSPredicate(format: "label BEGINSWITH 'Lab Film'")).firstMatch
        sleep(2)
        if film.exists { return }
        if !folder.waitForExistence(timeout: 4) {
            let browse = app.buttons.matching(NSPredicate(format: "label IN {'浏览', 'Browse'}")).firstMatch
            if browse.exists { browse.tap() }
            if !folder.waitForExistence(timeout: 3) { app.cells.matching(NSPredicate(format: "label CONTAINS 'iPhone' OR label CONTAINS 'iPad'")).firstMatch.appear().tap() }
        }
        folder.appear().settled().tap()
        film.appear()
    }

    private func pickTheFolder(_ app: XCUIApplication, _ name: String) {
        intoTheFolder(app)
        snap(name + "-picker")
        app.buttons.matching(NSPredicate(format: "label IN {'打开', 'Open'}")).firstMatch.appear().settled().tap()
        let film = app.cells["row.Lab Film.mp4"]
        XCTAssertTrue(film.waitForExistence(timeout: 15), "the folder isn't open")
        XCTAssertFalse(app.descendants(matching: .any)["player.picture"].firstMatch.exists, "the folder was played")
        snap(name + "-folder")
    }

    /// 选择文件夹 adds the folder and opens it, and it is there after a restart; 打开文件 plays (issue 62).
    func testPicksAFolderOfThePhone() throws {
        try folderOnThePhone()
        var app = launch(["-fresh", "-AppleLanguages", "(zh-Hans)"])
        add(app)
        app.buttons["add.folder"].found(in: app).settled().tap()
        pickTheFolder(app, "pick")
        app.terminate()
        app = launch(["-open", "myplayergo://files", "-AppleLanguages", "(zh-Hans)"])
        app.cells["row.Lab Folder"].appear(20).tap(until: app.cells["row.Lab Film.mp4"])
        app.terminate()

        app = launch(["-fresh", "-AppleLanguages", "(zh-Hans)"])
        add(app)
        app.buttons["add.file"].found(in: app).settled().tap()
        intoTheFolder(app)
        app.cells.matching(NSPredicate(format: "label BEGINSWITH 'Lab Film'")).firstMatch.tap()
        app.descendants(matching: .any)["player.picture"].firstMatch.appear(20)
    }

    /// The same from the 欢迎页.
    func testPicksAFolderOnTheWelcomePage() throws {
        try folderOnThePhone()
        let app = launch(["-fresh", "-homeStyle", "welcome", "-AppleLanguages", "(zh-Hans)"])
        app.buttons["welcome.folder"].firstMatch.appear(30).settled().tap()
        pickTheFolder(app, "welcome-pick")
    }

    private func plays(_ app: XCUIApplication, _ folder: XCUIElement, _ name: String) {
        let film = app.cells["row.Dolby Vision P8.1 2160p.mp4"]
        folder.tap(until: film)
        film.playFromItsPage(app)
        sleep(8)
        snap(name)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '重试' OR label CONTAINS '损坏'")).firstMatch.exists, "it doesn't play")
    }
}
