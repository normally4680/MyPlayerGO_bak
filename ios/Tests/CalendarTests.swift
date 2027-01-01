import XCTest
@testable import MyPlayerGO

/// Which shows 日历 has, and in which order.
@MainActor
final class CalendarWeekTests: XCTestCase {
    private func show(_ id: Int, _ region: String = "jp", at: Int = 0, doing: Int = 0, watching: Bool = false) -> API.CalendarItem {
        var i = API.CalendarItem()
        (i.id, i.region, i.at, i.doing, i.watching, i.weekday) = (id, region, at, doing, watching, 1)
        return i
    }

    func testRegions() {
        let all = [show(1), show(2, "cn"), show(3, "west"), show(4, "other"), show(5, ""), show(6, "cn", watching: true)]
        func left(_ hidden: [String]) -> [Int] { CalendarWeek.inRange(all, without: hidden).map(\.id) }
        XCTAssertEqual(left([]), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(left(["cn"]), [1, 3, 4, 5, 6], "what is watched stays")
        XCTAssertEqual(left(["jp", "other"]), [2, 3, 6], "nobody knows where it is from: elsewhere")
        XCTAssertEqual(left(["jp", "cn", "west", "other"]), [1, 2, 3, 4, 5, 6], "not all of them")
    }

    func testTheLastRegionStays() {
        var hidden: [String] = []
        for r in ["jp", "cn", "west"] { XCTAssertFalse(CalendarWeek.isLast(r, in: hidden)); hidden = CalendarWeek.toggled(r, in: hidden) }
        XCTAssertEqual(hidden, ["jp", "cn", "west"])
        XCTAssertTrue(CalendarWeek.isLast("other", in: hidden))
        XCTAssertEqual(CalendarWeek.toggled("other", in: hidden), hidden)
        XCTAssertEqual(CalendarWeek.toggled("cn", in: hidden), ["jp", "west"])
    }

    /// In one grid nothing moves when the clock passes a show.
    func testByTime() {
        let hour = 3_600_000, start = 1_700_000_000_000
        let l = [show(7, doing: 1), show(1, at: start + 2 * hour), show(9, at: start + hour, doing: 5), show(2, at: start + hour, doing: 5), show(3, at: start + hour, doing: 9), show(8, doing: 4)]
        for order in [l, l.reversed()] {
            for at in [0, 1, 3] {
                let p = CalendarWeek.parts(order, isToday: true, byTime: true, now: Date(timeIntervalSince1970: Double(start + at * hour + 60_000) / 1000))
                XCTAssertEqual(p.map(\.id), ["all"])
                XCTAssertEqual(p[0].items.map(\.id), [3, 2, 9, 1, 8, 7], "\(at) h later")
            }
            let p = CalendarWeek.parts(order, isToday: true, now: Date(timeIntervalSince1970: Double(start + hour + 60_000) / 1000))
            XCTAssertEqual(p.map(\.id), ["next", "aired", "unknown"], "the parts are still there")
        }
        XCTAssertTrue(CalendarWeek.parts([], isToday: true, byTime: true).isEmpty)
    }

    func testTheLayoutIsRemembered() {
        let d = UserDefaults(suiteName: "calendar-test")!
        d.removePersistentDomain(forName: "calendar-test")
        let p = Preferences(defaults: d)
        XCTAssertFalse(p.calendarByTime)
        p.calendarByTime = true
        XCTAssertTrue(Preferences(defaults: d).calendarByTime)
        p.reset()
        XCTAssertFalse(Preferences(defaults: d).calendarByTime)
    }
}
