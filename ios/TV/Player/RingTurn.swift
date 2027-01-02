import CoreGraphics
import Foundation

/// A finger that goes round the outer ring of the remote. Points are absolute:
/// the middle is 0, the edge 1, y upwards. Knows nothing of the player.
struct RingTurn: Equatable {
    enum Stage: Equatable {
        /// No finger, or one in the middle: that swipes.
        case away
        /// On the ring; it may still become a swipe or a press.
        case deciding
        case turning
        /// A swipe that began at the edge. It stays one until the finger is lifted.
        case refused
    }

    /// The ring, and how far in a turning finger may slip.
    static let rim = 0.58, slip = 0.45
    /// So much of an arc makes a turn: 25°.
    static let start = 25 * Double.pi / 180
    /// A finger on the ring keeps its distance from the middle, a swipe doesn't.
    static let drift = 0.14
    /// Turns a second up to which a turn counts as itself, and the most it counts.
    static let calm = 0.5, most = 3.0

    private(set) var stage = Stage.away
    /// It has turned since it came down: what is left of the touch is no swipe.
    private(set) var hasTurned = false
    /// It came down on the ring. One that comes from the middle is a swipe until it turns.
    private(set) var landedOnRing: Bool?
    private var path: [CGPoint] = []
    private var sum = 0.0
    private var last: (angle: Double, time: Double) = (0, 0)
    private var speed = 0.0

    static func == (a: RingTurn, b: RingTurn) -> Bool { a.stage == b.stage && a.sum == b.sum && a.last == b.last }

    /// It has gone some way on the ring already.
    var isMoving: Bool { stage == .turning || stage == .deciding && abs(sum) > 0.06 }

    /// Turns since the point before, clockwise positive, more for a quick finger.
    mutating func move(to p: CGPoint, at time: Double) -> Double {
        let r = hypot(p.x, p.y), angle = atan2(p.y, p.x)
        switch stage {
        case .refused: return 0
        case .away:
            if landedOnRing == nil { landedOnRing = r >= Self.rim }
            guard r >= Self.rim else { return 0 }
            (stage, path, sum, speed, last) = (.deciding, [p], 0, 0, (angle, time))
            return 0
        case .deciding:
            if r < Self.rim || abs(r - hypot(path[0].x, path[0].y)) > Self.drift { stage = .refused; path = []; return 0 }
            sum += Self.unwrapped(angle - last.angle)
            last = (angle, time)
            path.append(p)
            if abs(sum) >= Self.start, bends { (stage, hasTurned, path) = (.turning, true, []) }
            return 0
        case .turning:
            // Into the middle, for the click or for another swipe.
            guard r >= Self.slip else { stage = .away; return 0 }
            let step = Self.unwrapped(angle - last.angle), dt = max(0.001, time - last.time)
            last = (angle, time)
            // Lifted and put down elsewhere between two points.
            guard abs(step) < 1.2 else { return 0 }
            speed += (abs(step) / (2 * .pi) / dt - speed) * min(1, dt / 0.08)
            return -step / (2 * .pi) * Self.weight(speed)
        }
    }

    mutating func lift() { self = RingTurn() }

    /// One for a slow turn, three for a quick one.
    static func weight(_ turnsPerSecond: Double) -> Double { min(most, 1 + max(0, turnsPerSecond - calm) * 1.5) }

    /// The way bends with the ring: a straight swipe along the edge doesn't.
    private var bends: Bool {
        guard let a = path.first, let c = path.last, path.count > 2 else { return false }
        func off(_ p: CGPoint) -> Double { abs(hypot(p.x - a.x, p.y - a.y) - hypot(p.x - c.x, p.y - c.y)) }
        let b = path.dropFirst().dropLast().min { off($0) < off($1) } ?? a
        let turn = Self.unwrapped(atan2(c.y - b.y, c.x - b.x) - atan2(b.y - a.y, b.x - a.x))
        // On a circle half of the arc; four tenths of that are enough.
        return turn * (sum < 0 ? -1 : 1) >= abs(sum) / 2 * 0.4
    }

    private static func unwrapped(_ a: Double) -> Double { a > .pi ? a - 2 * .pi : a < -.pi ? a + 2 * .pi : a }
}
