import CoreGraphics
import Foundation

/// A finger that was put down on the right side of the surface and lies there.
struct RestingFinger {
    /// Seconds; and what a finger may move without being on its way.
    static let patience = 0.5, stillness = 0.1
    /// Farther than this since it came down: a swipe, for the whole touch.
    static let way = 0.25

    private var landed: CGPoint?
    private var anchor: (at: CGPoint, since: Double) = (.zero, 0)
    private var isSpent = false

    /// True for the first point of a touch.
    mutating func move(to p: CGPoint, at time: Double) -> Bool {
        guard let landed else { self.landed = p; anchor = (p, time); return true }
        if hypot(p.x - landed.x, p.y - landed.y) > Self.way { isSpent = true }
        // A thumb rolls a little as it comes down: from there on it counts.
        if hypot(p.x - anchor.at.x, p.y - anchor.at.y) > Self.stillness { anchor = (p, time) }
        return false
    }

    /// A press isn't a rest, neither before nor after it.
    mutating func spend() { isSpent = true }
    mutating func lift() { self = RestingFinger() }

    var canRest: Bool { landed != nil && !isSpent }
    func rests(at time: Double) -> Bool {
        canRest && anchor.at.x >= 0.45 && abs(anchor.at.y) <= anchor.at.x && time - anchor.since >= Self.patience
    }
}
