import Foundation
import Observation
import PlayerEngine

/// 睡眠定时器: after some minutes, or once this title is over.
@Observable
final class SleepTimer {
    enum Choice: Hashable { case minutes(Int), end }
    static let minutes = [15, 30, 45, 60, 90]

    @ObservationIgnored private weak var session: PlayerSession?
    private var timer: Choice?
    private(set) var endsAt: Date?
    @ObservationIgnored private var running: Task<Void, Never>?

    init(session: PlayerSession) { self.session = session }

    var choice: Choice? { session?.stopsAfterThis == true ? .end : timer }

    func set(_ new: Choice?) {
        guard let session else { return }
        running?.cancel()
        timer = new == .end ? nil : new; endsAt = nil
        session.stopsAfterThis = new == .end
        guard case .minutes(let n) = new else { return }
        let at = Date.now.addingTimeInterval(Double(n) * 60), engine = session.engine
        endsAt = at
        running = Task {
            try? await Task.sleep(until: .now + .seconds(at.timeIntervalSinceNow), clock: .continuous)
            guard !Task.isCancelled else { return }
            // Quieter and quieter, then a pause.
            let before = engine.volume
            for i in stride(from: 1.0, through: 0, by: -0.05) {
                engine.volume = before * i
                try? await Task.sleep(for: .milliseconds(250))
                // Still awake: it plays on as before.
                if Task.isCancelled { engine.volume = before; return }
            }
            engine.pause()
            engine.volume = before
            timer = nil; endsAt = nil
        }
    }
}
