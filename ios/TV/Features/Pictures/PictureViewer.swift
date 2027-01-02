import SwiftUI
import UIKit

/// Pictures one after the other, over everything. Left and right go through
/// them, the middle of the ring comes nearer, up or down brings what can be
/// done, play starts the slide show.
final class PictureViewer: UIViewController {
    @Observable final class Shown {
        var title = ""
        var place = ""
        var facts = ""
        var isLive = false
        var showsWords = true
        var showsControls = false
        var isRunning = false
        var pace: Int { didSet { UserDefaults.standard.set(pace, forKey: "pictures.pace") } }
        init() { let p = UserDefaults.standard.integer(forKey: "pictures.pace"); pace = p > 0 ? p : 5 }
    }

    /// Has the focus while there are no buttons.
    private final class Stand: UIView {
        var takesFocus = true
        override var canBecomeFocused: Bool { takesFocus }
    }

    private let all: [Picture]
    private let clips: [String: URL]
    private var index: Int
    private let left: (Picture, Bool) -> Void
    private let shown = Shown()
    private let stand = Stand()
    /// The one that shows, and those beside it, read ahead.
    private var near: [Int: PictureCanvas] = [:]
    private var canvas: PictureCanvas { make(index) }
    private var controls: UIView?
    private var hiding: Task<Void, Never>?
    private var slides: Task<Void, Never>?
    private var holding: Task<Void, Never>?
    private var isTurning = false

    static func open(_ all: [Picture], at p: Picture, clips: [String: URL] = [:], left: @escaping (Picture, Bool) -> Void = { _, _ in }) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let i = all.firstIndex(of: p), var top = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow?.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        guard !(top is PictureViewer) else { return }
        top.present(PictureViewer(all, at: i, clips, left), animated: true)
        Task.detached(priority: .background) { PictureFiles.trim() }
    }

    private init(_ all: [Picture], at i: Int, _ clips: [String: URL], _ left: @escaping (Picture, Bool) -> Void) {
        (self.all, index, self.clips, self.left) = (all, i, clips, left)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .crossDissolve
        overrideUserInterfaceStyle = .dark
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.accessibilityIdentifier = "picture.viewer"
        stand.frame = view.bounds
        stand.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(stand)
        let host = UIHostingController(rootView: PictureControls(shown: shown, slides: { [weak self] in self?.toggleSlides() }, turn: { [weak self] in self?.canvas.turn() },
                                                                 closer: { [weak self] in self?.showControls(false); self?.canvas.zoom() }))
        host.view.backgroundColor = .clear
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)
        host.view.isUserInteractionEnabled = false
        controls = host.view
        let pan = UIPanGestureRecognizer(target: self, action: #selector(slid))
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        stand.addGestureRecognizer(pan)
        // Else the system closes all of it at once.
        let menu = UITapGestureRecognizer(target: self, action: #selector(back))
        menu.allowedPressTypes = [NSNumber(value: UIPress.PressType.menu.rawValue)]
        view.addGestureRecognizer(menu)
        put(canvas)
        arrived()
        tell()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        slides?.cancel(); hiding?.cancel(); holding?.cancel()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: The pictures

    private func make(_ i: Int) -> PictureCanvas {
        if let c = near[i] { return c }
        let c = PictureCanvas(all[i], index: i, clip: clips[all[i].id])
        c.onChange = { [weak self, weak c] in
            guard let self, c?.index == self.index else { return }
            self.arrived()
        }
        near[i] = c
        return c
    }

    private func put(_ c: PictureCanvas) {
        c.transform = .identity
        c.frame = stand.bounds
        c.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        stand.addSubview(c)
        c.layoutIfNeeded()
    }

    /// The picture is there: what it is, those beside it, its moment.
    private func arrived() {
        words()
        guard canvas.isReady else { return }
        for i in [index + 1, index - 1] where all.indices.contains(i) { _ = make(i) }
        near = near.filter { abs($0.key - index) <= 1 }
        if canvas.isLive { let c = canvas; Task { try? await Task.sleep(for: .milliseconds(400)); if self.canvas === c, self.viewIfLoaded?.window != nil { c.playFilm() } } }
    }

    private func words() {
        let c = canvas
        withMotion(.quick) {
            shown.title = c.picture.title
            shown.place = all.count > 1 ? L("library.position", ["done": index + 1, "total": all.count]) : ""
            shown.facts = c.facts.map { f in ["\(Int(f.size.width)) × \(Int(f.size.height))", f.format, Bytes.text(f.bytes)].joined(separator: "   ") } ?? ""
            shown.isLive = c.isLive
        }
    }

    /// The name for a moment.
    private func tell() {
        hiding?.cancel()
        withMotion(.fade) { shown.showsWords = true }
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self, !shown.showsControls else { return }
            withMotion(.fade) { self.shown.showsWords = false }
        }
    }

    /// To the next or the last one; `fades` in the slide show.
    @discardableResult private func turn(_ way: Int, fades: Bool = false) -> Bool {
        guard !isTurning, all.indices.contains(index + way) else { return false }
        let old = canvas
        old.whole(); old.stopFilm()
        index += way
        let new = canvas
        put(new)
        isTurning = true
        let done = { [weak self] in
            // It may have come back meanwhile.
            if old !== self?.canvas { old.removeFromSuperview() }
            old.transform = .identity; old.alpha = 1
            self?.isTurning = false
        }
        if fades || Motion.isReduced {
            new.alpha = 0
            UIView.animate(withDuration: fades ? 0.9 : 0.25, animations: { new.alpha = 1 }, completion: { _ in done() })
        } else {
            let w = stand.bounds.width + 60
            new.alpha = 1
            new.transform = CGAffineTransform(translationX: CGFloat(way) * w, y: 0)
            UIView.animate(withDuration: 0.34, delay: 0, options: .curveEaseOut, animations: { new.transform = .identity; old.transform = CGAffineTransform(translationX: -CGFloat(way) * w, y: 0) }, completion: { _ in done() })
        }
        arrived()
        if !fades { tell() }
        return true
    }

    // MARK: Slide show

    private func toggleSlides() {
        if let s = slides { s.cancel(); slides = nil; UIApplication.shared.isIdleTimerDisabled = false; withMotion(.quick) { shown.isRunning = false }; tell(); return }
        guard all.count > 1 else { return }
        canvas.whole()
        showControls(false)
        hiding?.cancel()
        UIApplication.shared.isIdleTimerDisabled = true
        withMotion(.fade) { shown.isRunning = true; shown.showsWords = false }
        slides = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(self?.shown.pace ?? 5))
                // The next one is only shown once it is there.
                while let self, !Task.isCancelled, let n = near[index + 1], !n.isReady { try? await Task.sleep(for: .milliseconds(100)) }
                guard !Task.isCancelled, let self else { return }
                if index == all.count - 1 { restart() } else { turn(1, fades: true) }
            }
        }
    }

    /// From the last to the first.
    private func restart() {
        let old = canvas
        index = 0
        put(canvas)
        let new = canvas
        new.alpha = 0
        UIView.animate(withDuration: 0.9, animations: { new.alpha = 1 }, completion: { _ in if old !== new { old.removeFromSuperview() } })
        arrived()
    }

    // MARK: The remote

    private func showControls(_ on: Bool) {
        guard shown.showsControls != on else { return }
        withMotion(.fade) { shown.showsControls = on; if on { shown.showsWords = true } }
        stand.takesFocus = !on
        controls?.isUserInteractionEnabled = on
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        if !on { tell(); return }
        // The buttons are drawn a moment later; before that nobody can take it.
        Task { [weak self] in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(30))
                guard let self, shown.showsControls, let c = controls else { return }
                if let v = UIFocusSystem.focusSystem(for: view)?.focusedItem as? UIView, v.isDescendant(of: c) { return }
                setNeedsFocusUpdate()
                updateFocusIfNeeded()
            }
        }
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { shown.showsControls ? [controls].compactMap { $0 } : [stand] }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var rest = presses
        for p in presses where answers(p.type) { rest.remove(p); begin(p.type) }
        if !rest.isEmpty { super.pressesBegan(rest, with: event) }
    }
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) { holding?.cancel(); super.pressesEnded(presses.filter { !answers($0.type) }, with: event) }
    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) { holding?.cancel(); super.pressesCancelled(presses.filter { !answers($0.type) }, with: event) }

    private func answers(_ t: UIPress.PressType) -> Bool { shown.showsControls ? t == .playPause : [.leftArrow, .rightArrow, .upArrow, .downArrow, .select, .playPause].contains(t) }

    private func begin(_ t: UIPress.PressType) {
        switch t {
        case .playPause: toggleSlides()
        case .select: if slides != nil { toggleSlides() } else { canvas.zoom(); tell() }
        case .leftArrow: go(-1, 0)
        case .rightArrow: go(1, 0)
        case .upArrow: if canvas.isWhole { showControls(true) } else { go(0, -1) }
        case .downArrow: if canvas.isWhole { showControls(true) } else { go(0, 1) }
        default: break
        }
    }

    /// Once, and again while it is held.
    private func go(_ x: Int, _ y: Int) {
        move(x, y)
        holding?.cancel()
        holding = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            while !Task.isCancelled { self?.move(x, y); try? await Task.sleep(for: .milliseconds(self?.canvas.isWhole == false ? 160 : 380)) }
        }
    }
    private func move(_ x: Int, _ y: Int) { if canvas.isWhole { turn(x) } else { canvas.step(CGFloat(x), CGFloat(y)) } }

    /// One step at a time: the buttons, the slide show, the nearness, the page.
    @objc private func back() {
        if shown.showsControls { showControls(false) } else if slides != nil { toggleSlides() } else if !canvas.isWhole { canvas.whole() } else {
            let (left, last) = (left, all[index])
            left(last, false)
            (presentingViewController ?? self).dismiss(animated: true) {
                // The page takes the focus back to where it was first.
                Task { try? await Task.sleep(for: .milliseconds(80)); left(last, true) }
            }
        }
    }

    @objc private func slid(_ g: UIPanGestureRecognizer) {
        if !canvas.isWhole {
            let t = g.translation(in: stand)
            canvas.drag(CGPoint(x: t.x * 0.6, y: t.y * 0.6))
            g.setTranslation(.zero, in: stand)
        } else if g.state == .ended {
            let v = g.velocity(in: stand)
            if abs(v.x) > 900, abs(v.x) > abs(v.y) * 1.5 { turn(v.x < 0 ? 1 : -1) } else if abs(v.y) > 1200, abs(v.y) > abs(v.x) * 1.5 { showControls(true) }
        }
    }
}

/// Its name and what it is, and what can be done with it.
private struct PictureControls: View {
    let shown: PictureViewer.Shown
    let slides: () -> Void, turn: () -> Void, closer: () -> Void
    @FocusState private var focus: Int?

    var body: some View {
        @Bindable var shown = shown
        VStack(alignment: .leading, spacing: 34) {
            Spacer()
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 20) {
                    Text(verbatim: shown.title).font(.tvRow).lineLimit(1).truncationMode(.middle).accessibilityIdentifier("picture.title")
                    if shown.isLive { Text(verbatim: L("pictures.live")).font(.system(size: 23, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 3).overlay { Capsule().strokeBorder(.white.opacity(0.6), lineWidth: 2) } }
                }
                HStack(spacing: 28) {
                    if !shown.place.isEmpty { Text(verbatim: shown.place).accessibilityIdentifier("picture.place") }
                    if !shown.facts.isEmpty { Text(verbatim: shown.facts).lineLimit(1).transition(.opacity) }
                }
                .font(.tvDetail).monospacedDigit().foregroundStyle(.white.opacity(0.75))
            }
            .foregroundStyle(.white)
            .contentTransition(.opacity)
            if shown.showsControls {
                HStack(spacing: 28) {
                    if !shown.place.isEmpty {
                        Button(action: slides) { Label(L(shown.isRunning ? "pictures.stop" : "pictures.slides"), icon: shown.isRunning ? .stop : .play) }.focused($focus, equals: 0).accessibilityIdentifier("picture.slides")
                        Menu { Picker("", selection: $shown.pace) { ForEach([3, 5, 10, 20, 60], id: \.self) { Text(verbatim: L("pictures.pace", ["n": $0])).tag($0) } }.pickerStyle(.inline).labelsHidden() } label: { Label(L("pictures.pace", ["n": shown.pace]), icon: .timer) }.accessibilityIdentifier("picture.pace")
                    }
                    Button(action: closer) { Label(L("pictures.closer"), icon: .maximize) }.accessibilityIdentifier("picture.zoom")
                    Button(action: turn) { Label(L("player.picture.turn"), icon: .rotateCw) }.focused($focus, equals: 1).accessibilityIdentifier("picture.turn")
                }
                .focusSection()
                .defaultFocus($focus, shown.place.isEmpty ? 1 : 0)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, Measure.side).padding(.bottom, 60)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        // Readable on a bright picture.
        .background { LinearGradient(stops: [.init(color: .clear, location: 0.62), .init(color: .black.opacity(0.7), location: 1)], startPoint: .top, endPoint: .bottom) }
        .opacity(shown.showsWords || shown.showsControls ? 1 : 0)
        .ignoresSafeArea()
    }
}
