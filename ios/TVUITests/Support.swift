import XCTest

extension XCTestCase {
    /// To the folder TEST_RUNNER_SHOTS (seen here as SHOTS) and into the test's results.
    @MainActor func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        if let dir = ProcessInfo.processInfo.environment["SHOTS"] {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? shot.pngRepresentation.write(to: URL(filePath: dir).appending(path: name + ".png"))
        }
        let a = XCTAttachment(screenshot: shot)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    @MainActor func launch(_ arguments: [String], language: String = "zh-Hans", environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = environment
        // A page asked for lies in 首页: the choice in the sidebar would leave it for another tab.
        let tab = arguments.contains("-tab") ? [] : ["-tab", arguments.contains("calendar") ? "calendar" : arguments.contains("-show") ? "home" : "files"]
        app.launchArguments = arguments + tab + ["-alone", "-AppleLanguages", "(\(language))"]
        app.launch()
        // The sidebar is open at the start; its choice closes it.
        // Who is watching is asked before there is one.
        if !arguments.contains("-guide"), !arguments.contains("-play"), !app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'who.'")).firstMatch.waitForExistence(timeout: 2) {
            usleep(700_000)
            // tvOS 26 doesn't open it over a page that was asked for.
            if #available(tvOS 27, *) { press(.select) } else if !arguments.contains("-show"), isInSidebar(app) { press(.select) }
            usleep(700_000)
            // A Mac with much to do is slower.
            for _ in 0..<3 where isInSidebar(app) { press(.select); usleep(900_000) }
        }
        return app
    }

    @MainActor func press(_ b: XCUIRemote.Button, _ times: Int = 1) {
        for _ in 0..<times { XCUIRemote.shared.press(b); usleep(350_000) }
    }

    /// Moves the focus one way until `e` has it.
    @MainActor func focus(_ e: XCUIElement, _ way: XCUIRemote.Button, most: Int = 14, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(e.waitForExistence(timeout: 20), "\(e) isn't there", file: file, line: line)
        for _ in 0..<most where !holdsFocus(e) { press(way) }
        XCTAssertTrue(holdsFocus(e), "\(e) never got the focus", file: file, line: line)
    }

    /// The sidebar is open: the focus is in it. Its cell has it on tvOS 27, the button in it on 26.
    @MainActor func isInSidebar(_ app: XCUIApplication) -> Bool {
        let c = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        return c.exists && c.frame.minX < 55 && c.frame.width < 420
    }
    @MainActor func sidebarRow(_ name: String, _ app: XCUIApplication) -> XCUIElement? {
        app.buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex.first { $0.frame.minX < 79 && $0.frame.width < 420 }
    }
    /// 返回 until it opens, as one does.
    @MainActor func openSidebar(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<8 where !isInSidebar(app) { press(.menu); usleep(900_000) }
        XCTAssertTrue(isInSidebar(app), "the sidebar doesn't open", file: file, line: line)
    }
    /// Its choice closes it.
    @MainActor func closeSidebar(_ app: XCUIApplication) { if isInSidebar(app) { press(.select); usleep(900_000) } }
    @MainActor func choose(_ name: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        openSidebar(app, file: file, line: line)
        guard let row = sidebarRow(name, app) else { return XCTFail("\(name) isn't in the sidebar", file: file, line: line) }
        for _ in 0..<14 {
            let at = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch.frame.midY, to = row.frame.midY
            if abs(at - to) < 20 { break }
            press(at < to ? .down : .up)
        }
        press(.select); sleep(2)
    }

    /// The row of a list or the glass around a menu's icon has it, not the button in it.
    @MainActor func holdsFocus(_ e: XCUIElement) -> Bool {
        // What a lazy page hasn't made yet can't be asked.
        guard e.exists else { return false }
        if e.hasFocus { return true }
        let has = XCUIApplication().descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        guard has.exists else { return false }
        return has.frame.height < 300 && has.frame.contains(CGPoint(x: e.frame.midX, y: e.frame.midY))
    }

    /// The app's data folder, beside the one of these tests: a simulator lets us.
    func containerOfTheApp(_ id: String = "io.github.whitebr1ck.myplayergo.tv") throws -> URL {
        let all = URL(filePath: NSHomeDirectory()).deletingLastPathComponent()
        for d in try FileManager.default.contentsOfDirectory(at: all, includingPropertiesForKeys: nil) {
            let m = NSDictionary(contentsOf: d.appending(path: ".com.apple.mobile_container_manager.metadata.plist"))
            if m?["MCMMetadataIdentifier"] as? String == id { return d }
        }
        throw XCTSkip("the app's folder isn't to be seen from here")
    }
}
