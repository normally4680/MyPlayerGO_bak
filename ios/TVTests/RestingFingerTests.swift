import CoreGraphics
import PlayerEngine
import XCTest
@testable import MyPlayerGOTV

/// A finger that lies on the right side of the remote's surface plays faster.
@MainActor
final class RestingFingerTests: XCTestCase {
    func testAFingerThatRests() {
        func rests(_ points: [(Double, Double, Double)], at t: Double) -> Bool { var f = RestingFinger(); for p in points { _ = f.move(to: CGPoint(x: p.0, y: p.1), at: p.2) }; return f.rests(at: t) }
        XCTAssertFalse(rests([(0.7, 0, 0)], at: 0.4)); XCTAssertTrue(rests([(0.7, 0, 0)], at: 0.5))
        XCTAssertTrue(rests([(0.7, 0, 0), (0.74, 0.05, 0.3)], at: 0.5), "it hardly moved")
        XCTAssertFalse(rests([(0.6, 0, 0), (0.74, 0.05, 0.3)], at: 0.6), "it rolled: from there on")
        XCTAssertTrue(rests([(0.6, 0, 0), (0.74, 0.05, 0.3)], at: 0.8))
        XCTAssertFalse(rests([(-0.2, 0, 0), (0.3, 0, 0.05), (0.7, 0, 0.1)], at: 3), "the end of a swipe")
        XCTAssertFalse(rests([(-0.7, 0, 0)], at: 2)); XCTAssertFalse(rests([(0.1, 0.1, 0)], at: 2)); XCTAssertFalse(rests([(0.5, 0.8, 0)], at: 2), "above")
        var f = RestingFinger(); _ = f.move(to: CGPoint(x: 0.7, y: 0), at: 0); f.spend()
        XCTAssertFalse(f.rests(at: 2), "a press")
    }

    private func playing(paused: Bool = false) async throws -> (PlayerRemote, FakePlaybackEngine) {
        let e = keep(FakePlaybackEngine())
        try await e.load(PlaybackRequest(source: .file(URL(filePath: "/dev/null")), title: "Film", startPosition: 1000))
        e.play()
        if paused { e.pause() }
        return (keep(PlayerRemote(session: keep(PlayerSession(engine: e)))), e)
    }

    func testARestingFingerPlaysFasterUntilItIsLifted() async throws {
        let (r, e) = try await playing()
        let right = CGPoint(x: 0.7, y: 0)
        r.touched(right)
        XCTAssertNil(r.hurry)
        try await Task.sleep(for: .milliseconds(750))
        XCTAssertEqual(r.hurry, Preferences.shared.holdSpeed); XCTAssertEqual(e.rate, Preferences.shared.holdSpeed)
        XCTAssertTrue(r.holdsSwipes)
        r.touched(nil)
        XCTAssertNil(r.hurry); XCTAssertEqual(e.rate, 1)
        // A press ends it, and the finger that stays doesn't begin it anew.
        r.touched(right)
        try await Task.sleep(for: .milliseconds(750))
        r.pressed(true); XCTAssertNil(r.hurry); XCTAssertEqual(e.rate, 1); r.pressed(false)
        try await Task.sleep(for: .milliseconds(750))
        XCTAssertNil(r.hurry)
    }

    func testNothingIsFasterBesideTheFilm() async throws {
        let right = CGPoint(x: 0.7, y: 0)
        func hurries(_ r: PlayerRemote) async throws -> Bool { r.touched(right); try await Task.sleep(for: .milliseconds(750)); defer { r.touched(nil) }; return r.hurry != nil }
        let (still, _) = try await playing(paused: true)
        var fast = try await hurries(still); XCTAssertFalse(fast, "paused")
        let (r, e) = try await playing()
        r.show(); r.open(.audio)
        fast = try await hurries(r); XCTAssertFalse(fast, "a panel"); r.closePanels()
        r.pull(.chapters)
        fast = try await hurries(r); XCTAssertFalse(fast, "the shelf"); r.closeShelf()
        e.beginScrub()
        fast = try await hurries(r); XCTAssertFalse(fast, "the search"); await e.endScrub(commit: false)
        r.barHasFocus = false
        fast = try await hurries(r); XCTAssertFalse(fast, "a button has the focus"); r.barHasFocus = true
        fast = try await hurries(r); XCTAssertTrue(fast)
        r.touched(right); try await Task.sleep(for: .milliseconds(750)); r.open(.audio)
        XCTAssertNil(r.hurry); XCTAssertEqual(e.rate, 1, "a panel ends it")
    }
}
