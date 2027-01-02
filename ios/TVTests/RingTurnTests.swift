import CoreGraphics
import PlayerEngine
import XCTest
@testable import MyPlayerGOTV

/// What a finger on the remote's surface means, from the points it gives.
@MainActor
final class RingTurnTests: XCTestCase {
    /// Round the ring, clockwise for positive turns, `seconds` for each of them.
    private func circle(_ turns: Double, from start: Double = 0, radius: Double = 0.85, seconds: Double = 4, shake: Double = 0) -> [(CGPoint, Double)] {
        let n = Int(abs(turns) * seconds * 60)
        return (0...n).map { i in
            let a = start - turns * 2 * .pi * Double(i) / Double(n), r = radius + shake * sin(Double(i) * 1.7)
            return (CGPoint(x: r * cos(a), y: r * sin(a)), Double(i) / 60)
        }
    }
    private func line(_ a: (Double, Double), _ b: (Double, Double), seconds: Double = 0.25) -> [(CGPoint, Double)] {
        let n = Int(seconds * 60)
        return (0...n).map { i in let t = Double(i) / Double(n); return (CGPoint(x: a.0 + (b.0 - a.0) * t, y: a.1 + (b.1 - a.1) * t), t * seconds) }
    }
    private func run(_ points: [(CGPoint, Double)]) -> (turns: Double, ring: RingTurn) {
        var r = RingTurn(), sum = 0.0
        for (p, t) in points { sum += r.move(to: p, at: t) }
        return (sum, r)
    }

    func testTurnsCountBothWaysAndOverAnyNumber() {
        let lost = RingTurn.start / (2 * .pi)
        for start in [0, 1, 2.5, 3.1, -2] {
            XCTAssertEqual(run(circle(1, from: start)).turns, 1 - lost, accuracy: 0.02, "clockwise from \(start)")
            XCTAssertEqual(run(circle(-1, from: start)).turns, -1 + lost, accuracy: 0.02)
        }
        XCTAssertEqual(run(circle(7.5)).turns, 7.5 - lost, accuracy: 0.05)
        XCTAssertEqual(run(circle(1, shake: 0.03)).turns, 1 - lost, accuracy: 0.05, "no finger draws a circle")
        XCTAssertEqual(run(circle(1, radius: 0.65)).turns, 1 - lost, accuracy: 0.02)
    }

    func testAQuickFingerGoesFarther() {
        XCTAssertEqual(RingTurn.weight(0.3), 1); XCTAssertEqual(RingTurn.weight(9), 3)
        XCTAssertGreaterThan(run(circle(2, seconds: 0.7)).turns, 2.5)
    }

    func testASwipeIsNoTurn() {
        let swipes: [((Double, Double), (Double, Double))] = [((-0.9, 0), (0.9, 0)), ((0.9, 0.1), (-0.9, 0)), ((0, 0.9), (0, -0.9)), ((-0.7, 0.6), (0.7, 0.6)), ((0.7, -0.6), (0.7, 0.6)),
                                                               ((0.7, -0.35), (0.7, 0.35)), ((-0.3, 0.75), (0.4, 0.75)), ((0, 0), (0.95, 0)), ((-0.8, -0.4), (0.6, 0.7))]
        for (a, b) in swipes {
            let r = run(line(a, b))
            XCTAssertEqual(r.turns, 0, "\(a) \(b)"); XCTAssertFalse(r.ring.hasTurned, "\(a) \(b)")
        }
        XCTAssertEqual(run(circle(1, radius: 0.4)).turns, 0, "a circle in the middle")
    }

    func testAPressAtTheEdgeIsNoTurn() {
        let r = run((0..<90).map { (CGPoint(x: 0.88 + 0.02 * sin(Double($0)), y: 0.06 * cos(Double($0) * 0.4)), Double($0) / 60) })
        XCTAssertEqual(r.turns, 0); XCTAssertFalse(r.ring.hasTurned)
    }

    func testIntoTheMiddleForTheClick() {
        var (_, r) = run(circle(1))
        XCTAssertEqual(r.stage, .turning)
        var moved = 0.0
        for (p, t) in line((0.85, 0), (0, 0)) { moved += abs(r.move(to: p, at: 4 + t)) }
        XCTAssertEqual(moved, 0, accuracy: 0.001); XCTAssertEqual(r.stage, .away); XCTAssertTrue(r.hasTurned, "what is left is no swipe")
    }

    // MARK: On the player

    private func playing(paused: Bool = false) async throws -> (PlayerRemote, FakePlaybackEngine) {
        let e = keep(FakePlaybackEngine())
        try await e.load(PlaybackRequest(source: .file(URL(filePath: "/dev/null")), title: "Film", startPosition: 1000))
        e.play()
        if paused { e.pause() }
        return (keep(PlayerRemote(session: keep(PlayerSession(engine: e)))), e)
    }
    private func give(_ points: [(CGPoint, Double)], to r: PlayerRemote) { for (p, t) in points { r.touched(p, at: t) } }

    func testTheRingLooksForAPlaceWhilePaused() async throws {
        let (r, e) = try await playing(paused: true)
        give(circle(2), to: r)
        // Two turns, less what it took to know: a minute each in a film of 6120 s.
        XCTAssertEqual(e.scrub?.position ?? 0, 1000 + 60 * (2 - 25.0 / 360), accuracy: 3)
        r.touched(nil)
        XCTAssertNotNil(e.scrub, "it waits for the click")
        XCTAssertTrue(r.back())
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(e.scrub); XCTAssertEqual(e.currentPosition, 1000, accuracy: 1)
        give(circle(-1), to: r); r.touched(nil)
        r.pressed(true); r.pressed(false); r.select()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertNil(e.scrub); XCTAssertTrue(e.wantsToPlay); XCTAssertEqual(e.currentPosition, 944, accuracy: 6)
    }

    func testTheRingLeavesAFilmThatPlaysAlone() async throws {
        let (r, e) = try await playing()
        give(circle(2), to: r)
        XCTAssertNil(e.scrub); XCTAssertFalse(r.holdsSwipes); XCTAssertFalse(r.holdsFocus)
    }

    func testASwipeFromTheEdgeIsHandedOn() async throws {
        let (r, _) = try await playing(paused: true)
        r.show()
        give([(CGPoint(x: -0.9, y: 0), 0)], to: r)
        XCTAssertTrue(r.holdsSwipes, "nobody knows yet")
        give([(CGPoint(x: -0.6, y: 0), 0.05)], to: r)
        XCTAssertFalse(r.holdsSwipes)
        r.touched(nil)
        give(line((0, 0), (0.66, 0)), to: r)
        XCTAssertFalse(r.holdsSwipes, "one from the middle goes on to the edge")
        r.touched(nil)
        give(circle(0.5), to: r)
        XCTAssertTrue(r.holdsSwipes); XCTAssertTrue(r.holdsFocus)
        r.pressed(true)
        XCTAssertFalse(r.holdsFocus, "a press moves the focus")
    }
}
