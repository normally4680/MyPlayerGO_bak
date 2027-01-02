import AVKit
import Observation
import UIKit

/// The television changes its mode for a film (匹配内容) and back after it: the
/// screen is dark for about three seconds, and what stood there is cut off.
@Observable
final class DisplaySwitch {
    static let shared = DisplaySwitch()

    /// What the system says of the display.
    struct Display {
        /// 匹配内容 is on: a film may change the mode.
        var follows = false
        /// A film has asked for a mode of its own.
        var isAsked = false
        /// The system's own word. On some televisions it stays true long after the end.
        var isChanging = false
    }

    private(set) var isRunning = false
    @ObservationIgnored var display: () -> Display
    var follows: Bool { display().follows }

    /// Seconds. An end that never comes; a flag that stays after the end; how soon
    /// a change begins once it was asked for; how long a page waits for it at most.
    static let longest = 6.0, lingering = 1.0, starting = 0.4, leaving = 4.0

    @ObservationIgnored private var starts = 0
    @ObservationIgnored private var ended: ContinuousClock.Instant?
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    init(center: NotificationCenter = .default, display: @escaping () -> Display = DisplaySwitch.system) {
        self.display = display
        // From any object: the system posts them from a shared manager, not from the window's.
        observers = [
            center.addObserver(forName: .AVDisplayManagerModeSwitchStart, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.started() } },
            center.addObserver(forName: .AVDisplayManagerModeSwitchEnd, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.ended = .now } },
        ]
        if display().isChanging { started() }
    }

    static func system() -> Display {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let m = windows.first?.avDisplayManager else { return Display() }
        return Display(follows: m.isDisplayCriteriaMatchingEnabled, isAsked: m.preferredDisplayCriteria != nil, isChanging: m.isDisplayModeSwitchInProgress)
    }

    private func started() {
        starts += 1
        ended = nil
        isRunning = true
        let began = ContinuousClock.now
        watching?.cancel()
        watching = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let self else { return }
                let isOver = ended.map { !display().isChanging || $0.duration(to: .now) > .seconds(Self.lingering) } ?? (began.duration(to: .now) > .seconds(Self.longest))
                if isOver { isRunning = false; return }
            }
        }
    }

    /// Asked before the film is stopped. nil: the mode stays, the page may come at
    /// once. Else it is awaited after the stop: until the change is over.
    func wayOut() -> (() async -> Void)? {
        let now = display()
        guard now.follows && now.isAsked || isRunning else { return nil }
        let before = starts
        return { [weak self] in
            let began = ContinuousClock.now
            while let self, began.duration(to: .now) < .seconds(Self.leaving) {
                // The mode was the page's already: nothing begins.
                if !isRunning, starts > before || began.duration(to: .now) > .seconds(Self.starting) { return }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }
}

/// Black over everything until a film can be shown without being cut off.
/// Where the television doesn't follow the films it never closes.
struct Curtain: Equatable {
    struct Scene: Equatable {
        var follows = false, isSwitching = false, isLeaving = false, hasProblem = false
        /// A channel shows its name while it connects.
        var isFilm = true
        var isOpening = false, isLoading = false, hasPicture = false
        /// It plays, and no picture came: there may be none.
        var isLate = false
    }

    private(set) var isClosed: Bool
    /// This film was seen: opening it again for another track doesn't hide it.
    private var wasSeen = false

    init(isClosed: Bool) { self.isClosed = isClosed }

    mutating func take(_ s: Scene) {
        if s.isOpening { wasSeen = false }
        if s.isSwitching || s.isLeaving { isClosed = true; return }
        guard s.follows, s.isFilm, !s.hasProblem, !wasSeen else { isClosed = false; return }
        let isReady = !s.isOpening && !s.isLoading && (s.hasPicture || s.isLate)
        isClosed = !isReady
        wasSeen = isReady
    }
}
