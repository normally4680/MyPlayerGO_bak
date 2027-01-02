import GameController

/// Where the finger lies on the remote. UIKit says only how far it went. It
/// listens and takes nothing away: focus and presses are UIKit's as before.
final class TouchSurface {
    private let moved: (CGPoint?) -> Void
    private var observers: [any NSObjectProtocol] = []
    private var pads: [GCMicroGamepad] = []

    /// nil: the finger is gone.
    init(moved: @escaping (CGPoint?) -> Void) {
        self.moved = moved
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look() } },
            center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look(); self?.moved(nil) } },
        ]
        look()
    }

    private func look() {
        // A gamepad has such a profile too, but no surface. The remote with the ring is a GCDirectionalGamepad, which is a micro gamepad.
        let now = GCController.controllers().filter { $0.extendedGamepad == nil }.compactMap(\.microGamepad)
        for p in now where !pads.contains(where: { $0 === p }) {
            p.reportsAbsoluteDpadValues = true
            p.dpad.valueChangedHandler = { [weak self] _, x, y in
                MainActor.assumeIsolated { self?.moved(x == 0 && y == 0 ? nil : CGPoint(x: Double(x), y: Double(y))) }
            }
        }
        pads = now
    }

    func stop() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        for p in pads { p.dpad.valueChangedHandler = nil; p.reportsAbsoluteDpadValues = false }
        pads = []
        moved(nil)
    }
}
