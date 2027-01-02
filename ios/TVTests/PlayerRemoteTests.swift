import PlayerEngine
import XCTest
@testable import MyPlayerGOTV

/// What the remote does, on a player without a film's file.
@MainActor
final class PlayerRemoteTests: XCTestCase {
    private func playing(at position: Double = 100) async throws -> (PlayerRemote, FakePlaybackEngine) {
        let e = FakePlaybackEngine()
        try await e.load(PlaybackRequest(source: .file(URL(filePath: "/dev/null")), title: "Film", startPosition: position))
        e.play()
        return (PlayerRemote(session: PlayerSession(engine: e)), e)
    }

    func testBackTakesAwayOneThingAtATime() async throws {
        let (r, _) = try await playing()
        r.show()
        r.open(.subtitles)
        r.open(.subtitleStyle)
        XCTAssertFalse(r.takesPresses, "the focus belongs to the panel")
        XCTAssertTrue(r.back()); XCTAssertEqual(r.panel, .subtitles)
        XCTAssertTrue(r.back()); XCTAssertNil(r.panel); XCTAssertTrue(r.showsControls)
        XCTAssertEqual(r.opener, .subtitles, "that button has the focus again")
        XCTAssertTrue(r.takesPresses)
        XCTAssertTrue(r.back()); XCTAssertFalse(r.showsControls)
        XCTAssertFalse(r.back(), "now the film is left")
    }

    func testUpAndDown() async throws {
        let (r, _) = try await playing()
        XCTAssertTrue(r.vertical(false), "the first press only brings the controls")
        XCTAssertTrue(r.showsControls); XCTAssertNil(r.shelf)
        XCTAssertFalse(r.vertical(true), "up is the focus's way to the buttons")
        XCTAssertTrue(r.vertical(false))
        if r.shelves.isEmpty { XCTAssertNil(r.shelf) } else { XCTAssertEqual(r.shelf, r.shelves.first); XCTAssertTrue(r.back()); XCTAssertNil(r.shelf); XCTAssertTrue(r.showsControls) }
    }

    func testQuickJumpsAddUp() async throws {
        let (r, _) = try await playing()
        let step = Double(max(1, AppModel.shared.settings.seekForwardSec))
        r.jump(.forward); r.jump(.forward); r.jump(.forward)
        XCTAssertEqual(r.jumped ?? 0, step * 3, accuracy: 0.01)
        r.jump(.back)
        XCTAssertLessThan(r.jumped ?? 0, 0, "the other way counts anew")
    }

    /// As the desktop and the iPhone have it: -1 is a keyframe. The fake film has one every two seconds.
    func testJumpsToKeyframes() async throws {
        let was = AppModel.shared.settings
        defer { AppModel.shared.settings = was }
        (AppModel.shared.settings.seekForwardSec, AppModel.shared.settings.seekBackSec) = (3, -1)
        let (r, e) = try await playing(at: 101)
        e.pause()
        r.jump(.back); r.jump(.back)
        XCTAssertEqual(r.keyframes, -2); XCTAssertNil(r.jumped)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(e.currentPosition, 98, accuracy: 0.1, "two keyframes back, one after the other")
        r.jump(.forward)
        XCTAssertEqual(r.jumped ?? 0, 3, accuracy: 0.01); XCTAssertNil(r.keyframes)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(e.currentPosition, 101, accuracy: 0.1)
    }

    /// What another device has chosen is shown as it is, and isn't written over.
    func testStepsOfOtherDevices() {
        XCTAssertEqual(SetStep.among(PlaybackSettings.jumps.map(Double.init), 7), [1, 2, 3, 5, 7, 10, 15, 20, 30, 45, 60, -1])
        XCTAssertEqual(SetStep.among([5, 10, -1], 50), [5, 10, 50, -1])
        XCTAssertEqual(SetStep.among([5, 10, -1], -1), [5, 10, -1])
    }

    /// The wheel is there for a finger while the film stands still, and goes with it.
    func testTheWheelFollowsTheFinger() async throws {
        let (r, e) = try await playing()
        r.touched(CGPoint(x: 0.8, y: 0), at: 0)
        XCTAssertNil(r.wheel, "not while it plays"); r.touched(nil)
        e.pause()
        r.touched(CGPoint(x: 0, y: 0.05), at: 1)
        XCTAssertNotNil(r.wheel, "a light touch is enough")
        r.touched(nil); XCTAssertNil(r.wheel)
        r.touched(CGPoint(x: 0.8, y: 0), at: 2)
        XCTAssertEqual(r.wheel ?? 9, 0, accuracy: 0.01)
        r.touched(CGPoint(x: 0.1, y: 0), at: 2.1)
        XCTAssertNil(r.wheel, "a swipe isn't for it"); r.touched(nil)
        // Known from UIKit alone, and not taken away while the other still sees the finger.
        r.felt(true); XCTAssertNotNil(r.wheel); r.felt(false); XCTAssertNil(r.wheel)
        r.felt(true); r.touched(CGPoint(x: 0.8, y: 0), at: 3); r.felt(false)
        XCTAssertNotNil(r.wheel); r.touched(nil); XCTAssertNil(r.wheel)
    }

    func testASearchCanBeTakenBack() async throws {
        let (r, e) = try await playing()
        r.beginSearch(.forward)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertGreaterThan(e.scrub?.position ?? 0, 100)
        XCTAssertTrue(r.back())
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(e.scrub)
        XCTAssertLessThan(e.currentPosition, 110)
    }

    func testPaceGrowsAndHasAnEnd() {
        XCTAssertLessThan(PlayerRemote.pace(held: 0.2, duration: 7200), PlayerRemote.pace(held: 2, duration: 7200))
        XCTAssertEqual(PlayerRemote.pace(held: 60, duration: 7200), 240)
        XCTAssertEqual(PlayerRemote.pace(held: 60, duration: 60), 20)
        XCTAssertEqual(PlayerRemote.ending(3600), 15)
        XCTAssertEqual(PlayerRemote.ending(50), 7.5)
    }

    func testBufferedPiecesThatTouchAreOne() {
        XCTAssertEqual(ScrubBar.joined([0...10, 10.2...20, 40...50, 45...60]), [0...20, 40...60])
        XCTAssertEqual(ScrubBar.joined([]), [])
    }
}
