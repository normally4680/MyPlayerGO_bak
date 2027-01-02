import AVKit
import PlayerEngine
import SwiftUI

/// Title and buttons, the bar, and what is pulled up from below it. The bar's
/// place always takes the presses, also while nothing of this shows.
struct Controls: View {
    /// Subtitles stay above it.
    static let height: CGFloat = 390, heightWithShelf: CGFloat = 640
    /// Over the buttons: where a panel stands.
    static func panel(_ remote: PlayerRemote) -> CGFloat { remote.showsControls ? 262 + (remote.shelves.isEmpty ? 0 : ShelfTabs.height) : 60 }
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session
    @FocusState private var isOnBar: Bool

    private var isShown: Bool { remote.showsControls && !remote.isOver }

    var body: some View {
        VStack(spacing: 0) {
            OfferView(remote: remote)
            if isShown { Header(remote: remote).padding(.bottom, 26).transition(.opacity) }
            RemoteInput(remote: remote).frame(height: 96).focused($isOnBar)
                .task(id: remote.barCalls) {
                    guard remote.barCalls > 0 else { return }
                    // Once what went is gone from the focus system too.
                    for wait in [20, 120, 300] {
                        try? await Task.sleep(for: .milliseconds(wait))
                        guard !Task.isCancelled, remote.takesPresses, !remote.barHasFocus else { return }
                        isOnBar = true
                    }
                }
                .background {
                    if isShown {
                        Group { if session.kind == .live { LiveBar(remote: remote) } else { ScrubBar(remote: remote) } }.transition(.opacity)
                    }
                }
            if isShown, !remote.shelves.isEmpty {
                ShelfTabs(remote: remote).opacity(session.engine.scrub == nil ? 1 : 0).transition(.opacity)
                if remote.shelf != nil {
                    // From one to the other they only fade, in the same place.
                    ZStack { if let shelf = remote.shelf { ShelfView(remote: remote, shelf: shelf).id(shelf).transition(.opacity) } }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .padding(.horizontal, Measure.side).padding(.bottom, 50)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

// MARK: Title and buttons

private struct Header: View {
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session
    @FocusState private var focus: PlayerPanel?

    private var engine: any PlaybackEngine { session.engine }

    private var episode: String {
        guard let i = session.item, !i.episodeLabel.isEmpty else { return "" }
        return [i.episodeLabel, i.title == session.title || i.title == i.originalTitle || i.rawName != nil ? "" : i.title].filter { !$0.isEmpty }.joined(separator: "  ")
    }
    private var title: String {
        if let name = session.item?.rawName { return name }
        guard let i = session.item, !i.episodeLabel.isEmpty, !i.originalTitle.isEmpty else { return session.title }
        return i.originalTitle
    }
    /// "4K  Dolby Vision  Dolby Atmos": what is out of the ordinary.
    private var formats: [String] {
        guard let d = engine.details, let v = d.video else { return [] }
        var all: [String] = []
        if let r = Feature.resolution(v.width, v.height), ["8K", "4K"].contains(r.label) { all.append(r.label) }
        switch v.dynamicRange { case .sdr: break; case .hdr10: all.append("HDR10"); case .hdr10Plus: all.append("HDR10+"); case .hlg: all.append("HLG"); case .dolbyVision: all.append("Dolby Vision") }
        if let a = engine.audioTracks.first(where: { $0.id == engine.selectedAudioTrack }) {
            if let o = a.objectAudio { all.append(o == .dolbyAtmos ? "Dolby Atmos" : "DTS:X") }
        }
        return all
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 48) {
            words
            Spacer(minLength: 0)
            buttons
        }
        // The picture of the search may lie there.
        .opacity(engine.scrub == nil ? 1 : 0)
        .motion(.quick, value: engine.scrub == nil)
        .onAppear { if remote.panel == nil, let o = remote.opener { focus = o } }
        .onChange(of: remote.panel == nil) { _, closed in
            guard closed, let o = remote.opener else { return }
            // They can take the focus again a moment later.
            Task { for _ in 0..<12 where focus != o && remote.panel == nil { focus = o; try? await Task.sleep(for: .milliseconds(30)) } }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let logo = session.logoURL, let i = ImageStore.shared.cached(logo)?.image {
                let s = TitleLogo.fit(i.size, 520, 120)
                Image(uiImage: Lettering.shared.light(i) ?? i).resizable().interpolation(.high).frame(width: s.width, height: s.height)
                    .accessibilityElement().accessibilityLabel(title).accessibilityIdentifier("player.title").transition(.opacity)
            } else {
                Text(verbatim: title).font(.system(size: 50, weight: .bold)).lineLimit(1).truncationMode(.middle).accessibilityIdentifier("player.title")
            }
            let second = [episode].filter { !$0.isEmpty } + formats
            if !second.isEmpty { Text(verbatim: second.joined(separator: "  ")).font(.tvBody).foregroundStyle(.white.opacity(0.72)).lineLimit(1) }
        }
        .foregroundStyle(.white).shadow(color: .black.opacity(0.45), radius: 10)
    }

    /// White is never forced on them: they turn dark under the focus.
    private var buttons: some View {
        row
            .fixedSize()
            // An open panel has the focus to itself.
            .disabled(remote.panel != nil)
            .focusSection()
            .defaultFocus($focus, session.kind == .live ? .channels : .subtitles, priority: .userInitiated)
            .onChange(of: focus) { remote.poke() }
    }

    private var row: some View {
        HStack(spacing: 24) {
            if session.kind == .live { button(.channels, .listVideo, "iptv.player.channels") }
            if session.kind == .video || !engine.subtitleTracks.isEmpty { button(.subtitles, engine.selectedSubtitleTrack == nil ? .captionsOff : .subtitles, "player.cards.subtitle") }
            if engine.audioTracks.count > (session.kind == .live ? 1 : 0) { button(.audio, .audioLines, "player.cards.audio") }
            if session.kind == .video {
                Button { remote.open(.speed) } label: {
                    let r = engine.rate
                    if abs(r - 1) < 0.01 { Icon(.gauge, size: 34) } else { Text(verbatim: PlayerText.speed(r)).font(.system(size: 24, weight: .bold)).monospacedDigit().frame(height: 34) }
                }
                .modifier(PlayerButton(remote: remote, panel: .speed))
                .focused($focus, equals: .speed).accessibilityLabel(L("player.cards.speed")).accessibilityIdentifier("player.speed")
            }
            if session.queue.items.count > 1 { button(.list, .list, "pl.episodes") }
            if session.kind == .video { button(.danmaku, .messageSquareText, "danmaku.title") }
            button(.more, .moreHorizontal, "common.more")
        }
    }

    private func button(_ p: PlayerPanel, _ icon: IconName, _ title: String) -> some View {
        Button { remote.open(p) } label: { Icon(icon, size: 34) }
            .modifier(PlayerButton(remote: remote, panel: p))
            .focused($focus, equals: p)
            .accessibilityLabel(L(title)).accessibilityIdentifier("player.\(name(p))")
    }
    private func name(_ p: PlayerPanel) -> String {
        switch p { case .channels: "channels"; case .subtitles: "subtitles"; case .audio: "audio"; case .list: "list"; case .danmaku: "danmaku"; default: "more" }
    }
}

private struct PlayerButton: ViewModifier {
    let remote: PlayerRemote
    let panel: PlayerPanel
    func body(content: Content) -> some View {
        content.buttonStyle(PictureButtonStyle(isRound: true, isOpen: remote.panel != nil && remote.opener == panel, tint: PictureButtonStyle.overFilm))
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).midX } action: { remote.places[panel] = $0 }
    }
}

/// 章节 and 选集 below the line. One press down leads to them, left and right go from one
/// to the other, and what the one with the focus holds lies below it: as the system's own
/// player has it. A single one is only a name: the press leads into it at once.
struct ShelfTabs: View {
    static let height: CGFloat = 70
    let remote: PlayerRemote
    @FocusState private var focus: PlayerRemote.Shelf?

    var body: some View {
        let all = remote.shelves
        // No container around the glass: in one it doesn't follow a button that grows under the focus.
        HStack(spacing: 20) {
            ForEach(all, id: \.self) { s in
                if all.count > 1 {
                    Button { remote.enterShelf() } label: { name(s) }
                        .buttonStyle(PictureButtonStyle(isOpen: remote.shelf == s, tint: PictureButtonStyle.overFilm, height: 56))
                        .focused($focus, equals: s)
                        .accessibilityIdentifier("player.shelf.\(s == .chapters ? "chapters" : "episodes")").accessibilityAddTraits(remote.shelf == s ? .isSelected : [])
                } else {
                    name(s).foregroundStyle(.white).padding(.horizontal, 30).frame(height: 56).playerBed(.capsule)
                }
            }
        }
        .disabled(remote.panel != nil)
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: Self.height, alignment: .bottom)
        .focusSection()
        // Up from the pictures leads to the one they belong to.
        .defaultFocus($focus, remote.shelf ?? all.first, priority: .userInitiated)
        .onChange(of: remote.shelf) { old, now in if old == nil, now != nil, all.count > 1, focus == nil { focus = now } }
        .onChange(of: focus) { _, f in
            guard let f else { return }
            remote.poke()
            if remote.shelf != f { remote.pull(f) }
        }
    }

    private func name(_ s: PlayerRemote.Shelf) -> some View { Text(verbatim: L(s == .chapters ? "player.cards.chapters" : "pl.episodes")).font(.system(size: 25, weight: .semibold)) }
}

/// What the system's player shows when a finger touches the remote while the film stands
/// still: its own wheel, though AVKit doesn't offer it to others (a store may refuse an app
/// for that). Where there is none, one drawn
/// to its measures: a ring of 52 points, 10 wide, a knob of 18, a dot of 7 where the finger is.
private struct JogWheel: View {
    let angle: Double
    var body: some View {
        Group { if SystemWheel.kind != nil { SystemWheel(angle: angle).frame(width: 80, height: 80) } else { drawn } }
            .accessibilityElement().accessibilityIdentifier("player.wheel")
    }

    private var drawn: some View {
        ZStack {
            Circle().strokeBorder(.white, lineWidth: 10).frame(width: 52, height: 52)
            Circle().fill(.white).frame(width: 18, height: 18)
            Circle().fill(.black).frame(width: 7, height: 7).offset(x: 21).rotationEffect(.radians(-angle))
        }
    }
}

private struct SystemWheel: UIViewRepresentable {
    let angle: Double
    private static let turned = "fingerPositionRotationTransform"
    /// Nil on a system that has it no more, or has it otherwise.
    static let kind: UIView.Type? = {
        _ = AVPlayerViewController.self.description()
        guard let c = NSClassFromString("AVWheelScrubberView") as? UIView.Type, c.instancesRespond(to: NSSelectorFromString("setFingerPositionRotationTransform:")), c.instancesRespond(to: NSSelectorFromString(turned)) else { return nil }
        return c
    }()
    func makeUIView(context: Context) -> UIView {
        let v = Self.kind?.init(frame: CGRect(x: 0, y: 0, width: 80, height: 80)) ?? UIView()
        v.isUserInteractionEnabled = false
        return v
    }
    /// Its dot stands at the top and turns with the clock.
    func updateUIView(_ v: UIView, context: Context) {
        if Self.kind != nil { v.setValue(NSValue(cgAffineTransform: CGAffineTransform(rotationAngle: .pi / 2 - angle)), forKey: Self.turned) }
    }
}

// MARK: The line

struct ScrubBar: View {
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session
    @State private var width: CGFloat = 1

    private var engine: any PlaybackEngine { session.engine }

    var body: some View {
        VStack(spacing: 16) {
            line.frame(height: remote.barHasFocus ? 15 : 10).frame(height: 16).motion(.quick, value: remote.barHasFocus)
            times
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
    }

    private var line: some View {
        let t = engine.timeline, total = max(t.duration, 0.001), at = min(1, max(0, remote.position / total))
        let shape = ChapterShape(starts: ChapterShape.starts(engine.chapters, total: total, width: width), width: width, cut: 2.5)
        return ZStack(alignment: .leading) {
            ForEach(Array(Self.joined(t.bufferedRanges).enumerated()), id: \.offset) { _, r in
                Rectangle().fill(.white.opacity(0.24)).frame(width: max(0, (min(r.upperBound, total) - r.lowerBound) / total * width)).offset(x: r.lowerBound / total * width)
            }
            ForEach(session.skip.segments, id: \.self) { s in
                Rectangle().fill(Color(hex: "#F5B423").opacity(0.75)).frame(width: max(3, (min(s.end, total) - s.start) / total * width)).offset(x: s.start / total * width)
            }
            Rectangle().fill(.white.opacity(remote.barHasFocus ? 1 : 0.62)).frame(width: max(0, at * width)).animation(remote.isJumping && engine.scrub == nil ? Motion.layout.animation : nil, value: at)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .mask { shape.fill(.white) }
        .glassEffect(.regular.tint(.white.opacity(0.42)), in: shape)
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width = max(1, $0) }
        .overlay(alignment: .bottomLeading) { still(at * width) }
        .overlay(alignment: .leading) { if let w = remote.wheel { JogWheel(angle: w).frame(width: 0).offset(x: at * width).transition(.scale(scale: 0.5).combined(with: .opacity)) } }
    }

    /// Pieces that touch are one: each edge would show as a seam.
    static func joined(_ ranges: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        ranges.reduce(into: []) { out, r in
            if let l = out.last, r.lowerBound - l.upperBound < 1 { out[out.count - 1] = l.lowerBound...max(l.upperBound, r.upperBound) } else { out.append(r) }
        }
    }

    private var times: some View {
        let duration = engine.timeline.duration, at = remote.position, rolls = remote.isJumping && engine.scrub == nil
        return HStack(spacing: 26) {
            digits(PlayerText.time(at), at, rolls).accessibilityIdentifier("player.time")
            if !engine.wantsToPlay { Icon(.pause, style: .solid, size: 28).transition(.opacity).accessibilityElement().accessibilityLabel(L("player.paused")) }
            if let j = remote.jumped { Text(verbatim: (j > 0 ? "+" : "−") + L("pl.seconds", ["n": Int(abs(j))])).foregroundStyle(.white.opacity(0.7)).rolling(j).transition(.opacity) }
            if let k = remote.keyframes { Text(verbatim: (k > 0 ? "+" : "−") + L("pl.keyframes", ["n": abs(k)])).foregroundStyle(.white.opacity(0.7)).rolling(Double(k)).transition(.opacity).accessibilityIdentifier("player.keyframes") }
            if engine.scrub == nil, let name = engine.chapter(at: at)?.title.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                Text(verbatim: name).foregroundStyle(.white.opacity(0.7)).lineLimit(1).contentTransition(.opacity).accessibilityIdentifier("player.chapter")
            }
            Spacer(minLength: 40)
            if duration > 0 {
                let left = max(0, duration - at)
                Text(verbatim: L("detail.finishes", ["time": PlayerText.clock(Date.now.addingTimeInterval(left / max(0.25, engine.rate)))])).foregroundStyle(.white.opacity(0.7)).fixedSize().accessibilityIdentifier("player.ends")
                // Which of the two is a setting, in 更多 too.
                if Preferences.shared.showsTotalTime { digits(PlayerText.time(duration), duration, false).accessibilityIdentifier("player.total") } else { digits("−" + PlayerText.time(left), left, rolls) }
            }
        }
        .font(.system(size: 26, weight: .semibold)).monospacedDigit()
        .motion(.quick, value: engine.wantsToPlay)
        .motion(.quick, value: engine.scrub == nil)
    }

    private func digits(_ s: String, _ value: Double, _ rolls: Bool) -> some View {
        Text(verbatim: s).contentTransition(rolls && !Motion.isReduced ? .numericText(value: value.rounded()) : .identity).animation(rolls ? Motion.quick.animation : nil, value: s).fixedSize()
    }

    /// The picture at the position being looked for, on the line.
    @ViewBuilder private func still(_ x: CGFloat) -> some View {
        if let scrub = engine.scrub {
            let w: CGFloat = 480
            VStack(spacing: 14) {
                if scrub.still != nil || engine.thumbnails.systemView != nil {
                    let size = engine.details?.video?.displaySize ?? CGSize(width: 16, height: 9)
                    // Its own height: the line it stands on has none to give.
                    let h = min(400, w / min(2.6, max(0.6, size.width / max(1, size.height))))
                    Color.black.frame(width: h * min(2.6, max(0.6, size.width / max(1, size.height))), height: h)
                        .overlay { ScrubStillView(engine: engine) }
                        .clipShape(.rect(cornerRadius: Measure.radius, style: .continuous))
                        .shadow(color: .black.opacity(0.4), radius: 24, y: 8)
                        .transition(.opacity)
                }
                HStack(spacing: 18) {
                    Text(verbatim: PlayerText.time(scrub.position)).font(.system(size: 36, weight: .semibold)).monospacedDigit()
                    if let c = engine.chapter(at: scrub.position)?.title, !c.isEmpty { Text(verbatim: c).font(.tvFacts).foregroundStyle(.white.opacity(0.75)).lineLimit(1) }
                }
                .shadow(color: .black.opacity(0.6), radius: 8)
            }
            .frame(width: w)
            .offset(x: min(max(0, x - w / 2), max(0, width - w)), y: -34)
            .transition(.opacity)
        }
    }
}

// MARK: What offers itself

/// 跳过片头 and its like, and the next episode's card. A click takes it while
/// the controls are away; with them it is one of the buttons.
private struct OfferView: View {
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session

    var body: some View {
        let offer = remote.offers, isShown = offer != nil && remote.panel == nil && remote.shelf == nil
        ZStack(alignment: .trailing) {
            if isShown, let offer {
                Group {
                    if offer == .next, let next = session.queue.next { NextCard(remote: remote, next: next) } else { pill(offer) }
                }
                .transition(.blurFade)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.bottom, isShown ? remote.showsControls ? 30 : 0 : 0)
        .motion(.fade, value: isShown ? offer : nil)
        .onChange(of: remote.offer, initial: true) { _, new in remote.offerChanged(new) }
    }

    private func pill(_ o: PlayerRemote.Offer) -> some View {
        OfferButton(remote: remote) {
            HStack(spacing: 16) {
                if let c = remote.countdown { CountRing(value: c, size: 32) } else { Icon(o == .undo ? .undo : .skipForward, style: o == .undo ? .line : .solid, size: 32) }
                Text(verbatim: o == .undo ? L("common.back") : session.segmentTitle).font(.system(size: 31, weight: .semibold))
            }
            .padding(.horizontal, 10)
        }
        .accessibilityIdentifier("player.skip")
    }
}

/// White as if it had the focus while a click would take it.
private struct OfferButton<Label: View>: View {
    let remote: PlayerRemote
    @ViewBuilder let label: Label
    var body: some View {
        if remote.showsControls {
            Button { remote.accept() } label: { label }.buttonStyle(PictureButtonStyle(tint: PictureButtonStyle.overFilm))
        } else {
            label.padding(.horizontal, 34).frame(height: 76).chosenGlass(.capsule)
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        }
    }
}

/// The next episode at the end credits, or shortly before the end.
private struct NextCard: View {
    let remote: PlayerRemote
    let next: API.MediaItem
    var body: some View {
        HStack(spacing: 28) {
            let art = next.backdropUrl.isEmpty ? next.posterUrl : next.backdropUrl
            if !art.isEmpty { RemoteImage(art, icon: .tv, adapts: true).frame(width: 270, height: 152).clipShape(.rect(cornerRadius: Measure.radius, style: .continuous)) }
            VStack(alignment: .leading, spacing: 6) {
                NextWords(next: next)
                OfferButton(remote: remote) {
                    HStack(spacing: 14) {
                        if let c = remote.countdown { CountRing(value: c, size: 28) } else { Icon(.play, style: .solid, size: 28) }
                        Text(verbatim: L("common.play")).font(.system(size: 27, weight: .semibold))
                    }
                }
                .scaleEffect(remote.showsControls ? 1 : 0.86, anchor: .leading)
                .padding(.top, 6)
            }
            .frame(maxWidth: 420, alignment: .leading)
        }
        .padding(26)
        .playerBed(RoundedRectangle(cornerRadius: 40, style: .continuous))
        .accessibilityElement(children: .contain).accessibilityIdentifier("player.next")
    }
}

private struct NextWords: View {
    let next: API.MediaItem
    var body: some View {
        Text(verbatim: L("skip.next")).font(.tvDetail.weight(.semibold)).foregroundStyle(.white.opacity(0.65))
        Text(verbatim: next.rawName ?? (next.episodeLabel.isEmpty ? next.title : next.episodeLabel + (next.title == next.originalTitle || next.title.isEmpty ? "" : "  " + next.title)))
            .font(.system(size: 29, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
    }
}

/// A ring that fills.
struct CountRing: View {
    let value: Double
    var size: CGFloat = 30
    var body: some View {
        let line = size * 0.13
        Circle().stroke(lineWidth: line).opacity(0.25)
            .overlay { Circle().trim(from: 0, to: value).stroke(style: .init(lineWidth: line, lineCap: .round)).rotationEffect(.degrees(-90)) }
            .frame(width: size - line, height: size - line).frame(width: size, height: size)
            .animation(.linear(duration: 0.5), value: value)
    }
}

/// After the last frame, when nothing follows by itself.
struct EndCard: View {
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session
    @State private var part: Double?
    @FocusState private var focus: Int?
    private static let wait = 10.0

    var body: some View {
        ZStack {
            Color.black.opacity(0.74)
            if let next = session.queue.next {
                VStack(spacing: 34) {
                    let art = next.backdropUrl.isEmpty ? next.posterUrl : next.backdropUrl
                    if !art.isEmpty { RemoteImage(art, icon: .tv, adapts: true).frame(width: 560, height: 315).clipShape(.rect(cornerRadius: 24, style: .continuous)) }
                    VStack(spacing: 8) { NextWords(next: next) }
                    HStack(spacing: 36) {
                        Button { session.playNext() } label: {
                            HStack(spacing: 14) {
                                if let part { CountRing(value: part, size: 30) } else { Icon(.play, style: .solid, size: 30) }
                                Text(verbatim: L("common.play"))
                            }
                        }
                        .focused($focus, equals: 0).accessibilityIdentifier("player.end.play")
                        Button { session.engine.play(); remote.began() } label: { HStack(spacing: 14) { Icon(.rotateCcw, size: 30); Text(verbatim: L("pl.replay")) } }.focused($focus, equals: 1)
                    }
                    .font(.system(size: 29, weight: .semibold)).buttonStyle(PictureButtonStyle())
                }
            }
        }
        .defaultFocus($focus, 0)
        .onAppear { focus = 0 }
        .onChange(of: focus) { old, _ in if old != nil { withMotion(.quick) { part = nil } } }
        .task {
            let s = AppModel.shared.settings
            guard s.skipAutoOutro, s.skipNext else { return }
            part = 0
            for i in 0...Int(Self.wait * 2) {
                guard !Task.isCancelled, part != nil else { return }
                part = Double(i) / (Self.wait * 2)
                try? await Task.sleep(for: .milliseconds(500))
            }
            if !Task.isCancelled, part != nil { session.playNext() }
        }
    }
}
