import XCTest

/// Albums, the page of what plays, and the music while one looks around. Needs the lab.
final class MusicTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    override func record(_ issue: XCTIssue) {
        MainActor.assumeIsolated { snap("FAILED " + name.filter(\.isLetter)) }
        super.record(issue)
    }

    @MainActor private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @MainActor func testAnAlbumPlaysOn() {
        // By the artist, as one comes there.
        let app = launch(["-fresh", "-lab", "Jellyfin", "-tab", "home", "-artist", "-page", "lab-jellyfin:回环乐队"])
        XCTAssertTrue(app.buttons["album.127.0.0.1"].waitForExistence(timeout: 90))
        sleep(1)
        if !holdsFocus(app.buttons["album.127.0.0.1"]) { press(.down) }
        press(.select)
        XCTAssertTrue(app.buttons["track.3"].waitForExistence(timeout: 20))
        sleep(1)
        snap("album")
        XCTAssertTrue(holdsFocus(app.buttons["album.play"]))
        press(.right, 3)
        snap("album tracks")
        focus(app.buttons["track.3"], .down)
        press(.select)
        XCTAssertTrue(app.staticTexts["player.title"].waitForExistence(timeout: 20))
        sleep(4)
        snap("playing")
        XCTAssertEqual(app.staticTexts["player.artist"].label, "回环乐队  127.0.0.1", "a server's song says who sings")
        XCTAssertTrue(holdsFocus(any(app, "music.play")))
        press(.up)
        XCTAssertTrue(holdsFocus(any(app, "music.line")))
        press(.right, 2)
        sleep(1)
        snap("line")
        press(.down)
        focus(any(app, "music.queue"), .right)
        press(.select)
        sleep(1)
        snap("queue")
        XCTAssertTrue(holdsFocus(app.buttons["music.queue.2"]), "the queue opens at the song that plays")
        press(.down)
        press(.select)
        sleep(3)
        let title = app.staticTexts["player.title"].label
        XCTAssertEqual(title, "慢启动")
        press(.menu) // the queue
        sleep(1)
        press(.menu) // the page
        XCTAssertTrue(app.buttons["album.play"].waitForExistence(timeout: 10))
        sleep(1)
        snap("album while it plays")
        XCTAssertTrue(app.buttons["track.4"].isSelected)
        choose("正在播放", app) // over the artist and home
        snap("tab")
        XCTAssertEqual(app.staticTexts["player.title"].label, title)
        XCTAssertTrue(holdsFocus(any(app, "music.play")) || any(app, "music.line").hasFocus)
        press(.playPause)
        sleep(1)
        XCTAssertEqual(any(app, "music.play").label, "播放")
        snap("tab paused")
    }

    /// The music library: its artists above the albums, and an album played from its menu.
    @MainActor func testTheMusicLibrary() {
        let app = launch(["-fresh", "-lab", "Jellyfin", "-tab", "files"])
        let library = app.buttons["library.音乐"]
        focus(app.buttons["server.lab-jellyfin"], .down)
        press(.select)
        XCTAssertTrue(app.buttons["hero.play"].waitForExistence(timeout: 60))
        sleep(3)
        // On the server's own page: down to its libraries, which are made as one comes there.
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.' AND hasFocus == true")).firstMatch
        for _ in 0..<6 where !row.exists { press(.down); sleep(1) }
        for _ in 0..<8 where !(library.exists && holdsFocus(library)) { press(.right) }
        XCTAssertTrue(holdsFocus(library))
        press(.select)
        let artist = app.buttons["artist.回环乐队"]
        XCTAssertTrue(artist.waitForExistence(timeout: 30))
        sleep(2)
        snap("music library")
        focus(artist, .down)
        snap("music library artist")
        press(.down)
        sleep(1)
        snap("music library albums")
        XCUIRemote.shared.press(.select, forDuration: 1.5)
        sleep(1)
        sleep(1)
        snap("album menu")
        XCTAssertTrue(any(app, "随机播放").exists)
        focus(any(app, "播放"), .down)
        press(.select)
        XCTAssertTrue(app.staticTexts["player.title"].waitForExistence(timeout: 20))
        sleep(4)
        snap("played from the menu")
        XCTAssertTrue(holdsFocus(any(app, "music.play")))
    }

    /// 返回 from the page of a song: where it was opened, and the music goes on.
    @MainActor private func leadsBack(_ app: XCUIApplication, to song: XCUIElement, _ name: String) {
        XCTAssertTrue(app.staticTexts["player.title"].waitForExistence(timeout: 30))
        sleep(4)
        snap(name)
        XCTAssertTrue(holdsFocus(any(app, "music.play")))
        XCTAssertEqual(any(app, "music.play").label, "暂停")
        press(.menu)
        XCTAssertTrue(app.staticTexts["player.title"].waitForNonExistence(timeout: 10))
        sleep(1)
        snap(name + " back")
        XCTAssertTrue(holdsFocus(song), "back on the song")
    }

    @MainActor func testASongFromAFolder() {
        let app = launch(["-fresh", "-lab", "SMB"])
        focus(app.buttons["server.lab-smb"], .down)
        press(.select)
        for f in ["音乐", "回环乐队", "127.0.0.1 (2024)"] { focus(app.buttons["folder." + f], .down, most: 30); press(.select) }
        let song = app.buttons["film.02 端口之歌.flac"]
        focus(song, .down, most: 30)
        press(.select)
        leadsBack(app, to: song, "from a folder")
        choose("正在播放", app) // up through the folders
        snap("from a folder tab")
        XCTAssertEqual(app.staticTexts["player.title"].label, "端口之歌")
        // The folder's other songs follow.
        XCTAssertTrue(holdsFocus(any(app, "music.play")), "from the sidebar to the button that matters")
        focus(any(app, "music.queue"), .right)
        press(.select)
        sleep(1)
        snap("from a folder queue")
        XCTAssertTrue(app.buttons["music.queue.4"].exists)
    }

    /// The search knows the songs of folders one has been in.
    @MainActor func testASongFromTheSearch() {
        let app = launch(["-fresh", "-lab", "Jellyfin,SMB"])
        focus(app.buttons["server.lab-smb"], .down)
        press(.select)
        for f in ["音乐", "回环乐队", "127.0.0.1 (2024)"] { focus(app.buttons["folder." + f], .down, most: 30); press(.select) }
        XCTAssertTrue(app.buttons["film.02 端口之歌.flac"].waitForExistence(timeout: 20))
        choose("搜索", app)
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 30))
        sleep(5) // the index tells of new names every few seconds
        app.typeText("端口之歌")
        let song = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hit.' AND identifier CONTAINS '端口之歌'")).firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: 30))
        sleep(3)
        snap("a song in the search")
        focus(song, .down)
        press(.select)
        leadsBack(app, to: song, "from the search")
    }

    @MainActor func testAnAlbumFromTheSearch() {
        let app = launch(["-fresh", "-lab", "Jellyfin", "-tab", "search"])
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 30))
        sleep(8)
        app.typeText("127.0.0.1")
        sleep(6)
        snap("an album typed")
        let album = app.buttons["hit.127.0.0.1"].firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 30))
        sleep(3)
        focus(album, .down)
        snap("an album in the search")
        press(.select)
        XCTAssertTrue(app.buttons["album.play"].waitForExistence(timeout: 20))
        sleep(1)
        XCTAssertTrue(holdsFocus(app.buttons["album.play"]))
        press(.menu)
        XCTAssertTrue(album.waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertTrue(holdsFocus(album))
    }

    @MainActor func testAnArtist() {
        let app = launch(["-fresh", "-lab", "Jellyfin", "-tab", "home", "-artist", "-page", "lab-jellyfin:回环乐队"])
        let album = app.buttons["album.127.0.0.1"]
        if !album.waitForExistence(timeout: 60) { snap("no artist") }
        XCTAssertTrue(album.exists)
        sleep(2)
        if !holdsFocus(app.buttons["album.127.0.0.1"]) { press(.down) }
        snap("artist")
        press(.select)
        XCTAssertTrue(app.buttons["album.play"].waitForExistence(timeout: 20))
        press(.menu)
        XCTAssertTrue(app.buttons["album.127.0.0.1"].waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertTrue(holdsFocus(app.buttons["album.127.0.0.1"]))
    }
}
