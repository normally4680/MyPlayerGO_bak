import SwiftUI
import UIKit

/// Has the focus while the film plays, and hears every button of the remote.
struct RemoteInput: UIViewRepresentable {
    let remote: PlayerRemote

    func makeUIView(context: Context) -> RemoteView { RemoteView(remote) }
    func updateUIView(_ v: RemoteView, context: Context) { v.isTaking = remote.takesPresses }
}

final class RemoteView: UIView, UIGestureRecognizerDelegate {
    private let remote: PlayerRemote
    private var holding: Task<Void, Never>?
    private var isSearching = false
    private var surface: TouchSurface?
    /// The swipe under way was handed on.
    private var isPanning = false
    /// The ring or a resting finger had it.
    private var isTaken = false
    /// False while a panel is open: the focus belongs to that alone.
    var isTaking = true {
        didSet {
            guard isTaking != oldValue else { return }
            setNeedsFocusUpdate()
            if !isTaking { letGo() }
        }
    }

    init(_ remote: PlayerRemote) {
        self.remote = remote
        super.init(frame: .zero)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        pan.delegate = self
        addGestureRecognizer(pan)
        isAccessibilityElement = true
        accessibilityIdentifier = "player.bar"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFocused: Bool { isTaking }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        surface?.stop()
        surface = window == nil ? nil : TouchSurface { [remote] in remote.touched($0) }
    }

    /// Round the ring is also up and down.
    override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        if isTaking, context.previouslyFocusedView === self, remote.holdsFocus { return false }
        return super.shouldUpdateFocus(in: context)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        if context.nextFocusedView === self { remote.barHasFocus = true } else if context.previouslyFocusedView === self { remote.barHasFocus = false }
    }

    // MARK: Buttons

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        remote.pressed(true)
        var others = presses
        for p in presses {
            switch p.type {
            case .select, .playPause: break
            case .leftArrow: arrow(.back)
            case .rightArrow: arrow(.forward)
            case .upArrow, .downArrow:
                // The first one brings the controls, the next moves in them.
                if !remote.vertical(p.type == .upArrow) { continue }
            default: continue
            }
            others.remove(p)
        }
        if !others.isEmpty { super.pressesBegan(others, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        remote.pressed(false)
        var others = presses
        for p in presses {
            switch p.type {
            case .select: remote.select()
            case .playPause: remote.toggle()
            case .leftArrow: released(.back)
            case .rightArrow: released(.forward)
            default: continue
            }
            others.remove(p)
        }
        if !others.isEmpty { super.pressesEnded(others, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        remote.pressed(false)
        letGo()
        super.pressesCancelled(presses, with: event)
    }

    private func letGo() {
        holding?.cancel()
        holding = nil
        if isSearching { isSearching = false; remote.releaseSearch() }
    }

    private func arrow(_ side: PlayerRemote.Side) {
        holding?.cancel()
        holding = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let self else { return }
            isSearching = true
            remote.beginSearch(side)
        }
    }

    private func released(_ side: PlayerRemote.Side) {
        guard let holding else { return }
        holding.cancel()
        self.holding = nil
        if isSearching { isSearching = false; remote.releaseSearch() } else { remote.jump(side) }
    }

    // MARK: A light touch

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { super.touchesBegan(touches, with: event); remote.felt(true) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { super.touchesEnded(touches, with: event); remote.felt(false) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { super.touchesCancelled(touches, with: event); remote.felt(false) }

    // MARK: Swipes

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let pan = g as? UIPanGestureRecognizer else { return super.gestureRecognizerShouldBegin(g) }
        let v = pan.velocity(in: self)
        if abs(v.x) > abs(v.y) * 1.5 { return true }
        // Up and down is the focus's way. Where it leads nowhere it brings the
        // controls, or the shelf below them; a channel isn't changed by a brush.
        if abs(v.y) > abs(v.x) * 1.5 { remote.brush(down: v.y > 0) }
        return false
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        // The surface is as wide as the screen in the system's points.
        let x = pan.translation(in: self).x / max(1, window?.bounds.width ?? 1920)
        switch pan.state {
        case .began, .changed:
            if pan.state == .began { isTaken = false }
            if !remote.ringLeavesSwipe { isTaken = true }
            if !isTaken, !remote.holdsSwipes { hand(x) }
        case .ended:
            // Too short for the ring to say what it was. The surface may have let go already.
            if !isTaken, remote.ringLeavesSwipe { hand(x) }
            fallthrough
        case .cancelled, .failed:
            isPanning = false
            remote.panEnded()
        default: break
        }
    }

    private func hand(_ x: Double) {
        remote.pan(x, began: !isPanning)
        isPanning = true
    }
}
