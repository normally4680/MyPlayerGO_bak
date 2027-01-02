import XCTest
@testable import MyPlayerGOTV

@MainActor
final class SettingsTests: XCTestCase {
    /// Every row the search names has its words, and none that a television hasn't is found.
    func testTheIndexOfTheSettings() {
        for r in SettingsIndex.rows { for k in r.keys { XCTAssertNotNil(StringTable.shared.entries[k], k) } }
        XCTAssertFalse(SettingsIndex.missing.isEmpty, "the app says it when it starts")
        for q in ["画中画", "手势", "导出", "下载"] { XCTAssertTrue(SettingsIndex.find(q).flatMap(\.keys).allSatisfy { !SettingsIndex.missing.contains($0) }, q) }
        let badges = SettingsIndex.find("画质标签")
        XCTAssertEqual(badges.map(\.page), [.library], "it stands on another page here")
        XCTAssertEqual(SettingsIndex.find("cuti").first?.keys, ["player.subStyle.bold"])
    }

    /// What began before midnight belongs to today; what is over is gone.
    func testDaysOfAGuide() {
        let now = Date(), h = 3_600_000
        func p(_ from: Int, _ to: Int) -> API.Programme { var p = API.Programme(); (p.start, p.stop, p.title) = (now.ms + from * h, now.ms + to * h, "\(from)"); return p }
        let days = GuideDay.of([p(-3, -1), p(-30, 1), p(1, 2), p(48, 49)], from: now)
        XCTAssertEqual(days.first?.programmes.first?.title, "-30")
        XCTAssertEqual(days.flatMap(\.programmes).count, 3)
        XCTAssertGreaterThan(days.count, 1)
    }

    /// The guide begins at a full or half hour, not long ago.
    func testTheGuideBeginsBeforeNow() {
        for m in [0, 4, 6, 29, 31, 59] {
            let now = Date(timeIntervalSince1970: 1_800_000_000 + Double(m) * 60), o = GuideMeasure.origin(now)
            XCTAssertEqual(o.timeIntervalSince1970.truncatingRemainder(dividingBy: 1800), 0)
            XCTAssertTrue((300...2100).contains(now.timeIntervalSince(o)))
        }
    }

    func testOnePlaceOnOrBack() {
        var l = ["a", "b", "c"]
        l.shift(1, by: -1); XCTAssertEqual(l, ["b", "a", "c"])
        l.shift(2, by: 1); XCTAssertEqual(l, ["b", "a", "c"])
    }
}
