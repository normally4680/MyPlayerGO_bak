import SwiftUI
import UIKit

/// The programme guide: channels down, hours across. In UIKit, for lists of
/// tens of thousands of channels: only what is on the screen exists, and the
/// system's focus moves and scrolls it. The channels stay at the left, the hours
/// on top, and all rows share one place in time.
struct GuideGrid: UIViewControllerRepresentable {
    struct Spot: Hashable { var channel: API.ChannelView; var programme: API.Programme? }

    let channels: [API.ChannelView]
    let list: String
    let now: Date
    let playing: String?
    /// The player is over it.
    let isCovered: Bool
    let favorites: Set<String>
    let guide: (String) -> ChannelGuide
    let focused: (Spot) -> Void
    let chosen: (Spot) -> Void
    let menu: (Spot) -> [UIAction]

    func makeUIViewController(context: Context) -> GuideController { GuideController(self) }
    func updateUIViewController(_ c: GuideController, context: Context) { c.take(self) }
}

/// Points on the screen.
enum GuideMeasure {
    static let head: CGFloat = 400, row: CGFloat = 94, hours: CGFloat = 56
    static let minute: CGFloat = 8
    static let span = 25
    static var width: CGFloat { CGFloat(span * 60) * minute }
    static func origin(_ now: Date) -> Date { Date(timeIntervalSince1970: ((now.timeIntervalSince1970 - 300) / 1800).rounded(.down) * 1800) }
    static func x(_ ms: Int, from start: Date) -> CGFloat { CGFloat(ms - start.ms) / 60000 * minute }
}

final class GuideController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate {
    private(set) var data: GuideGrid
    private(set) var start: Date
    /// What all rows show at their left edge.
    private(set) var offset: CGFloat = 0
    /// The place in time the focus keeps while it goes up and down.
    private(set) var anchor: CGFloat = 0
    /// The channel whose row has the focus.
    private(set) var current: String?

    private let rows: UICollectionView
    private let hours = UIView(), hourRow = UIView(), day = UILabel()
    /// Everything below the hours; it runs out softly above and below.
    private let board = UIView(), fade = CAGradientLayer()
    private let mark = UIView(), clock = UILabel(), clocks = UIView(), marks = UIView()
    private var isMoving = false
    /// The channel the player is at.
    private var played: String?
    /// Where the focus is led to at this moment.
    private var wanted: UIView?

    init(_ d: GuideGrid) {
        data = d
        start = GuideMeasure.origin(d.now)
        let l = UICollectionViewFlowLayout()
        l.minimumLineSpacing = 0
        l.minimumInteritemSpacing = 0
        rows = UICollectionView(frame: .zero, collectionViewLayout: l)
        super.init(nibName: nil, bundle: nil)
        anchor = max(0, GuideMeasure.x(d.now.ms, from: start))
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        rows.backgroundColor = .clear
        rows.showsVerticalScrollIndicator = false
        rows.contentInsetAdjustmentBehavior = .never
        rows.contentInset = UIEdgeInsets(top: 8, left: 0, bottom: 80, right: 0)
        rows.dataSource = self; rows.delegate = self
        rows.register(GuideRow.self, forCellWithReuseIdentifier: "row")
        rows.accessibilityIdentifier = "guide.grid"
        fade.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        board.layer.mask = fade
        view.addSubview(board)
        // Behind the programmes: it is seen through them, and never on their words.
        marks.clipsToBounds = true; marks.isUserInteractionEnabled = false
        mark.backgroundColor = UIColor.white.withAlphaComponent(0.5)
        marks.addSubview(mark)
        board.addSubview(marks)
        board.addSubview(rows)
        hours.clipsToBounds = true
        hours.addSubview(hourRow)
        view.addSubview(hours)
        day.font = .systemFont(ofSize: 25, weight: .semibold); day.textColor = .white
        view.addSubview(day)
        clocks.clipsToBounds = true; clocks.isUserInteractionEnabled = false
        view.addSubview(clocks)
        clock.font = .monospacedDigitSystemFont(ofSize: 23, weight: .bold); clock.textColor = .black; clock.textAlignment = .center
        clock.backgroundColor = .white; clock.layer.cornerRadius = 19; clock.clipsToBounds = true
        clocks.addSubview(clock)
        writeHours()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let b = view.bounds, x = Measure.side + GuideMeasure.head
        guard b.width > 0 else { return }
        board.frame = CGRect(x: 0, y: GuideMeasure.hours - 6, width: b.width, height: max(0, b.height - GuideMeasure.hours + 6))
        rows.frame = board.bounds
        hours.frame = CGRect(x: x, y: 0, width: b.width - x, height: GuideMeasure.hours)
        day.frame = CGRect(x: Measure.side, y: 0, width: GuideMeasure.head - 20, height: GuideMeasure.hours - 8)
        clocks.frame = CGRect(x: x - 50, y: 0, width: b.width - x + 50, height: GuideMeasure.hours)
        marks.frame = CGRect(x: x - 50, y: 0, width: b.width - x + 50, height: board.bounds.height)
        let l = rows.collectionViewLayout as! UICollectionViewFlowLayout, size = CGSize(width: b.width, height: GuideMeasure.row)
        if l.itemSize != size { l.itemSize = size }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        fade.frame = board.bounds
        fade.locations = [0, NSNumber(value: 14 / Double(max(1, board.bounds.height))), 0.88, 1]
        CATransaction.commit()
        place()
    }

    // MARK: What it shows

    func take(_ d: GuideGrid) {
        let old = data
        data = d
        guard isViewLoaded else { return }
        // The hours move on while the page stays open.
        let isLate = d.now.timeIntervalSince(start) > 5400
        if isLate {
            let by = GuideMeasure.origin(d.now)
            offset = max(0, offset - GuideMeasure.x(by.ms, from: start)); anchor = max(0, anchor - GuideMeasure.x(by.ms, from: start))
            start = by
            writeHours()
        }
        if old.list != d.list {
            (offset, current) = (0, nil)
            anchor = max(0, GuideMeasure.x(d.now.ms, from: start))
            rows.setContentOffset(CGPoint(x: 0, y: -8), animated: false)
            UIView.transition(with: rows, duration: 0.25, options: .transitionCrossDissolve) { self.rows.reloadData() }
        } else if old.channels != d.channels {
            // The same channels with other programmes: the rows stay, and the focus.
            if old.channels.map(\.id) != d.channels.map(\.id) { rows.reloadData() } else { refresh() }
        } else if isLate || old.now != d.now || old.playing != d.playing || old.favorites != d.favorites { refresh() }
        place()
        if d.isCovered, let p = d.playing { played = p }
        if !d.isCovered, let p = played { played = nil; land(on: p) }
    }

    /// Another channel was chosen in the player: its row has the focus then.
    private func land(on id: String) {
        guard id != current, let i = data.channels.firstIndex(where: { $0.id == id }) else { return }
        let at = IndexPath(item: i, section: 0)
        rows.scrollToItem(at: at, at: .centeredVertically, animated: false)
        Task { [weak self] in
            // Not before the player is gone: until then nothing here can have it.
            for _ in 0..<15 {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, !self.data.isCovered, self.current != id, self.data.channels.indices.contains(i), self.data.channels[i].id == id else { return }
                self.rows.scrollToItem(at: at, at: .centeredVertically, animated: false)
                self.rows.layoutIfNeeded()
                self.wanted = (self.rows.cellForItem(at: at) as? GuideRow)?.landingCell
                self.setNeedsFocusUpdate()
                self.updateFocusIfNeeded()
                self.wanted = nil
            }
        }
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { wanted.map { [$0] } ?? super.preferredFocusEnvironments }

    private func refresh() { for case let r as GuideRow in rows.visibleCells { if let i = rows.indexPath(for: r), i.item < data.channels.count { r.show(data.channels[i.item], in: self) } } }

    private func writeHours() {
        hourRow.subviews.forEach { $0.removeFromSuperview() }
        for i in 0..<GuideMeasure.span * 2 {
            let t = start.addingTimeInterval(Double(i) * 1800), l = UILabel(), c = Calendar.current.dateComponents([.hour, .minute], from: t)
            l.font = .monospacedDigitSystemFont(ofSize: 25, weight: .medium)
            l.textColor = UIColor.white.withAlphaComponent(0.55)
            l.text = LiveTime.clock(t.ms) + (i > 0 && c.hour == 0 && c.minute == 0 ? "  " + LiveTime.day(t) : "")
            l.sizeToFit()
            l.frame.origin = CGPoint(x: CGFloat(i) * 30 * GuideMeasure.minute + 6, y: (GuideMeasure.hours - 8 - l.bounds.height) / 2)
            hourRow.addSubview(l)
        }
    }

    /// The hours and the line of the present, where the rows are.
    private func place() {
        hourRow.transform = CGAffineTransform(translationX: -offset, y: 0)
        let x = 50 + GuideMeasure.x(data.now.ms, from: start) - offset
        mark.frame = CGRect(x: x - 1, y: 0, width: 2, height: marks.bounds.height)
        clock.text = LiveTime.clock(data.now.ms)
        clock.frame = CGRect(x: x - 44, y: 5, width: 88, height: 38)
        let isGone = x < 6
        if (mark.alpha == 0) != isGone { UIView.animate(withDuration: 0.2) { self.mark.alpha = isGone ? 0 : 1; self.clock.alpha = isGone ? 0 : 1 } }
        // The mark takes the place of an hour it would lie on.
        for l in hourRow.subviews { l.alpha = abs(l.frame.midX - (offset + x - 50)) < 58 + l.bounds.width / 2 ? 0 : 1 }
        day.text = LiveTime.day(start.addingTimeInterval(Double(offset / GuideMeasure.minute) * 60 + 1800))
    }

    // MARK: Rows

    func collectionView(_ v: UICollectionView, numberOfItemsInSection section: Int) -> Int { data.channels.count }
    func collectionView(_ v: UICollectionView, cellForItemAt i: IndexPath) -> UICollectionViewCell {
        let c = v.dequeueReusableCell(withReuseIdentifier: "row", for: i) as! GuideRow
        c.show(data.channels[i.item], in: self)
        return c
    }
    /// Its programmes have the focus, not the row.
    func collectionView(_ v: UICollectionView, canFocusItemAt i: IndexPath) -> Bool { false }

    // MARK: From the rows

    /// The row with the focus was scrolled: all others and the hours go along.
    func moved(_ row: GuideRow, to x: CGFloat) {
        guard !isMoving, x != offset else { return }
        isMoving = true
        offset = x
        for case let r as GuideRow in rows.visibleCells where r !== row { r.follow(x) }
        place()
        isMoving = false
    }

    func focused(_ s: GuideGrid.Spot, left: CGFloat, isAcross: Bool) {
        if isAcross || current == nil { anchor = left }
        current = s.channel.id
        for case let r as GuideRow in rows.visibleCells { r.isCurrent = r.channel?.id == current }
        data.focused(s)
    }
}

/// One channel: its head, and its programmes on a line of their own.
final class GuideRow: UICollectionViewCell, UICollectionViewDataSource, UICollectionViewDelegate {
    private(set) var channel: API.ChannelView?
    /// While the focus is elsewhere it may only come to the programme at the
    /// guide's place in time, and nothing scrolls for it.
    var isCurrent = false {
        didSet {
            guard line.isScrollEnabled != isCurrent else { return }
            // Not before the focus has arrived: it would scroll to where a long programme begins.
            if isCurrent { DispatchQueue.main.async { [weak self] in if let self { self.line.isScrollEnabled = self.isCurrent } } } else { line.isScrollEnabled = false }
        }
    }

    private weak var guide: GuideController?
    private let time = TimeLayout()
    private let line: UICollectionView
    private let head = UIHostingConfigurationView()
    private var programmes: [API.Programme] = []
    private var loading: Task<Void, Never>?

    override init(frame: CGRect) {
        line = UICollectionView(frame: .zero, collectionViewLayout: time)
        super.init(frame: frame)
        line.backgroundColor = .clear
        line.showsHorizontalScrollIndicator = false
        line.contentInsetAdjustmentBehavior = .never
        line.isScrollEnabled = false
        line.dataSource = self; line.delegate = self
        line.register(ProgrammeCell.self, forCellWithReuseIdentifier: "p")
        contentView.addSubview(head)
        contentView.addSubview(line)
    }
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        let x = Measure.side + GuideMeasure.head
        head.frame = CGRect(x: Measure.side, y: 0, width: GuideMeasure.head - 16, height: bounds.height)
        line.frame = CGRect(x: x, y: 0, width: max(0, bounds.width - x), height: bounds.height)
        if let g = guide { follow(g.offset) }
    }

    override func prepareForReuse() { super.prepareForReuse(); loading?.cancel(); loading = nil; isCurrent = false }

    func show(_ c: API.ChannelView, in g: GuideController) {
        let isNew = channel?.id != c.id
        (channel, guide) = (c, g)
        head.show(GuideHead(channel: c, isPlaying: g.data.playing == c.id, isFavorite: g.data.favorites.contains(c.id)))
        isCurrent = g.current == c.id
        let full = g.data.guide(c.id)
        // Until all are there: the two the list knows.
        put(full.programmes ?? [c.now, c.next].compactMap { $0 }, start: g.start, isNew: isNew)
        if loading == nil || isNew {
            loading?.cancel()
            loading = Task { [weak self] in
                await full.load()
                guard !Task.isCancelled, let self, self.channel?.id == c.id, let g = self.guide else { return }
                self.loading = nil
                if let all = full.programmes { self.put(all, start: g.start, isNew: false) }
            }
        }
        follow(g.offset)
    }

    private func put(_ all: [API.Programme], start: Date, isNew: Bool) {
        let end = start.ms + GuideMeasure.span * 3_600_000
        let left = all.filter { $0.stop > start.ms && $0.start < end && $0.stop > $0.start }
        if !isNew, left == programmes, time.start == start {
            for case let c as ProgrammeCell in line.visibleCells { if let i = line.indexPath(for: c) { fill(c, i.item) } }
            return
        }
        // What has the focus keeps it, also when others come before or after it.
        let kept = line.visibleCells.first { $0.isFocused }.flatMap { line.indexPath(for: $0) }.flatMap { programmes.indices.contains($0.item) ? programmes[$0.item].start : nil }
        programmes = left
        time.start = start
        time.set(left.map { (GuideMeasure.x($0.start, from: start), GuideMeasure.x($0.stop, from: start)) })
        returning = kept
        line.reloadData()
        line.layoutIfNeeded()
        returning = nil
    }
    private var returning: Int?

    func follow(_ x: CGFloat) {
        if line.contentOffset.x != x { line.contentOffset.x = x }
        stick()
    }

    /// The words of a long programme stay in sight.
    private func stick() { for case let c as ProgrammeCell in line.visibleCells { c.stick(line.contentOffset.x) } }

    /// The programme at the guide's place in time, else the nearest.
    private var landing: Int {
        guard let g = guide, !programmes.isEmpty else { return 0 }
        let a = max(g.anchor, g.offset) + 1
        return time.spans.indices.min { distance(time.spans[$0], a) < distance(time.spans[$1], a) } ?? 0
    }
    var landingCell: UIView? { line.cellForItem(at: IndexPath(item: landing, section: 0)) }
    private func distance(_ s: (CGFloat, CGFloat), _ x: CGFloat) -> CGFloat { x < s.0 ? s.0 - x : x > s.1 ? x - s.1 : 0 }

    private func spot(_ i: Int) -> GuideGrid.Spot { GuideGrid.Spot(channel: channel ?? .init(), programme: programmes.indices.contains(i) ? programmes[i] : nil) }

    // MARK: Programmes

    /// A channel without any has one long cell that says so: it can be watched too.
    func collectionView(_ v: UICollectionView, numberOfItemsInSection section: Int) -> Int { max(1, programmes.count) }
    func collectionView(_ v: UICollectionView, cellForItemAt i: IndexPath) -> UICollectionViewCell {
        let c = v.dequeueReusableCell(withReuseIdentifier: "p", for: i) as! ProgrammeCell
        fill(c, i.item)
        c.stick(v.contentOffset.x)
        return c
    }
    private func fill(_ c: ProgrammeCell, _ i: Int) {
        guard let g = guide else { return }
        let isKnown = channel.map { g.data.guide($0.id).programmes != nil } ?? true
        c.show(programmes.indices.contains(i) ? programmes[i] : nil, now: g.data.now, start: g.start, isKnown: isKnown, channel: channel?.name ?? "")
    }

    func collectionView(_ v: UICollectionView, canFocusItemAt i: IndexPath) -> Bool { isCurrent || i.item == landing }
    func indexPathForPreferredFocusedView(in v: UICollectionView) -> IndexPath? {
        let i = returning.flatMap { s in programmes.firstIndex { $0.start == s } } ?? landing
        return IndexPath(item: i, section: 0)
    }
    func collectionView(_ v: UICollectionView, didUpdateFocusIn context: UICollectionViewFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        guard let i = context.nextFocusedIndexPath, context.nextFocusedView?.isDescendant(of: v) == true else { return }
        let from = context.previouslyFocusedView?.isDescendant(of: v) == true
        let left = time.spans.indices.contains(i.item) ? time.spans[i.item].0 : line.contentOffset.x
        guide?.focused(spot(i.item), left: max(0, left), isAcross: from)
    }
    func collectionView(_ v: UICollectionView, didSelectItemAt i: IndexPath) { guide?.data.chosen(spot(i.item)) }
    func collectionView(_ v: UICollectionView, contextMenuConfigurationForItemsAt all: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let i = all.first, let g = guide else { return nil }
        let items = g.data.menu(spot(i.item))
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in UIMenu(children: items) }
    }
    func scrollViewDidScroll(_ s: UIScrollView) { stick(); if isCurrent { guide?.moved(self, to: s.contentOffset.x) } }
}

/// Programmes where their time is.
private final class TimeLayout: UICollectionViewLayout {
    var start = Date.distantPast
    private(set) var spans: [(CGFloat, CGFloat)] = []

    func set(_ all: [(CGFloat, CGFloat)]) {
        spans = all.isEmpty ? [(0, GuideMeasure.width)] : all.map { (max(0, $0.0), min(GuideMeasure.width, $0.1)) }
        invalidateLayout()
    }

    override var collectionViewContentSize: CGSize { CGSize(width: GuideMeasure.width, height: collectionView?.bounds.height ?? 0) }
    override func shouldInvalidateLayout(forBoundsChange b: CGRect) -> Bool { b.height != collectionView?.bounds.height }
    override func layoutAttributesForItem(at i: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard spans.indices.contains(i.item) else { return nil }
        let a = UICollectionViewLayoutAttributes(forCellWith: i), s = spans[i.item]
        a.frame = CGRect(x: s.0, y: 0, width: max(12, s.1 - s.0), height: collectionView?.bounds.height ?? 0)
        return a
    }
    override func layoutAttributesForElements(in r: CGRect) -> [UICollectionViewLayoutAttributes]? {
        spans.indices.filter { spans[$0].1 > r.minX && spans[$0].0 < r.maxX }.compactMap { layoutAttributesForItem(at: IndexPath(item: $0, section: 0)) }
    }
}

private final class ProgrammeCell: UICollectionViewCell {
    private let plate = UIView(), gone = UIView(), title = UILabel(), times = UILabel()
    private var isOn = false, isBlank = false, part: CGFloat = 0, shift: CGFloat = 0
    private static let gap: CGFloat = 5, pad: CGFloat = 20

    override init(frame: CGRect) {
        super.init(frame: frame)
        plate.layer.cornerRadius = 16; plate.layer.cornerCurve = .continuous; plate.clipsToBounds = true
        contentView.addSubview(plate)
        plate.addSubview(gone); plate.addSubview(title); plate.addSubview(times)
        times.font = .monospacedDigitSystemFont(ofSize: 23, weight: .regular)
        isAccessibilityElement = true; accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { nil }

    func show(_ p: API.Programme?, now: Date, start: Date, isKnown: Bool, channel: String) {
        isOn = p?.isOn(at: now) ?? false
        isBlank = p == nil
        title.text = p?.title ?? (isKnown ? L("iptv.noGuide") : "")
        title.font = .systemFont(ofSize: 27, weight: isOn ? .semibold : .medium)
        times.text = p?.times
        part = p.map { max(0, GuideMeasure.x(now.ms, from: start) - max(0, GuideMeasure.x($0.start, from: start))) } ?? 0
        accessibilityLabel = [channel, p?.title ?? L("iptv.noGuide"), p?.times ?? ""].joined(separator: ", ")
        accessibilityIdentifier = isOn ? "guide.now.\(channel)" : p == nil ? "guide.none.\(channel)" : "guide.programme"
        colour()
        setNeedsLayout()
    }

    func stick(_ x: CGFloat) {
        let s = min(max(0, x - frame.minX), max(0, bounds.width - 170))
        if s != shift { shift = s; setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let g = isFocused ? 1 : Self.gap
        plate.frame = bounds.insetBy(dx: min(g, bounds.width / 2 - 2), dy: g + 1)
        gone.frame = CGRect(x: 0, y: 0, width: max(0, part - g), height: plate.bounds.height)
        let x = shift + Self.pad, w = max(0, plate.bounds.width - x - 12)
        let isNarrow = plate.bounds.width < 130
        times.isHidden = isNarrow || isBlank
        title.isHidden = plate.bounds.width < 64
        title.frame = CGRect(x: x, y: times.isHidden ? 0 : 8, width: w, height: times.isHidden ? plate.bounds.height : 36)
        times.frame = CGRect(x: x, y: 44, width: w, height: 30)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        guard context.nextFocusedView === self || context.previouslyFocusedView === self else { return }
        layer.zPosition = isFocused ? 1 : 0
        coordinator.addCoordinatedAnimations { self.colour(); self.setNeedsLayout(); self.layoutIfNeeded() }
    }

    private func colour() {
        let f = isFocused
        plate.backgroundColor = f ? UIColor(white: 0.96, alpha: 1) : UIColor.white.withAlphaComponent(isBlank ? 0.035 : isOn ? 0.13 : 0.065)
        gone.backgroundColor = isOn ? (f ? UIColor.black.withAlphaComponent(0.08) : UIColor.white.withAlphaComponent(0.1)) : .clear
        title.textColor = f ? .black : UIColor.white.withAlphaComponent(isBlank ? 0.4 : isOn ? 1 : 0.85)
        times.textColor = f ? UIColor.black.withAlphaComponent(0.6) : UIColor.white.withAlphaComponent(0.5)
    }
}

/// The channel at the left of its row.
private struct GuideHead: View {
    let channel: API.ChannelView
    let isPlaying, isFavorite: Bool
    var body: some View {
        HStack(spacing: 20) {
            LogoTile(address: channel.logo, radius: 12, pad: 0.16).frame(width: 124, height: 70)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: channel.name).font(.system(size: 26, weight: .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.85)
                HStack(spacing: 10) {
                    Text(verbatim: "\(channel.number)").monospacedDigit()
                    if isFavorite { Icon(.heart, style: .solid, size: 20) }
                    if isPlaying { Icon(.audioLines, size: 22) }
                }
                .font(.tvDetail).foregroundStyle(.white.opacity(0.5))
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
        .ignoresSafeArea()
    }
}

/// SwiftUI in a cell that stays the same view.
private final class UIHostingConfigurationView: UIView {
    private var content: (UIView & UIContentView)?
    func show(_ v: GuideHead) {
        let c = UIHostingConfiguration { v }.margins(.all, 0)
        if let content { content.configuration = c } else {
            let n = c.makeContentView()
            content = n
            addSubview(n)
        }
        setNeedsLayout()
    }
    override func layoutSubviews() { super.layoutSubviews(); content?.frame = bounds }
}
