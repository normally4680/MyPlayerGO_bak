import XCTest

/// 媒体库: servers, folders, pictures. Needs the lab (ios/testlab/lab.sh start).
final class FilesTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    /// What was on the screen when something went wrong.
    override func record(_ issue: XCTIssue) {
        MainActor.assumeIsolated { snap("FAILED " + name.filter(\.isLetter)) }
        super.record(issue)
    }

    @MainActor private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @MainActor private func type(_ text: String, into e: XCUIElement, _ app: XCUIApplication, _ way: XCUIRemote.Button = .down) {
        focus(e, way)
        press(.select)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText(text)
        press(.menu) // away with the keyboard; what was typed stays
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
        usleep(500_000)
    }

    @MainActor private func enter(_ app: XCUIApplication, _ server: String, _ folders: String...) {
        focus(app.buttons["server.\(server)"], .down)
        press(.select)
        for f in folders {
            focus(app.buttons["folder.\(f)"], .down, most: 30)
            press(.select)
        }
    }

    // MARK: Servers

    /// Address, name, password, 连接; then one of the shares.
    @MainActor func testAddsBySayingLittle() {
        let app = launch(["-fresh"])
        focus(app.buttons["kind.SMB"], .down)
        snap("empty")
        press(.select)
        XCTAssertTrue(app.textFields["server.host"].waitForExistence(timeout: 10))
        sleep(1)
        snap("editor")
        XCTAssertTrue(holdsFocus(app.textFields["server.host"]), "the first field has the focus")
        type("127.0.0.1:18445", into: app.textFields["server.host"], app)
        type("test", into: app.textFields["server.user"], app)
        type("wrong", into: app.secureTextFields["server.password"], app)
        focus(app.buttons["server.connect"], .down)
        press(.select)
        XCTAssertTrue(any(app, "server.failed").waitForExistence(timeout: 20))
        sleep(1)
        snap("refused")
        XCTAssertTrue(app.buttons["server.save"].exists, "it can be kept as it is")
        focus(app.secureTextFields["server.password"], .up)
        press(.select)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "test123")
        press(.menu)
        usleep(800_000)
        focus(app.buttons["server.connect"], .down)
        press(.select)
        XCTAssertTrue(app.buttons["folder.电影"].waitForExistence(timeout: 20))
        sleep(1)
        snap("opened")
        XCTAssertTrue(holdsFocus(app.buttons["folder.测试"]), "the new server has the focus at once")
        press(.menu)
        XCTAssertTrue(app.buttons["servers.add"].waitForExistence(timeout: 10), "back is the start, not the form")
        sleep(1)
        snap("one server")
        // After the keyboard has come a second time XCTest sees the focus nowhere; a press tells where it is.
        press(.select)
        XCTAssertTrue(app.buttons["folder.电影"].waitForExistence(timeout: 20), "the new server has the focus")
    }

    /// In plain words, and it can be put right on the same page.
    @MainActor func testSaysWhatIsWrong() {
        let app = launch(["-fresh"])
        focus(app.buttons["kind.SMB"], .down)
        focus(app.buttons["kind.WebDAV"], .right)
        press(.select)
        type("http://127.0.0.1:18080/dav", into: app.textFields["server.host"], app)
        type("test", into: app.textFields["server.user"], app)
        type("wrong", into: app.secureTextFields["server.password"], app)
        focus(app.buttons["server.connect"], .down)
        press(.select)
        let failed = any(app, "server.failed")
        XCTAssertTrue(failed.waitForExistence(timeout: 20))
        sleep(1)
        snap("wrong password")
        XCTAssertTrue(failed.label.contains("密码"), failed.label)
        XCTAssertEqual(app.textFields["server.host"].value as? String, "127.0.0.1", "a whole address is taken apart")
    }

    /// Every part of an address has a field in sight: a port that is wrong says
    /// so, the right one opens the folder; again with a certificate of its own.
    @MainActor func testAPortAndACertificate() throws {
        let app = launch(["-fresh"])
        focus(app.buttons["kind.SMB"], .down)
        focus(app.buttons["kind.WebDAV"], .right)
        press(.select)
        let port = app.textFields["server.port"], connect = app.buttons["server.connect"]
        XCTAssertTrue(port.waitForExistence(timeout: 10))
        sleep(1)
        snap("form")
        for id in ["server.port", "server.path", "server.user"] { XCTAssertLessThan(app.textFields[id].frame.maxY, 1080, id + " is in sight") }
        XCTAssertTrue(app.switches["server.https"].exists || any(app, "server.https").exists)
        type("127.0.0.1", into: app.textFields["server.host"], app)
        type("1", into: port, app)
        type("/dav", into: app.textFields["server.path"], app)
        type("test", into: app.textFields["server.user"], app)
        type("test123", into: app.secureTextFields["server.password"], app)
        focus(connect, .down)
        press(.select)
        let failed = any(app, "server.failed")
        XCTAssertTrue(failed.waitForExistence(timeout: 20))
        sleep(1)
        snap("form refused")
        XCTAssertGreaterThan(failed.label.count, 12, "says why: " + failed.label)
        print("PROOF reason", failed.label)
        focus(port, .up)
        press(.select)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText(XCUIKeyboardKey.delete.rawValue + "18080")
        press(.menu); usleep(800_000)
        focus(connect, .down)
        press(.select)
        XCTAssertTrue(app.buttons["folder.电影"].waitForExistence(timeout: 20))
        sleep(1)
        snap("form opened")
        app.terminate()

        // A TLS front of the lab's WebDAV with a certificate nobody signed.
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TLS"] != nil, "no secure server")
        let again = launch(["-fresh"])
        focus(again.buttons["kind.SMB"], .down)
        focus(again.buttons["kind.WebDAV"], .right)
        press(.select)
        type("https://127.0.0.1:18443/dav", into: again.textFields["server.host"], again)
        press(.down) // on from the address: it is taken apart
        sleep(1)
        XCTAssertEqual(again.textFields["server.host"].value as? String, "127.0.0.1")
        XCTAssertEqual(again.textFields["server.port"].value as? String, "18443")
        XCTAssertEqual(again.textFields["server.path"].value as? String, "/dav")
        type("test", into: again.textFields["server.user"], again)
        type("test123", into: again.secureTextFields["server.password"], again)
        focus(again.buttons["server.connect"], .down)
        press(.select)
        XCTAssertTrue(any(again, "server.failed").waitForExistence(timeout: 20))
        print("PROOF certificate", any(again, "server.failed").label)
        snap("certificate refused")
        focus(any(again, "server.skipTls"), .up)
        press(.select); sleep(1)
        focus(again.buttons["server.connect"], .down)
        press(.select)
        XCTAssertTrue(again.buttons["folder.电影"].waitForExistence(timeout: 20))
    }

    /// The lab's Jellyfin gives a code, the test allows it as its user does, and the server opens.
    @MainActor func testQuickConnect() async throws {
        let app = launch(["-fresh"])
        focus(app.buttons["kind.SMB"], .down)
        focus(app.buttons["kind.Jellyfin"], .down)
        press(.select)
        type("127.0.0.1", into: app.textFields["server.host"], app)
        type("18096", into: app.textFields["server.port"], app)
        focus(app.buttons["server.quick"], .down)
        press(.select)
        let code = app.staticTexts["quick.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 15))
        sleep(1)
        snap("quick code")
        let base = "http://127.0.0.1:18096", who = "MediaBrowser Client=\"lab\", Device=\"phone\", DeviceId=\"lab-quick\", Version=\"1\""
        var sign = URLRequest(url: URL(string: base + "/Users/AuthenticateByName")!)
        sign.httpMethod = "POST"; sign.setValue("application/json", forHTTPHeaderField: "Content-Type"); sign.setValue(who, forHTTPHeaderField: "Authorization")
        sign.httpBody = Data(#"{"Username":"test","Pw":"test123"}"#.utf8)
        let answer = try JSONSerialization.jsonObject(with: try await URLSession.shared.data(for: sign).0) as? [String: Any]
        var allow = URLRequest(url: URL(string: base + "/QuickConnect/Authorize?code=" + code.label)!)
        allow.httpMethod = "POST"; allow.setValue(who + ", Token=\"\(answer?["AccessToken"] as? String ?? "")\"", forHTTPHeaderField: "Authorization")
        let (_, said) = try await URLSession.shared.data(for: allow)
        XCTAssertEqual((said as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertTrue(app.buttons["hero.play"].firstMatch.waitForExistence(timeout: 40), "the server opens by itself")
        sleep(2)
        snap("quick connected")
    }

    /// The form of a kind, from the page of kinds.
    @MainActor private func form(_ kind: String) -> XCUIApplication {
        let app = launch(["-fresh"]), card = app.buttons["kind." + kind]
        focus(app.buttons["kind.SMB"], .down)
        // Four stand in a row, the fifth below.
        if kind == "FTP" { focus(card, .down, most: 1) } else { focus(card, .right, most: 5) }
        press(.select)
        XCTAssertTrue(app.textFields["server.host"].waitForExistence(timeout: 10))
        sleep(1)
        snap("form " + kind)
        return app
    }

    @MainActor private func connects(_ app: XCUIApplication, _ kind: String) {
        focus(app.buttons["server.connect"], .down, most: 20)
        press(.select)
        XCTAssertTrue(app.buttons["folder.电影"].waitForExistence(timeout: 30), kind + " opens")
        sleep(1)
        snap("opened " + kind)
    }

    /// NFS has no sign-in, but a second port and an identity.
    @MainActor func testAddsNFS() {
        let app = form("NFS")
        type("127.0.0.1", into: app.textFields["server.host"], app)
        type("12049", into: app.textFields["server.port"], app)
        type("12049", into: app.textFields["server.mountPort"], app)
        type("/media", into: app.textFields["server.path"], app)
        connects(app, "NFS")
    }

    @MainActor func testAddsFTP() {
        let app = form("FTP")
        type("127.0.0.1", into: app.textFields["server.host"], app)
        type("12021", into: app.textFields["server.port"], app)
        type("test", into: app.textFields["server.user"], app)
        type("test123", into: app.secureTextFields["server.password"], app)
        connects(app, "FTP")
    }

    /// With the password, then with a key pasted into its field in one line.
    @MainActor func testAddsSFTP() throws {
        let app = form("SFTP")
        type("sftp://127.0.0.1:12022/media", into: app.textFields["server.host"], app)
        type("test", into: app.textFields["server.user"], app)
        type("test123", into: app.secureTextFields["server.password"], app)
        connects(app, "SFTP")
        app.terminate()

        let lab = try XCTUnwrap(ProcessInfo.processInfo.environment["LAB"])
        let key = try String(contentsOf: URL(filePath: lab + "/keys/sftp_user"), encoding: .utf8).replacingOccurrences(of: "\n", with: " ")
        let again = form("SFTP")
        type("sftp://127.0.0.1:12022/media", into: again.textFields["server.host"], again)
        type("test", into: again.textFields["server.user"], again)
        type(key, into: again.secureTextFields["server.key"], again)
        XCTAssertTrue(again.secureTextFields["server.keyPassphrase"].waitForExistence(timeout: 5), "a key may have a password of its own")
        connects(again, "SFTP by key")
    }

    /// The words of the longer language have their room.
    @MainActor func testInEnglish() {
        let app = launch(["-fresh", "-lab", "Jellyfin,SMB,Nobody"], language: "en")
        XCTAssertTrue(app.buttons["server.lab-smb"].waitForExistence(timeout: 30))
        sleep(6)
        snap("en servers")
        focus(app.buttons["server.lab-smb"], .down)
        press(.right, 2)
        press(.select)
        XCTAssertTrue(app.buttons["kind.WebDAV"].waitForExistence(timeout: 10))
        focus(app.buttons["kind.SMB"], .down)
        press(.right)
        press(.select)
        XCTAssertTrue(app.buttons["server.connect"].waitForExistence(timeout: 10))
        press(.down, 5)
        sleep(1)
        snap("en editor")
        press(.menu, 2)
        focus(app.buttons["server.lab-smb"], .left)
        press(.select)
        XCTAssertTrue(app.buttons["folder.电影"].waitForExistence(timeout: 20))
        press(.up)
        for _ in 0..<5 where !holdsFocus(app.buttons["folder.more"]) { press(.right) }
        press(.select)
        sleep(1)
        snap("en folder")
    }

    @MainActor func testFindsOneNearby() {
        let app = launch(["-fresh", "-nearby", "Lab NAS|SMB|127.0.0.1|18445"])
        focus(app.buttons["nearby.Lab NAS"], .down)
        snap("nearby")
        press(.select)
        XCTAssertTrue(app.textFields["server.user"].waitForExistence(timeout: 15))
        sleep(1)
        XCTAssertTrue(holdsFocus(app.textFields["server.user"]), "the address is known: the name is next")
        snap("nearby editor")
        press(.down, 6)
        sleep(1)
        snap("more")
    }

    @MainActor func testServersPage() {
        let app = launch(["-fresh", "-lab", "Jellyfin,Emby,SMB,WebDAV,NFS"])
        XCTAssertTrue(app.buttons["server.lab-jellyfin"].waitForExistence(timeout: 30))
        sleep(6)
        snap("servers")
        focus(app.buttons["server.lab-smb"], .down)
        sleep(1)
        snap("servers focused")
        XCUIRemote.shared.press(.select, forDuration: 1.5)
        sleep(2)
        snap("server menu")
        focus(any(app, "后移"), .down)
        press(.select)
        sleep(1)
        XCTAssertGreaterThan(app.buttons["server.lab-smb"].frame.minX, app.buttons["server.lab-webdav"].frame.minX)
        snap("moved")
    }

    @MainActor func testSpeed() {
        let app = launch(["-fresh", "-lab", "SMB"])
        focus(app.buttons["server.lab-smb"], .down)
        XCUIRemote.shared.press(.select, forDuration: 1.5)
        sleep(2)
        focus(any(app, "测速"), .down)
        press(.select)
        XCTAssertTrue(app.buttons["speed.again"].waitForExistence(timeout: 10))
        sleep(9)
        snap("speed")
        XCTAssertNotEqual(app.staticTexts["speed.value"].label, "0.0")
        press(.menu)
        XCTAssertTrue(app.buttons["server.lab-smb"].waitForExistence(timeout: 10))
    }

    @MainActor func testPlex() {
        let app = launch(["-fresh", "-plex-lab"])
        focus(app.buttons["kind.Jellyfin"], .down, most: 6)
        focus(app.buttons["kind.Plex"], .right)
        press(.select)
        sleep(3)
        snap("plex code")
        let s = app.buttons["plex.server.Lab Plex"]
        XCTAssertTrue(s.waitForExistence(timeout: 20))
        sleep(1)
        snap("plex servers")
        focus(s, .up)
        press(.select)
        XCTAssertTrue(s.waitForNonExistence(timeout: 20))
        sleep(3)
        snap("plex opened")
    }

    // MARK: Folders

    @MainActor func testFolders() {
        let app = launch(["-fresh", "-lab", "SMB"])
        enter(app, "lab-smb")
        XCTAssertTrue(app.buttons["folder.电影"].waitForExistence(timeout: 20))
        sleep(2)
        snap("root")
        focus(app.buttons["folder.测试"], .down)
        press(.select)
        focus(app.buttons["folder.HDR"], .down)
        press(.select)
        let film = app.buttons["film.Dolby Vision P5 2160p.mkv"]
        XCTAssertTrue(film.waitForExistence(timeout: 20))
        sleep(4)
        XCTAssertTrue(holdsFocus(film), "the first has the focus")
        snap("films")
        XCUIRemote.shared.press(.select, forDuration: 1.5)
        sleep(2)
        snap("film menu")
        press(.menu)
        sleep(1)
        press(.up, 3)
        snap("header")
        press(.menu)
        XCTAssertTrue(app.buttons["folder.HDR"].waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertTrue(holdsFocus(app.buttons["folder.HDR"]), "back where it was")
    }

    /// A press opens the page of the film, the remote's own button plays it.
    @MainActor func testAFilmOpensOrPlays() {
        let app = launch(["-fresh", "-lab", "SMB"])
        enter(app, "lab-smb", "测试", "字幕")
        let film = app.buttons["film.多音轨多字幕.mkv"]
        focus(film, .down)
        press(.select)
        XCTAssertTrue(film.waitForNonExistence(timeout: 10))
        sleep(3)
        snap("page of a file")
        XCTAssertFalse(any(app, "player.bar").exists)
        press(.menu)
        XCTAssertTrue(film.waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertTrue(holdsFocus(film), "back where it was")
        press(.playPause)
        XCTAssertTrue(any(app, "player.bar").waitForExistence(timeout: 20))
        sleep(6)
        press(.right, 3)
        sleep(3)
        press(.menu, 2)
        XCTAssertTrue(film.waitForExistence(timeout: 10))
        sleep(2)
        snap("half seen")
    }

    @MainActor func testChoosesAShare() {
        let app = launch(["-fresh", "-more-shares", "-nearby", "Lab NAS|SMB|127.0.0.1|18445"])
        focus(app.buttons["nearby.Lab NAS"], .down)
        press(.select)
        type("test", into: app.textFields["server.user"], app)
        type("test123", into: app.secureTextFields["server.password"], app)
        focus(app.buttons["server.connect"], .down)
        press(.select)
        XCTAssertTrue(app.buttons["share.all"].waitForExistence(timeout: 20))
        sleep(1)
        snap("shares")
        let share = app.buttons.matching(NSPredicate(format: "identifier ==[c] 'share.media'")).firstMatch
        XCTAssertTrue(holdsFocus(share), "the first has the focus")
        press(.select)
        XCTAssertTrue(app.buttons["folder.电影"].waitForExistence(timeout: 20))
        press(.menu)
        XCTAssertTrue(app.buttons["servers.add"].waitForExistence(timeout: 10), "back is the start, not the form")
    }

    @MainActor func testMusicAndBadges() {
        let app = launch(["-fresh", "-lab", "SMB", "-showsFormats", "YES"])
        enter(app, "lab-smb", "音乐", "回环乐队", "127.0.0.1 (2024)")
        let song = app.buttons["film.02 端口之歌.flac"]
        XCTAssertTrue(song.waitForExistence(timeout: 20))
        sleep(3)
        snap("music")
        press(.menu, 3)
        focus(app.buttons["folder.测试"], .up)
        press(.select)
        focus(app.buttons["folder.音频"], .down)
        press(.select)
        sleep(9)
        snap("badges")
    }

    /// Looking for a name in the folder, another order, on the home page, pinned.
    @MainActor func testFilterSortAndMenu() {
        let app = launch(["-fresh", "-lab", "SMB"])
        enter(app, "lab-smb", "电影")
        XCTAssertTrue(app.buttons["folder.沙丘 (2021)"].waitForExistence(timeout: 20))
        press(.up)
        focus(app.buttons["folder.sort"], .right)
        press(.select)
        sleep(1)
        snap("sort menu")
        focus(any(app, "倒序"), .down)
        press(.select)
        sleep(2)
        snap("descending")
        focus(app.buttons["folder.more"], .right)
        press(.select)
        sleep(1)
        snap("folder menu")
        focus(any(app, "加入首页"), .down)
        press(.select)
        sleep(2)
        press(.select)
        XCTAssertTrue(any(app, "从首页移除").waitForExistence(timeout: 5))
        press(.menu)
        sleep(1)
        focus(app.textFields["folder.filter"], .left)
        press(.select)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText("2014")
        press(.menu)
        sleep(2)
        snap("filtered")
        XCTAssertFalse(app.buttons["folder.沙丘 (2021)"].exists)
        XCTAssertTrue(app.buttons["folder.星际穿越 (2014)"].exists)
    }

    /// 剧照 on the page of a film, and back to the one seen last.
    @MainActor func testStills() {
        let app = launch(["-fresh", "-lab", "Jellyfin", "-show", "lab-jellyfin/星际穿越"])
        let still = app.buttons.matching(identifier: "still").firstMatch
        XCTAssertTrue(still.waitForExistence(timeout: 60))
        for _ in 0..<8 where !holdsFocus(still) { press(.down) }
        XCTAssertTrue(holdsFocus(still))
        sleep(2)
        snap("stills")
        press(.select)
        XCTAssertTrue(any(app, "picture.shown").waitForExistence(timeout: 20))
        press(.right, 2)
        sleep(2)
        snap("a still")
        press(.menu)
        XCTAssertTrue(still.waitForExistence(timeout: 10))
        sleep(2)
        snap("back on the stills")
        let third = app.buttons.matching(identifier: "still").allElementsBoundByIndex
        XCTAssertTrue(third.contains { holdsFocus($0) } && !holdsFocus(third[0]), "the one seen last")
    }

    /// Names longer than any line.
    @MainActor func testLongNames() {
        let app = launch(["-fresh", "-lab", "SMB"])
        enter(app, "lab-smb", "剧集")
        let long = app.buttons["folder.Stranger.Things.S01.2160p.NF.WEB-DL.DDP5.1.HDR.HEVC"]
        focus(long, .down)
        sleep(3)
        snap("long folder")
        press(.select)
        sleep(6)
        snap("long files")
        press(.up)
        focus(app.buttons["folder.look"], .right)
        press(.select)
        sleep(3)
        press(.down)
        sleep(1)
        snap("long wall")
    }

    @MainActor func testPosters() {
        let app = launch(["-fresh", "-lab", "SMB"])
        enter(app, "lab-smb", "电影")
        XCTAssertTrue(app.buttons["folder.沙丘 (2021)"].waitForExistence(timeout: 20))
        sleep(4)
        snap("list")
        press(.up)
        focus(app.buttons["folder.look"], .right)
        press(.select)
        sleep(4)
        snap("wall")
        press(.down, 2)
        sleep(1)
        snap("wall focused")
        press(.up, 3)
        focus(app.buttons["folder.sort"], .right)
        press(.select)
        sleep(1)
        snap("sort")
        press(.menu)
        press(.select)
    }

    @MainActor func testThousands() {
        let app = launch(["-fresh", "-lab", "SMB"])
        enter(app, "lab-smb", "千项")
        XCTAssertTrue(app.buttons["film.第 1 项.mp4"].waitForExistence(timeout: 30))
        sleep(2)
        snap("thousand")
        XCUIRemote.shared.press(.down, forDuration: 3)
        sleep(1)
        snap("scrolled")
        press(.right)
        sleep(1)
        snap("stops")
        press(.down, 6)
        sleep(1)
        snap("stops further")
        press(.left)
        sleep(1)
        snap("from the stops")
    }

    @MainActor func testAServerThatIsAway() {
        let app = launch(["-fresh", "-lab", "SMB,Nobody"])
        XCTAssertTrue(app.buttons["server.lab-nobody"].waitForExistence(timeout: 30))
        sleep(6)
        snap("away")
        focus(app.buttons["server.lab-nobody"], .right)
        press(.select)
        XCTAssertTrue(app.buttons["folder.retry"].waitForExistence(timeout: 40))
        sleep(1)
        snap("trouble")
        focus(app.buttons["folder.edit"], .right)
        press(.select)
        XCTAssertTrue(app.buttons["server.save"].waitForExistence(timeout: 10))
        snap("edit")
    }

    // MARK: Pictures

    /// HEIC, AVIF, one that moves, and the slide show.
    @MainActor func testSlidesAndFormats() {
        let app = launch(["-fresh", "-lab", "SMB"])
        enter(app, "lab-smb", "照片", "格式 #1 + 50%")
        let first = app.buttons["picture.lies.jpg"]
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        sleep(4)
        snap("formats")
        press(.select)
        XCTAssertTrue(any(app, "picture.shown").waitForExistence(timeout: 20))
        sleep(1)
        snap("lying")
        press(.playPause)
        sleep(14)
        snap("slides")
        press(.menu) // ends the show, not the viewer
        sleep(1)
        let name = app.staticTexts["picture.title"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertNotEqual(name.label, "lies.jpg", "it went on by itself")
        snap("after the slides")
        press(.menu)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        sleep(2)
        snap("formats later")
    }

    @MainActor func testPictures() {
        let app = launch(["-fresh", "-lab", "SMB"])
        enter(app, "lab-smb", "照片", "2024 夏天")
        let first = app.buttons["picture.IMG_1001.jpg"]
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        sleep(3)
        XCTAssertTrue(holdsFocus(first))
        snap("album")
        press(.select)
        XCTAssertTrue(any(app, "picture.shown").waitForExistence(timeout: 20))
        sleep(2)
        snap("picture")
        press(.right, 2)
        sleep(1)
        XCTAssertEqual(app.staticTexts["picture.title"].label, "IMG_1003.jpg")
        press(.select)
        sleep(1)
        snap("near")
        press(.right)
        sleep(1)
        XCTAssertEqual(app.staticTexts["picture.title"].label, "IMG_1003.jpg", "near, the ring moves the picture")
        press(.menu)
        press(.down)
        sleep(1)
        snap("controls")
        XCTAssertTrue(holdsFocus(app.buttons["picture.slides"]), "the first button has the focus")
        press(.menu)
        press(.menu)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertTrue(holdsFocus(app.buttons["picture.IMG_1003.jpg"]), "the one that was seen last")
    }
}
