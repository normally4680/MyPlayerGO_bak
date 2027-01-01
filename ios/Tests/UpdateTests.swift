import XCTest
@testable import MyPlayerGO

/// 检查更新.
@MainActor
final class UpdateTests: XCTestCase {
    private struct Offline: Error {}
    private var defaults: UserDefaults!
    override func setUp() async throws { defaults = UserDefaults(suiteName: "update-test"); defaults.removePersistentDomain(forName: "update-test") }
    private func release(_ v: String) -> API.HostUpdate { var u = API.HostUpdate(); (u.version, u.notes, u.pageUrl) = (v, "notes", "https://example.invalid/" + v); return u }

    func testStates() async throws {
        var answer: Result<API.HostUpdate, Error> = .success(API.HostUpdate()), asked: [String] = []
        let u = AppUpdate(current: "0.2.4", defaults: defaults) { v in asked.append(v); try await Task.sleep(for: .milliseconds(80)); return try answer.get() }
        XCTAssertEqual(u.phase, .idle)
        XCTAssertNil(u.at)
        // Tapped again and again while it looks: asked once.
        let first = Task { await u.check() }
        try await until("it looking") { u.phase == .looking }
        await u.check(); await u.check()
        XCTAssertEqual(u.phase, .looking)
        await first.value
        XCTAssertEqual(asked, ["0.2.4"])
        XCTAssertEqual(u.phase, .latest)
        let at = try XCTUnwrap(u.at)

        answer = .failure(Offline())
        await u.check()
        XCTAssertEqual(u.phase, .failed)
        XCTAssertEqual(u.at, at, "nothing was read")

        answer = .success(release("0.3.0"))
        await u.check()
        XCTAssertEqual(u.found?.version, "0.3.0")
        XCTAssertGreaterThan(try XCTUnwrap(u.at), at)

        // After a start it is still known; not after it was installed.
        XCTAssertEqual(AppUpdate(current: "0.2.4", defaults: defaults).found?.version, "0.3.0")
        let next = AppUpdate(current: "0.3.0", defaults: defaults)
        XCTAssertNil(next.found)
        XCTAssertNotNil(next.at)
    }

    func testNotes() {
        let text = "<!-- lang:zh -->\r\n## 新功能\r\n- **字幕** 可调 `透明度`\r\n- 没有标签\r\n\r\n说明 [链接](https://example.invalid)\r\n---\r\n<!-- lang:en -->\n## Features\n* **Subtitles** Opacity"
        XCTAssertEqual(ReleaseNotes(text, english: false).pieces, [.heading("新功能"), .point("字幕", "可调 透明度"), .point("", "没有标签"), .text("说明 链接")])
        XCTAssertEqual(ReleaseNotes(text, english: true).pieces, [.heading("Features"), .point("Subtitles", "Opacity")])
        XCTAssertEqual(ReleaseNotes("One half <!-- hidden -->", english: true).pieces, [.text("One half")])
        XCTAssertTrue(ReleaseNotes("", english: true).pieces.isEmpty)
    }
}
