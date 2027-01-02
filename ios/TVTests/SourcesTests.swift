import XCTest
@testable import MyPlayerGOTV

@MainActor
final class SourcesTests: XCTestCase {
    private func entry(_ name: String, size: Int = 0, at: Int = 0) -> API.Entry {
        var e = API.Entry()
        (e.name, e.path, e.size, e.modTime) = (name, "/" + name, size, at)
        return e
    }

    func testStopsAreLetters() {
        XCTAssertEqual(FolderStop.letter("沙丘 (2021)"), "S")
        XCTAssertEqual(FolderStop.letter("霸王别姬"), "B")
        XCTAssertEqual(FolderStop.letter("Élite"), "E")
        XCTAssertEqual(FolderStop.letter("2001太空漫游"), "#")
        XCTAssertEqual(FolderStop.letter("[字幕组] 葬送的芙莉莲"), "Z")
        XCTAssertEqual(FolderStop.letter(""), "#")
        let all = "ABCDEFGH".flatMap { c in (0..<20).map { entry("\(c) \($0)") } }
        let s = FolderStop.of(all, order: .name)
        XCTAssertEqual(s.map(\.label), "ABCDEFGH".map(String.init))
        XCTAssertEqual(s[1].id, all[20].id, "a letter leads to its first name")
        XCTAssertTrue(FolderStop.of(Array(all.prefix(40)), order: .name).isEmpty, "a short folder has none")
    }

    func testPicturesStandOnce() {
        XCTAssertEqual(EntryPanel.distinct(["", "a", "a", "", "b", "a", "c", "d", "e"], most: 4), ["a", "b", "c", "d"])
        XCTAssertEqual(EntryPanel.distinct(["a", "a", "a"], most: 4), ["a"])
        XCTAssertEqual(EntryPanel.distinct([], most: 4), [])
    }

    func testTimesHave24Hours() {
        let old = Language.shared.code
        defer { Language.shared.code = old }
        let at = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 15, minute: 57))!
        let midnight = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 0, minute: 5))!
        for l in Language.Code.allCases {
            Language.shared.code = l
            XCTAssertTrue(entry("a", at: Int(at.timeIntervalSince1970 * 1000)).date.hasSuffix("15:57"), "\(l) \(entry("a", at: Int(at.timeIntervalSince1970 * 1000)).date)")
            XCTAssertTrue(entry("a", at: Int(midnight.timeIntervalSince1970 * 1000)).date.hasSuffix("00:05"))
        }
    }

    /// All names begin alike: numbers, and never more than fit.
    func testStopsAreNumbers() {
        let s = FolderStop.of((1...1000).map { entry("第 \($0) 项.mp4") }, order: .name)
        XCTAssertEqual(s.prefix(3).map(\.label), ["1", "50", "100"])
        XCTAssertLessThanOrEqual(s.count, 22)
        let months = FolderStop.of((0..<900).map { entry("\($0)", at: 1_600_000_000_000 + $0 * 86_400_000 * 3) }, order: .date)
        XCTAssertEqual(months.count, 22)
        XCTAssertEqual(months.first?.label, "2020-09")
    }

    func testPlexGoesOnByItself() async throws {
        let login = PlexLogin(), draft = ServerDraft(ServerKind.of("Plex").draft(), isNew: true)
        var asked = 0, s = API.PlexServer()
        (s.name, s.host, s.port, s.scheme, s.token, s.online) = ("Home", "10.0.0.2", 32400, "https", "of the server", true)
        login.service = .init(start: { var p = API.PlexPin(); (p.id, p.authUrl) = (7, "https://app.plex.tv/auth#?code=x"); return p }, check: { id in
            XCTAssertEqual(id, 7)
            asked += 1
            // The app was away: one failure doesn't end it.
            if asked == 1 { throw URLError(.networkConnectionLost) }
            var a = API.PlexAccount()
            if asked == 3 { (a.token, a.username) = ("of the account", "somebody") }
            return a
        }, servers: { t in XCTAssertEqual(t, "of the account"); return [s] }, pause: .milliseconds(10))
        login.signIn(draft)
        for _ in 0..<200 where login.phase != .done { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(login.phase, .done)
        XCTAssertNil(login.page)
        XCTAssertEqual([draft.server.host, draft.server.password, draft.server.username, draft.server.scheme], ["10.0.0.2", "of the server", "somebody", "https"])
        XCTAssertEqual(draft.server.port, 0, "the usual port isn't written down")
    }

    func testPlexSaysWhatIsWrong() async throws {
        let login = PlexLogin()
        login.service = .init(start: { throw URLError(.notConnectedToInternet) })
        login.signIn(ServerDraft(ServerKind.of("Plex").draft(), isNew: true))
        for _ in 0..<100 { if case .failed = login.phase { return }; try await Task.sleep(for: .milliseconds(10)) }
        XCTFail("\(login.phase)")
    }

    func testAFailureSaysWhy() async {
        var s = ServerKind.of("SMB").draft()
        s.host = "nas.local"
        let d = ServerDraft(s, isNew: true)
        d.ask = { _ in throw Backend.Failure(message: "why") }
        let r = await d.test()
        XCTAssertEqual(r?.ok, false)
        XCTAssertEqual(d.result?.message, "why")
    }

    /// What a test said holds until something else than the name changes.
    func testAnAnswerHolds() async {
        var s = ServerKind.of("SFTP").draft()
        s.host = "nas.local"
        let d = ServerDraft(s, isNew: true)
        d.ask = { _ in var r = API.TestResult(); (r.ok, r.hostKey) = (true, "SHA256:x"); return r }
        let r = await d.test()
        XCTAssertEqual(r?.ok, true)
        XCTAssertEqual(d.server.hostKey, "SHA256:x")
        XCTAssertNotNil(d.result, "the key that came with it doesn't take it away")
        d.server.name = "NAS"
        XCTAssertNotNil(d.result)
        d.server.port = 2222
        XCTAssertNil(d.result)
    }

    /// An address without http:// or https:// leaves the switch of the form alone.
    func testAnAddressWithoutASchemeKeepsTheSwitch() async {
        let d = ServerDraft(ServerKind.of("WebDAV").draft(), isNew: true)
        d.server.host = "nas.example:5005/dav"
        await d.split()
        XCTAssertEqual([d.server.scheme, d.server.host, String(d.server.port), d.server.path], ["http", "nas.example", "5005", "/dav"])
        d.server.host = "https://nas.example/films"
        await d.split()
        XCTAssertEqual([d.server.scheme, d.server.path], ["https", "/films"])
    }

    /// A key pasted into a field of one line gets its line breaks back.
    func testAKeyInOneLine() {
        let whole = "-----BEGIN OPENSSH PRIVATE KEY-----\nQUJD\nREVG\n-----END OPENSSH PRIVATE KEY-----\n"
        XCTAssertEqual(ServerDraft.inLines(whole), whole)
        XCTAssertEqual(ServerDraft.inLines("-----BEGIN OPENSSH PRIVATE KEY----- QUJD REVG -----END OPENSSH PRIVATE KEY-----"), "-----BEGIN OPENSSH PRIVATE KEY-----\nQUJDREVG\n-----END OPENSSH PRIVATE KEY-----\n")
        XCTAssertEqual(ServerDraft.inLines("/keys/id"), "/keys/id")
    }

    /// The usual port goes with http and https, one's own stays.
    func testThePortOfAScheme() {
        let d = keep(ServerDraft(ServerKind.of("WebDAV").draft(), isNew: true))
        d.server.port = 80
        d.scheme("https", "http").wrappedValue = true
        XCTAssertEqual(d.server.port, 0); XCTAssertEqual(d.kind.defaultPort(d.server.scheme), 443)
        d.server.port = 5006
        d.scheme("https", "http").wrappedValue = false
        XCTAssertEqual(d.server.port, 5006)
    }
}
