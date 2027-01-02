import Observation
import PlayerEngine
import SwiftUI

/// What stands at the lower right while something is chosen. Each one opens
/// from a button or from the one before it.
enum PlayerPanel: Hashable {
    case subtitles, secondSubtitle, subtitleStyle, subtitleFont, onlineSubtitles, translation, translationLanguage
    case audio, speed, list, channels
    case danmaku, danmakuStyle, danmakuSearch, danmakuEpisodes(API.Anime), danmakuServer
    case more, sleep, information, discTitles, fel, shot
}

/// What the remote does in the player, and what is on the screen.
///
/// Click: pause, with the controls; again: on. Left and right: a jump, held: a
/// search that grows faster. While it is paused a swipe moves the position too.
/// So does a finger going round the ring, finely. A click goes there, back stays
/// where it was. A finger that rests at the right plays faster. Down pulls up the chapters, up
/// leads to the buttons. Back takes away one thing at a time.
@Observable
final class PlayerRemote {
    enum Side: Double { case back = -1, forward = 1 }
    enum Shelf: Hashable { case chapters, episodes }
    /// What a click takes while the controls are away.
    enum Offer: Hashable { case skip, undo, next }

    let session: PlayerSession
    var engine: any PlaybackEngine { session.engine }
    private(set) var showsControls = false
    private(set) var shelf: Shelf?
    private(set) var panels: [PlayerPanel] = []
    var panel: PlayerPanel? { panels.last }
    /// The button the panel came from: it has the focus again afterwards.
    private(set) var opener: PlayerPanel?
    /// The middle of each button: a panel springs out of the one that opened it.
    @ObservationIgnored var places: [PlayerPanel: CGFloat] = [:]
    /// The panel that was closed last while the one before it came back: the row that led to it has the focus.
    private(set) var cameFrom: PlayerPanel?
    /// The film is over and nothing follows by itself.
    private(set) var isOver = false
    /// Grows when the bar is to have the focus: what had it is gone, and it would jump to a button.
    private(set) var barCalls = 0
    /// Else one of the buttons has it, or the shelf.
    var barHasFocus = true { didSet { if barHasFocus != oldValue { focusMoved() } } }
    /// The digits roll: somebody moved in time a moment ago.
    private(set) var isJumping = false
    /// Seconds that quick clicks have added up to, for a moment.
    private(set) var jumped: Double?
    /// The same for jumps from keyframe to keyframe.
    private(set) var keyframes: Int?
    /// The look of the subtitles is being changed: a line shows even when nobody speaks.
    var isAdjusting = false
    var showsStatistics = UserDefaults.standard.bool(forKey: "playerStatistics") { didSet { UserDefaults.standard.set(showsStatistics, forKey: "playerStatistics") } }

    #if DEBUG
    /// The controls stay, for a picture.
    @ObservationIgnored var holds = false
    #endif
    @ObservationIgnored private var hiding: Task<Void, Never>?
    @ObservationIgnored private var searching: Task<Void, Never>?
    @ObservationIgnored private var rolling: Task<Void, Never>?
    /// Where the last jump goes: quick ones add up.
    @ObservationIgnored private var landing: (at: Double, asked: Date)?
    @ObservationIgnored private var panFrom: Double?
    @ObservationIgnored private var stepping: Task<Void, Never>?
    /// The keyframe the last jump back led to, and when.
    @ObservationIgnored private var steppedBack: (to: Double, at: Date)?

    init(session: PlayerSession) { self.session = session }

    private var isLive: Bool { session.kind == .live }
    /// What the bar shows.
    var position: Double { engine.scrub?.position ?? engine.timeline.position }
    private var isPaused: Bool { !engine.wantsToPlay }
    private var range: ClosedRange<Double> { engine.timeline.liveRange ?? 0...max(0, engine.timeline.duration - 0.5) }
    /// A channel can only be moved in where the server keeps what was.
    var canMove: Bool { engine.canSeek && (!isLive || engine.timeline.liveRange.map { $0.upperBound - $0.lowerBound > 30 } ?? false) }

    /// The bar takes the presses; otherwise a panel or the last card has the focus.
    var takesPresses: Bool { panels.isEmpty && !isOver && (session.problem == nil || isLive) }

    // MARK: Controls

    func show() {
        if !showsControls { withMotion(.fade) { showsControls = true } }
        wait()
    }

    func hide() {
        hiding?.cancel()
        guard showsControls else { return }
        withMotion(.fade) { showsControls = false; shelf = nil }
        opener = nil
        barCalls += 1
    }

    private func focusMoved() {
        // Up from the shelf: the bar has it again, and the shelf goes.
        if barHasFocus, shelf != nil { withMotion(.layout) { shelf = nil } }
        if showsControls { wait() }
    }

    /// They go after a while, unless the film stands still. On a button they stay longer.
    private func wait() {
        hiding?.cancel()
        #if DEBUG
        if holds { return }
        #endif
        let s = AppModel.shared.settings.fullscreenHideChrome
        guard s != "never", panels.isEmpty, !UIAccessibility.isVoiceOverRunning else { return }
        let delay = max(3, Double(s) ?? 4) * (barHasFocus ? 1 : 2.5)
        hiding = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self else { return }
                if case .playing = engine.state, engine.scrub == nil { hide(); return }
            }
        }
    }

    /// Something was chosen or moved: the time starts again.
    func poke() { if showsControls { wait() } }

    // MARK: Shelf

    var shelves: [Shelf] {
        guard !isLive else { return [] }
        return (engine.chapters.count > 1 ? [.chapters] : []) + (session.queue.items.count > 1 && !session.queue.isPlain ? [.episodes] : [])
    }

    func pull(_ s: Shelf? = nil) {
        guard let next = s ?? shelves.first else { return }
        show()
        withMotion(.layout) { shelf = next }
    }

    /// Grows when one goes from the name of the shelf into it.
    private(set) var shelfCalls = 0
    func enterShelf() { shelfCalls += 1; poke() }
    func closeShelf() { withMotion(.layout) { shelf = nil }; opener = nil; barCalls += 1; wait() }

    // MARK: Panels

    func open(_ p: PlayerPanel) {
        hiding?.cancel()
        if panels.isEmpty { opener = p }
        cameFrom = nil
        endHurry()
        withMotion(.layout) { panels.append(p); shelf = nil }
    }

    /// Back to the one before, or to the button it came from.
    func closePanel() {
        guard !panels.isEmpty else { return }
        isAdjusting = false
        cameFrom = panels.count > 1 ? panels.last : nil
        withMotion(.layout) { _ = panels.removeLast() }
        if panels.isEmpty, showsControls { wait() }
    }

    /// 截图. The screen lights up for a moment, as a camera does.
    private(set) var flashes = 0
    func takeShot() {
        Task {
            guard await Shots.shared.take(engine) else { Toast.error(L("player.shotFailed")); return }
            flashes += 1
            if panel != .shot { open(.shot) }
        }
    }

    /// Something was chosen that leads away from them: the bar has the focus.
    func closePanels() {
        isAdjusting = false
        opener = nil
        barCalls += 1
        withMotion(.layout) { panels = [] }
        if showsControls { wait() }
    }

    // MARK: What offers itself

    /// The film whose next one was waved away.
    private var refused: String?
    /// The offer that waited long enough: it only shows with the controls.
    private var rested: Offer?
    @ObservationIgnored private var resting: Task<Void, Never>?

    /// 跳过片头, 返回, 下一集.
    var offer: Offer? {
        guard session.kind == .video, session.problem == nil, !isOver, engine.scrub == nil else { return nil }
        if session.segment != nil { return session.segmentPlaysNext ? (isRefused ? nil : .next) : .skip }
        if session.skipped != nil { return .undo }
        return isEnding ? .next : nil
    }
    /// It shows, also without the controls.
    var offers: Offer? { offer.flatMap { showsControls || rested != $0 ? $0 : nil } }

    private var isRefused: Bool { refused != nil && refused == session.request?.displayPath }
    /// The last moments of a film that another one follows.
    private var isEnding: Bool {
        let t = engine.timeline
        guard session.queue.next != nil, !session.stopsAfterThis, !isRefused, t.duration > 40 else { return false }
        return t.duration - t.position < Self.ending(t.duration)
    }
    static func ending(_ duration: Double) -> Double { min(15, duration * 0.15) }

    /// 0 to 1: how soon it happens by itself; nil: it doesn't.
    var countdown: Double? {
        if let c = session.skipCountdown { return c }
        guard offer == .next, session.segment == nil, AppModel.shared.settings.autoNext else { return nil }
        let t = engine.timeline, all = Self.ending(t.duration)
        return min(1, max(0, 1 - (t.duration - t.position) / all))
    }

    /// A button for the whole of an intro would keep the click from pausing.
    func offerChanged(_ new: Offer?) {
        resting?.cancel()
        rested = nil
        guard new == .skip else { return }
        resting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, let self, offer == .skip, session.skipCountdown == nil else { return }
            withMotion(.fade) { rested = .skip }
        }
    }

    func accept() {
        switch offer {
        case .skip: session.skipSegment()
        case .undo: session.undoSkip()
        case .next: session.playNext()
        case nil: break
        }
    }

    private func refuse() {
        switch offer {
        case .skip: session.skipCountdown == nil ? session.dismissSegment() : session.cancelSkip(); rested = .skip
        case .undo: withMotion(.fade) { rested = .undo }
        case .next:
            // The credits are being watched: nothing follows by itself then.
            if session.skipCountdown != nil { session.cancelSkip() }
            withMotion(.fade) { refused = session.request?.displayPath }
            session.stopsAfterThis = true
        case nil: break
        }
    }

    // MARK: The end

    /// Another film, or the same one again.
    func began() {
        if refused != nil, !isRefused { refused = nil; session.stopsAfterThis = false }
        if isOver { withMotion(.fade) { isOver = false } }
        rested = nil
        endHurry()
    }

    /// The player goes: what was waved away counts for that film alone.
    func leave() { endHurry(); if refused != nil { refused = nil; session.stopsAfterThis = false } }

    /// 播放/暂停 does something everywhere: after the end the next one, after a failure another try.
    func playPause() {
        if session.problem != nil { session.retry(); return }
        if isOver { session.playNext(); return }
        toggle()
    }

    /// The last of a list leads back; otherwise the next one is offered.
    func ended() {
        Task {
            // What follows by itself is the session's.
            try? await Task.sleep(for: .milliseconds(400))
            guard engine.state == .ended, session.isActive, session.kind == .video, AppModel.shared.settings.endAction != "loop" else { return }
            guard session.queue.next != nil else { session.close(); return }
            closePanels()
            hide()
            withMotion(.fade) { isOver = true }
        }
    }

    // MARK: Buttons

    func select() {
        if engine.scrub != nil { commit(); return }
        if !showsControls, offers != nil { accept(); return }
        if isLive {
            if !showsControls { show(); return }
            if session.liveState.state == "failed" { session.retryLive(); return }
        }
        toggle()
    }

    func toggle() {
        if engine.scrub != nil { commit(); return }
        if isPaused { engine.play() } else { engine.pause() }
        if panels.isEmpty { show() }
    }

    /// False when there is nothing to take back: the film is left.
    func back() -> Bool {
        if panel != nil { closePanel(); return true }
        if engine.scrub != nil {
            endSearch()
            Task { await engine.endScrub(commit: false) }
            wait()
            return true
        }
        if shelf != nil { closeShelf(); return true }
        if showsControls, !isPaused { hide(); return true }
        if !showsControls, offers != nil { refuse(); return true }
        return false
    }

    /// Up and down on the ring while the bar has the focus; false: the focus moves.
    func vertical(_ up: Bool) -> Bool {
        if isLive, !showsControls { session.stepChannel(up ? 1 : -1); show(); return true }
        if !showsControls { show(); return true }
        wait()
        if up { return false }
        if engine.scrub == nil { pull() }
        return true
    }

    private func commit() {
        endSearch()
        roll()
        Task {
            await engine.endScrub(commit: true)
            engine.play()
        }
        show()
    }

    // MARK: Moving

    func jump(_ side: Side) {
        // Left is the list, right the bar; in a channel that is kept they move in time once the bar is there.
        if isLive, !showsControls || !canMove { side == .back ? open(.channels) : show(); return }
        guard canMove else { show(); return }
        let s = AppModel.shared.settings
        let set = side == .back ? s.seekBackSec : s.seekForwardSec
        if set < 0, engine.scrub == nil { stepKeyframe(side); return }
        // In a search there are no keyframes: a second then.
        let step = Double(max(1, set)) * side.rawValue
        show()
        roll()
        if let scrub = engine.scrub { engine.moveScrub(to: clamped(scrub.position + step)); return }
        let going = landing.flatMap { Date.now.timeIntervalSince($0.asked) < 1.5 ? $0.at : nil }
        let from = going ?? engine.currentPosition, to = clamped(from + step)
        landing = (to, .now)
        let sum = going != nil && (jumped ?? 0) * step > 0 ? (jumped ?? 0) + step : step
        withMotion(.quick) { jumped = sum; keyframes = nil }
        Task { await engine.seek(to: to) }
    }

    /// To the keyframe before or after, one after the other.
    private func stepKeyframe(_ side: Side) {
        show()
        roll()
        landing = nil
        let by = Int(side.rawValue), count = (keyframes ?? 0) * by > 0 ? (keyframes ?? 0) + by : by
        withMotion(.quick) { keyframes = count; jumped = nil }
        let before = stepping
        stepping = Task { [weak self] in
            await before?.value
            guard let self, engine.canSeek else { return }
            // While it plays the film is past the keyframe again already: the next one back counts from there.
            if side == .back, let last = steppedBack, Date.now.timeIntervalSince(last.at) < 2, engine.currentPosition > last.to + 0.04 { await engine.seek(to: last.to) }
            let to = await engine.step(to: side == .back ? .previous : .next)
            steppedBack = side == .back ? to.map { ($0, .now) } : nil
        }
    }

    func go(to c: Chapter) {
        roll()
        closeShelf()
        Task { await engine.seek(to: c) }
    }

    func goToStart() {
        roll()
        closePanels()
        Task { await engine.seek(to: 0); engine.play() }
    }

    private func roll() {
        isJumping = true
        rolling?.cancel()
        rolling = Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            withMotion(.fade) { isJumping = false; jumped = nil; keyframes = nil }
        }
    }

    /// Held down.
    func beginSearch(_ side: Side) {
        guard canMove, !isLive, searching == nil else { return }
        endHurry()
        show()
        if engine.scrub == nil { engine.beginScrub() }
        let began = Date.now
        searching = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let scrub = engine.scrub else { return }
                let held = Date.now.timeIntervalSince(began)
                engine.moveScrub(to: clamped(scrub.position + side.rawValue * Self.pace(held: held, duration: engine.timeline.duration) * 0.1))
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// Film seconds for each second held: the whole film in about half a minute at most.
    static func pace(held: Double, duration: Double) -> Double { min(max(20, duration / 30), 15 + held * held * 12) }

    /// Let go: there it goes on. A paused film waits for the click.
    func releaseSearch() {
        guard searching != nil else { return }
        endSearch()
        if isPaused { return }
        commit()
    }

    private func endSearch() { searching?.cancel(); searching = nil }

    /// A swipe over the remote, `x` in widths of its surface.
    func pan(_ x: Double, began: Bool) {
        // While the film plays a finger that only rests there moves nothing.
        guard canMove, !isLive, isPaused || engine.scrub != nil else { if began { show() }; return }
        if began || panFrom == nil {
            if engine.scrub == nil { engine.beginScrub() }
            panFrom = position
        }
        guard let from = panFrom else { return }
        engine.moveScrub(to: clamped(from + x * max(60, engine.timeline.duration / 6)))
    }

    func panEnded() { panFrom = nil }

    /// A swipe up or down that leads the focus nowhere.
    func brush(down: Bool) {
        if holdsSwipes { heldBrush = ring.stage == .deciding ? down : nil; return }
        if !showsControls { show() } else if down, shelf == nil { pull() }
    }

    // MARK: The finger on the surface

    @ObservationIgnored private var ring = RingTurn()
    @ObservationIgnored private var finger = RestingFinger()
    @ObservationIgnored private var lying: Task<Void, Never>?
    @ObservationIgnored private var isPressing = false
    @ObservationIgnored private var hasHurried = false
    /// A swipe up or down that began on the ring, until it is known to be one.
    @ObservationIgnored private var heldBrush: Bool?
    @ObservationIgnored private var rateBefore: Double?
    /// The speed while a finger rests at the right.
    private(set) var hurry: Double?

    private var isOnBar: Bool { takesPresses && barHasFocus && shelf == nil && !isLive }
    /// The film stands still, or a place in it is being looked for.
    private var canTurn: Bool { isOnBar && canMove && searching == nil && (isPaused || engine.scrub != nil) }
    private var canHurry: Bool { isOnBar && engine.scrub == nil && !isPaused && engine.state == .playing && engine.hasPicture && !DisplaySwitch.shared.isRunning }

    /// What UIKit takes for a swipe belongs to the ring, or may.
    var holdsSwipes: Bool { hasHurried || ring.hasTurned || ring.stage == .deciding && ring.landedOnRing == true && canTurn }
    /// It isn't, whatever the ring still thinks of it.
    var ringLeavesSwipe: Bool { !hasHurried && !ring.hasTurned }
    /// The focus stays on the bar: the finger goes round, or lies there.
    var holdsFocus: Bool { !isPressing && (hurry != nil || ring.isMoving && canTurn) }

    /// The wheel on the line: a finger lies on the remote while the film stands still, and
    /// may turn it. Where on the ring the finger is, in radians; nil: there is none.
    private(set) var wheel: Double?

    /// Where the finger is comes from the game controller, that it is there from UIKit too:
    /// the wheel shows for a light touch whichever of the two speaks first.
    @ObservationIgnored private var isPlaced = false
    func felt(_ on: Bool) {
        if on { if canTurn, !isPressing, wheel == nil { withMotion(.quick) { wheel = .pi / 2 } } } else if !isPlaced, wheel != nil { withMotion(.fade) { wheel = nil } }
    }

    private func turnWheel(_ p: CGPoint?) {
        isPlaced = p != nil
        // A swipe isn't for it.
        guard let p, canTurn, !isPressing, ring.stage != .refused else {
            if wheel != nil { withMotion(.fade) { wheel = nil } }
            return
        }
        // In the middle it has no direction: the dot stays where it was.
        let at = hypot(p.x, p.y) > 0.3 ? atan2(p.y, p.x) : wheel ?? .pi / 2
        if wheel == nil { withMotion(.quick) { wheel = at } } else { wheel = at }
    }

    /// Film seconds for a whole turn of a slow finger: a minute, less for what is short.
    static func turn(_ duration: Double) -> Double { min(60, max(10, duration / 60)) }

    /// Where the finger is, from -1 to 1; nil: lifted.
    func touched(_ p: CGPoint?, at time: Double = ProcessInfo.processInfo.systemUptime) {
        guard let p else { lifted(); return }
        defer { turnWheel(p) }
        guard !isPressing else { return }
        if finger.move(to: p, at: time) { waitForRest() }
        guard canTurn else {
            // It may be paused under a finger that is on its way.
            if ring.stage != .away { ring.lift() }
            return
        }
        let was = ring.stage, turns = ring.move(to: p, at: time)
        if ring.stage == .turning, was != .turning {
            heldBrush = nil
            show()
            if engine.scrub == nil { engine.beginScrub() }
        } else if ring.stage == .refused, was == .deciding { letBrush() }
        if turns != 0 { engine.moveScrub(to: clamped(position + turns * Self.turn(engine.timeline.duration))) }
    }

    private func lifted() {
        turnWheel(nil)
        let wasDeciding = ring.stage == .deciding
        ring.lift()
        finger.lift()
        lying?.cancel()
        hasHurried = false
        isPressing = false
        if wasDeciding { letBrush() }
        heldBrush = nil
        endHurry()
    }

    private func letBrush() {
        guard let down = heldBrush else { return }
        heldBrush = nil
        brush(down: down)
    }

    /// While a button is down the finger only trembles.
    func pressed(_ down: Bool) {
        isPressing = down
        guard down else { return }
        heldBrush = nil
        ring.lift()
        finger.spend()
        endHurry()
    }

    private func waitForRest() {
        lying?.cancel()
        lying = Task { [weak self] in
            // A finger that lies still says nothing.
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let self, finger.canRest else { return }
                if finger.rests(at: ProcessInfo.processInfo.systemUptime), canHurry { beginHurry(); return }
            }
        }
    }

    private func beginHurry() {
        let fast = min(Preferences.shared.holdSpeed, engine.rateRange.upperBound)
        guard rateBefore == nil, fast > engine.rate else { return }
        rateBefore = engine.rate
        hasHurried = true
        engine.rate = fast
        withMotion(.fade) { hurry = fast }
    }

    func endHurry() {
        guard let r = rateBefore else { return }
        rateBefore = nil
        engine.rate = r
        withMotion(.fade) { hurry = nil }
    }

    private func clamped(_ t: Double) -> Double { min(max(range.lowerBound, t), range.upperBound) }
}
