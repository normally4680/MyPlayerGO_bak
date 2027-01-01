import XCTest

/// 设置 › 关于 › 检查更新, against a list of releases of the test's own.
final class UpdateTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private final class Feed: @unchecked Sendable { var status = 200, body = "[]" }
    private func release(_ v: String, _ file: String) -> String {
        #"{"tag_name":"v\#(v)","published_at":"2026-12-30T00:00:00Z","html_url":"https://example.invalid/v\#(v)","body":"<!-- lang:zh -->\n## 新功能\n- **日历** 可以按地区显示\n- **字幕** 修复了显示位置\n\n## 改进与修复\n- 更快地打开大文件夹\n<!-- lang:en -->\n## Features\n- **Calendar** Regions","assets":[{"name":"\#(file)"}]}"#
    }

    @MainActor func testLooks() async throws {
        let feed = Feed()
        // Slow enough to see it look.
        let server = try await TinyServer { p in p.hasPrefix("/releases") ? { sleep(3); return .init(status: feed.status, body: Data(feed.body.utf8)) }() : nil }
        let desktop = release("99.0.0", "MyPlayerGO-99.0.0-windows-x64-setup.exe")
        feed.body = "[\(desktop)]"
        let app = XCUIApplication()
        app.launchArguments = ["-fresh", "-lab", "none", "-AppleLanguages", "(zh-Hans)", "-open", "myplayergo://settings/about"]
        app.launchEnvironment["MPG_UPDATE_FEED"] = "http://127.0.0.1:\(server.port)/releases"
        app.launch()
        let check = app.buttons["update.check"].firstMatch.appear(30)
        XCTAssertFalse(app.descendants(matching: .any)["update.last"].exists)
        check.settled().tap()
        XCTAssertFalse(check.isEnabled)
        check.tap()
        sleep(1)
        snap("update looking")
        // The newest one is for computers.
        app.staticTexts["已是最新版本"].firstMatch.appear(15)
        app.descendants(matching: .any)["update.last"].firstMatch.appear()
        XCTAssertEqual(server.asked.count, 1)
        sleep(1)
        snap("update latest")

        feed.status = 403
        check.tap()
        app.staticTexts["暂时无法检查更新"].firstMatch.appear(15)
        sleep(1)
        snap("update failed")

        feed.status = 200
        feed.body = "[\(desktop),\(release("98.0.0", "MyPlayerGO-98.0.0-ios-arm64-unsigned.ipa"))]"
        check.tap()
        let notes = app.buttons["update.notes"].firstMatch.appear(15)
        XCTAssertTrue(notes.label.contains("98.0.0"), notes.label)
        XCTAssertTrue(app.descendants(matching: .any)["update.page"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["暂时无法检查更新"].exists)
        sleep(1)
        snap("update found")
        notes.settled().tap()
        app.staticTexts["可以按地区显示"].firstMatch.appear()
        sleep(1)
        snap("update notes")
    }
}
