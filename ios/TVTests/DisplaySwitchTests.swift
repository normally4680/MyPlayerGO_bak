import AVKit
import PlayerEngine
import XCTest
@testable import MyPlayerGOTV

/// Black while the television changes its mode, and only then.
@MainActor
final class DisplaySwitchTests: XCTestCase {
    private final class Television { var display = DisplaySwitch.Display(follows: true) }

    private func television() -> (DisplaySwitch, Television, NotificationCenter) {
        let tv = keep(Television()), center = NotificationCenter()
        return (keep(DisplaySwitch(center: center) { tv.display }), tv, center)
    }
    private func wait(_ ms: Int) async throws { try await Task.sleep(for: .milliseconds(ms)) }

    func testAChangeIsFollowedToItsEnd() async throws {
        let (d, tv, center) = television()
        XCTAssertFalse(d.isRunning)
        tv.display.isChanging = true
        // The system posts them from an object of its own.
        center.post(name: .AVDisplayManagerModeSwitchStart, object: NSObject())
        XCTAssertTrue(d.isRunning)
        try await wait(300)
        XCTAssertTrue(d.isRunning)
        center.post(name: .AVDisplayManagerModeSwitchEnd, object: NSObject())
        try await wait(300)
        XCTAssertTrue(d.isRunning, "the flag still says so")
        tv.display.isChanging = false
        try await wait(200)
        XCTAssertFalse(d.isRunning)
    }

    func testAFlagThatStaysDoesNotKeepItBlack() async throws {
        let (d, tv, center) = television()
        tv.display.isChanging = true
        center.post(name: .AVDisplayManagerModeSwitchStart, object: nil)
        center.post(name: .AVDisplayManagerModeSwitchEnd, object: nil)
        try await wait(1400)
        XCTAssertFalse(d.isRunning)
    }

    func testThePageWaitsOnlyForAChange() async throws {
        let (d, tv, center) = television()
        XCTAssertNil(d.wayOut(), "no film has asked for a mode")
        tv.display = .init(follows: false, isAsked: true)
        XCTAssertNil(d.wayOut(), "the television doesn't follow")
        tv.display = .init(follows: true, isAsked: true)
        var way = try XCTUnwrap(d.wayOut()), began = ContinuousClock.now
        await way()
        XCTAssertLessThan(began.duration(to: .now), .milliseconds(800), "nothing began")
        way = try XCTUnwrap(d.wayOut()); began = .now
        Task { try await self.wait(150); center.post(name: .AVDisplayManagerModeSwitchStart, object: nil); try await self.wait(1200); center.post(name: .AVDisplayManagerModeSwitchEnd, object: nil) }
        await way()
        XCTAssertGreaterThan(began.duration(to: .now), .milliseconds(1300))
        XCTAssertLessThan(began.duration(to: .now), .milliseconds(2200))
        way = try XCTUnwrap(d.wayOut()); began = .now
        center.post(name: .AVDisplayManagerModeSwitchStart, object: nil)
        await way()
        XCTAssertLessThan(began.duration(to: .now), .milliseconds(4600), "an end that never comes")
    }

    func testTheCurtain() {
        var c = Curtain(isClosed: true)
        c.take(.init(follows: true, isOpening: true, isLoading: true)); XCTAssertTrue(c.isClosed)
        c.take(.init(follows: true, isLoading: true, hasPicture: true)); XCTAssertTrue(c.isClosed, "the engine still waits for the television")
        c.take(.init(follows: true, isSwitching: true, hasPicture: true)); XCTAssertTrue(c.isClosed)
        c.take(.init(follows: true, hasPicture: true)); XCTAssertFalse(c.isClosed)
        c.take(.init(follows: true, isLoading: true, hasPicture: true)); XCTAssertFalse(c.isClosed, "another track of the same film")
        c.take(.init(follows: true, isSwitching: true, hasPicture: true)); XCTAssertTrue(c.isClosed)
        c.take(.init(follows: true, isOpening: true, isLoading: true)); XCTAssertTrue(c.isClosed, "the next film")
        c.take(.init(follows: true, hasProblem: true)); XCTAssertFalse(c.isClosed, "what went wrong is read")
        c.take(.init(follows: true, isOpening: true, isLoading: true)); c.take(.init(follows: true)); XCTAssertTrue(c.isClosed)
        c.take(.init(follows: true, isLate: true)); XCTAssertFalse(c.isClosed, "it plays without a picture")
        c.take(.init(follows: true, isFilm: false, isOpening: true, isLoading: true)); XCTAssertFalse(c.isClosed, "a channel says its name")
    }

    func testWithoutMatchingNothingIsDarker() {
        var c = Curtain(isClosed: false)
        for s in [Curtain.Scene(isOpening: true, isLoading: true), .init(isLoading: true), .init(hasPicture: true)] { c.take(s); XCTAssertFalse(c.isClosed) }
    }

    func testTheScreenLeavesAfterTheChange() async throws {
        let e = FakePlaybackEngine(), s = keep(PlayerSession(engine: e))
        s.isPresented = true
        s.close()
        XCTAssertFalse(s.isPresented, "at once when nothing changes")
        s.isPresented = true
        s.wayOut = { { try? await Task.sleep(for: .milliseconds(400)) } }
        s.close()
        XCTAssertTrue(s.isPresented); XCTAssertTrue(s.isLeaving); XCTAssertFalse(e.keptDisplay, "the mode is given back")
        s.close()
        XCTAssertTrue(s.isPresented, "a second press doesn't cut it short")
        try await wait(700)
        XCTAssertFalse(s.isPresented); XCTAssertFalse(s.isLeaving)
    }

    func testFromFilmToFilmTheModeStays() {
        let e = FakePlaybackEngine(), s = keep(PlayerSession(engine: e))
        s.play(path: "/dev/null", title: "Film")
        XCTAssertTrue(e.keptDisplay)
        s.play(path: "/dev/null.mp3", title: "Song")
        s.close()
        XCTAssertFalse(e.keptDisplay)
    }
}
