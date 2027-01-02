import SwiftUI
import UIKit

/// A card grows into its page and goes back into its place, as the TV app has it:
/// the poster gets as large as the screen and becomes the page's picture on the
/// way, what stands around it comes nearer and goes dark, the words come last.
/// The system's zoom only fades on a television. Only layers move here, which
/// the system's render server does by itself: the page is made meanwhile, and
/// that takes no frame away.
@Observable
final class Growth {
    static let shared = Growth()

    struct Origin {
        /// Where the card stands on the screen.
        var frame: CGRect
        var poster: String
        /// The picture of the page.
        var wide: String
        /// The page it stands on, as it was.
        var around: UIView?
    }

    private(set) var isMoving = false
    /// The card that was pressed, while its action runs.
    @ObservationIgnored var pressed: Origin?
    @ObservationIgnored private var origins: [Page: Origin] = [:]

    func origin(of p: Page?) -> Origin? { p.flatMap { origins[$0] } }
    func forget(_ p: Page) { origins[p] = nil }

    private var window: UIWindow? { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first }

    /// `open` puts the page there, under the picture that grows over everything.
    func grow(_ o: Origin, to p: Page, open: () -> Void) {
        guard !isMoving, let window else { return open() }
        var o = o
        o.around = window.snapshotView(afterScreenUpdates: false)
        origins[p] = o
        isMoving = true
        let v = GrowingCard(o, in: window.bounds)
        window.addSubview(v)
        v.stand(large: false)
        v.layoutIfNeeded()
        quietly(open)
        v.go(large: true) { [weak self] in
            self?.isMoving = false
            // The page has the same picture by now; what differs goes over softly.
            UIView.animate(withDuration: 0.16) { v.alpha = 0 } completion: { _ in v.removeFromSuperview() }
        }
    }

    /// `close` takes the page away, under its own picture.
    func shrink(_ p: Page, close: () -> Void) {
        guard !isMoving, let o = origins[p], let window else { return close() }
        origins[p] = nil
        isMoving = true
        let v = GrowingCard(o, in: window.bounds, words: window.snapshotView(afterScreenUpdates: false))
        window.addSubview(v)
        v.stand(large: true)
        v.layoutIfNeeded()
        quietly(close)
        v.go(large: false) { [weak self] in self?.isMoving = false }
        // What moves comes to rest slowly: the last points are no longer seen, and the card with
        // its words comes through meanwhile instead of after a pause.
        UIView.animate(withDuration: 0.22, delay: 0.58, options: [.curveEaseInOut]) { v.alpha = 0 } completion: { _ in v.removeFromSuperview() }
    }

    private func quietly(_ what: () -> Void) { var t = Transaction(); t.disablesAnimations = true; withTransaction(t, what) }
}

/// The card on its way, over everything else.
private final class GrowingCard: UIView {
    private let small: CGRect
    private let around: UIView?, words: UIView?
    private let card = UIView(), wide = UIImageView(), poster = UIImageView(), shade = Shade()

    init(_ o: Growth.Origin, in bounds: CGRect, words: UIView? = nil) {
        // The card there has the focus again by then: exactly as large as the system lifts it,
        // whose longer side grows by 40 points. Anything else would jump at the end.
        let part = 20 / max(1, o.frame.width, o.frame.height)
        small = o.frame.insetBy(dx: -o.frame.width * part, dy: -o.frame.height * part)
        (around, self.words) = (o.around, words)
        super.init(frame: bounds)
        isUserInteractionEnabled = false
        backgroundColor = .black
        if let around {
            around.transform = .identity
            around.alpha = 1
            around.frame = bounds
            // It comes nearer around the card.
            around.layer.anchorPoint = CGPoint(x: small.midX / bounds.width, y: small.midY / bounds.height)
            around.layer.position = CGPoint(x: small.midX, y: small.midY)
            addSubview(around)
        }
        card.clipsToBounds = true
        card.layer.cornerCurve = .continuous
        addSubview(card)
        for v in [wide, shade, poster] as [UIView] + [words].compactMap(\.self) {
            v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            card.addSubview(v)
        }
        for v in [wide, poster] { v.contentMode = .scaleAspectFill; v.clipsToBounds = true }
        poster.image = ImageStore.shared.cached(o.poster).map { Veil.over($0.image, o.poster) }
        if let i = ImageStore.shared.cached(o.wide)?.image { wide.image = i } else {
            wide.image = Ambience.known(o.poster) ?? poster.image
            Task { [weak self] in
                guard let i = await ImageStore.shared.load(o.wide, pixels: StageArt.pixels)?.image, let self else { return }
                UIView.transition(with: wide, duration: 0.2, options: .transitionCrossDissolve) { self.wide.image = i }
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func place(large: Bool) {
        card.frame = large ? bounds : small
        card.layer.cornerRadius = large ? 0 : 18
        around?.transform = large ? CGAffineTransform(scaleX: 1.5, y: 1.5) : .identity
    }

    func stand(large: Bool) {
        place(large: large)
        for v in [wide, shade, poster] as [UIView] + [words].compactMap(\.self) { v.frame = card.bounds }
        (poster.alpha, shade.alpha) = (large ? 0 : 1, large ? 1 : 0)
        around?.alpha = large ? 0 : 1
    }

    func go(large: Bool, done: @escaping () -> Void) {
        UIView.animate(springDuration: large ? 0.52 : 0.46, bounce: 0, initialSpringVelocity: 0, delay: 0, options: [.beginFromCurrentState]) { self.place(large: large) } completion: { _ in done() }
        // One picture becomes the other in the first half on the way up, in the second on the way back.
        UIView.animate(withDuration: 0.26, delay: large ? 0.03 : 0.1, options: [.curveEaseInOut]) { self.poster.alpha = large ? 0 : 1; self.shade.alpha = large ? 1 : 0 }
        UIView.animate(withDuration: 0.3, delay: large ? 0 : 0.04, options: [.curveEaseOut]) { self.around?.alpha = large ? 0 : 1 }
        if let words { UIView.animate(withDuration: 0.14) { words.alpha = 0 } }
    }

    /// The shade the page has under its words (`StageArt.isWhole`).
    private final class Shade: UIView {
        private let foot = Fade([(0, 0.3), (0.42, 0.62), (0.86, 1)], from: .init(x: 0.5, y: 0), to: .init(x: 0.5, y: 1))
        private let side = Fade([(0.5, 0), (0.3, 0.28), (0, 0.58)], from: .init(x: 0, y: 0.5), to: .init(x: 1, y: 0.5))
        override init(frame: CGRect) {
            super.init(frame: frame)
            for v in [foot, side] { v.frame = bounds; v.autoresizingMask = [.flexibleWidth, .flexibleHeight]; addSubview(v) }
        }
        required init?(coder: NSCoder) { fatalError() }

        private final class Fade: UIView {
            override class var layerClass: AnyClass { CAGradientLayer.self }
            init(_ stops: [(CGFloat, NSNumber)], from: CGPoint, to: CGPoint) {
                super.init(frame: .zero)
                let l = layer as! CAGradientLayer
                (l.colors, l.locations, l.startPoint, l.endPoint) = (stops.map { UIColor.black.withAlphaComponent($0.0).cgColor }, stops.map(\.1), from, to)
            }
            required init?(coder: NSCoder) { fatalError() }
        }
    }
}

extension EnvironmentValues {
    /// The page one is on, as the router knows it.
    @Entry var page: Page?
}
