import AVFoundation
import ImageIO
import UIKit

/// One picture on the whole screen: all of it at first, then as near as one likes.
final class PictureCanvas: UIView {
    let picture: Picture
    let index: Int
    var onChange: () -> Void = {}
    private(set) var facts: PictureFiles.Facts?
    private(set) var isReady = false
    /// The short film of a Live Photo, beside its picture.
    private let clip: URL?
    var isLive: Bool { clip != nil }

    private let view = UIImageView()
    private let ring = UIActivityIndicatorView(style: .large)
    private let note = UILabel()
    private var file: URL?
    /// Of the longer side.
    private var decoded: CGFloat = 0
    private var quarter = 0
    private(set) var scale: CGFloat = 1
    private var offset = CGPoint.zero
    private var loading: Task<Void, Never>?
    private var sharper: Task<Void, Never>?
    private var film: (player: AVPlayer, layer: AVPlayerLayer)?
    private var run = 0

    init(_ p: Picture, index: Int, clip: URL?) {
        picture = p; self.index = index; self.clip = clip
        super.init(frame: .zero)
        clipsToBounds = true
        view.contentMode = .scaleAspectFit
        view.preferredImageDynamicRange = .high
        view.isAccessibilityElement = true
        view.accessibilityLabel = p.title
        view.accessibilityTraits = .image
        view.accessibilityIdentifier = "picture.shown"
        ring.color = .white
        note.textColor = .white.withAlphaComponent(0.7)
        note.font = .systemFont(ofSize: 29)
        note.numberOfLines = 0
        note.textAlignment = .center
        [view, ring, note].forEach(addSubview)
        // The small copy is there already: the picture starts with it.
        if !p.thumb.isEmpty, let i = ImageStore.shared.cached(p.thumb)?.image { view.image = i }
        load()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    isolated deinit { loading?.cancel(); sharper?.cancel(); run += 1; film?.player.pause() }

    var isWhole: Bool { scale <= 1.01 }

    private static let sharp: CGFloat = 3840

    private func load() {
        loading = Task { [weak self, picture] in
            // Only a slow one says that it is coming.
            let slow = Task { [weak self] in try await Task.sleep(for: .milliseconds(450)); self?.ring.startAnimating() }
            defer { slow.cancel(); self?.ring.stopAnimating() }
            do {
                let file = try await PictureFiles.file(of: picture)
                guard let facts = await Task.detached(operation: { PictureFiles.facts(file) }).value else { throw PictureFiles.Unreadable() }
                let whole = max(facts.size.width, facts.size.height)
                let image = await PictureFiles.image(file, pixels: whole > Self.sharp ? Self.sharp : nil)
                guard let self, !Task.isCancelled else { return }
                guard let image else { throw PictureFiles.Unreadable() }
                (self.file, self.facts, decoded) = (file, facts, min(whole, Self.sharp))
                put(image)
                if facts.moves { play(file) }
                isReady = true
                onChange()
            } catch is CancellationError {} catch {
                guard let self, !Task.isCancelled else { return }
                note.text = (error as? PictureFiles.Unreadable)?.errorDescription ?? error.localizedDescription
                view.alpha = 0.25
                isReady = true
                setNeedsLayout()
                onChange()
            }
        }
    }

    private func put(_ image: UIImage) {
        if view.image == nil, !Motion.isReduced { view.alpha = 0; UIView.animate(withDuration: 0.25) { self.view.alpha = 1 } }
        view.image = image
        setNeedsLayout()
    }

    /// A moving one goes on for as long as it is there.
    private func play(_ file: URL) {
        run += 1
        let mine = run
        CGAnimateImageAtURLWithBlock(file as CFURL, nil) { [weak self] _, frame, stop in
            MainActor.assumeIsolated {
                guard let self, self.run == mine else { stop.pointee = true; return }
                self.view.image = UIImage(cgImage: frame)
            }
        }
    }

    // MARK: Its place

    private var own: CGSize { facts?.size ?? view.image?.size ?? .zero }
    /// All of it, as it is turned.
    private var fit: CGSize {
        let s = quarter % 2 != 0 ? CGSize(width: own.height, height: own.width) : own
        guard s.width > 0, s.height > 0, bounds.width > 0 else { return .zero }
        let k = min(bounds.width / s.width, bounds.height / s.height)
        return CGSize(width: s.width * k, height: s.height * k)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        ring.center = c
        note.frame = CGRect(x: 0, y: 0, width: min(1200, bounds.width - 200), height: note.sizeThatFits(CGSize(width: 1200, height: 1000)).height)
        note.center = c
        place()
    }

    private func place() {
        let f = fit, lies = quarter % 2 != 0
        guard f.width > 0 else { return }
        view.bounds.size = lies ? CGSize(width: f.height, height: f.width) : f
        // Never further than its edge.
        let x = max(0, (f.width * scale - bounds.width) / 2), y = max(0, (f.height * scale - bounds.height) / 2)
        offset = CGPoint(x: min(x, max(-x, offset.x)), y: min(y, max(-y, offset.y)))
        view.center = CGPoint(x: bounds.midX + offset.x, y: bounds.midY + offset.y)
        view.transform = CGAffineTransform(rotationAngle: CGFloat(quarter) * .pi / 2).scaledBy(x: scale, y: scale)
        film?.layer.frame = view.bounds
    }

    private func animate(_ seconds: Double = 0.36, _ change: @escaping () -> Void) {
        if Motion.isReduced { change(); return }
        UIView.animate(withDuration: seconds, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction], animations: change)
    }

    /// All of it, or its own size, nearer for one that is small.
    func zoom() {
        guard facts != nil else { return }
        let real = own.width / max(1, view.bounds.width) / (window?.screen.scale ?? 2)
        scale = isWhole ? min(8, max(2.5, real)) : 1
        if scale == 1 { offset = .zero }
        stopFilm()
        animate { self.place() }
        sharpen()
    }
    func whole() { if !isWhole { zoom() } }

    /// A step on the ring while it is near.
    func step(_ x: CGFloat, _ y: CGFloat) { offset.x -= x * bounds.width * 0.28; offset.y -= y * bounds.height * 0.28; animate(0.28) { self.place() } }
    /// The finger on the remote.
    func drag(_ by: CGPoint) { offset.x += by.x; offset.y += by.y; place() }

    func turn() {
        guard facts != nil else { return }
        quarter += 1
        (scale, offset) = (1, .zero)
        stopFilm()
        animate { self.place() }
    }

    /// Nearer than what was decoded: the whole picture is, as far as there is memory.
    private func sharpen() {
        guard !isWhole, let facts, let file, sharper == nil, !facts.moves else { return }
        let whole = max(facts.size.width, facts.size.height), most: CGFloat = facts.size.width * facts.size.height > 60_000_000 ? 7000 : whole
        guard decoded < most else { return }
        sharper = Task { [weak self] in
            let i = await PictureFiles.image(file, pixels: most < whole ? most : nil)
            guard let self, !Task.isCancelled else { return }
            if let i { decoded = most; view.image = i }
            sharper = nil
        }
    }

    // MARK: Live Photo

    /// Its moment, once and without its sound; then the picture again.
    func playFilm() {
        guard let clip, film == nil, isWhole, isReady, !Motion.isReduced else { return }
        let player = AVPlayer(url: clip), layer = AVPlayerLayer(player: player)
        player.isMuted = true
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        layer.opacity = 0
        view.layer.addSublayer(layer)
        film = (player, layer)
        player.play()
        Task { [weak self] in
            for _ in 0..<100 where self?.film?.layer === layer && !layer.isReadyForDisplay { try? await Task.sleep(for: .milliseconds(50)) }
            guard layer.isReadyForDisplay else { self?.stopFilm(); return }
            layer.opacity = 1
            let end = (try? await player.currentItem?.asset.load(.duration).seconds) ?? 0
            // A film of its own that only has the same name isn't a moment.
            guard end > 0, end < 8 else { self?.stopFilm(); return }
            try? await Task.sleep(for: .seconds(end))
            if self?.film?.layer === layer { self?.stopFilm() }
        }
    }

    func stopFilm() {
        guard let f = film else { return }
        film = nil
        f.layer.opacity = 0
        Task { try? await Task.sleep(for: .milliseconds(350)); f.player.pause(); f.layer.removeFromSuperlayer() }
    }
}
