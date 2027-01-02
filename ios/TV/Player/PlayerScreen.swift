import PlayerEngine
import SwiftUI

/// The player over everything: a film or a channel with what lies on it, or
/// the page of the music.
struct PlayerScreen: View {
    let session: PlayerSession

    var body: some View {
        ZStack {
            Color.black
            if session.kind == .audio { MusicScreen(isPage: false).transition(.opacity) } else { FilmScreen(session: session).transition(.opacity) }
        }
        .motion(.fade, value: session.kind == .audio)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .environment(session)
    }
}

private struct FilmScreen: View {
    let session: PlayerSession
    @State private var remote: PlayerRemote
    @State private var curtain: Curtain
    @State private var isLate = false
    @Environment(AppModel.self) private var model
    private let display = DisplaySwitch.shared

    init(session: PlayerSession) {
        self.session = session
        _remote = State(initialValue: PlayerRemote(session: session))
        _curtain = State(initialValue: Curtain(isClosed: DisplaySwitch.shared.follows && session.kind == .video && !session.engine.hasPicture))
    }

    private var scene: Curtain.Scene {
        Curtain.Scene(follows: display.follows, isSwitching: display.isRunning, isLeaving: session.isLeaving, hasProblem: session.problem != nil, isFilm: session.kind == .video,
                      isOpening: session.isOpening, isLoading: isLoading, hasPicture: engine.hasPicture, isLate: isLate)
    }
    private var isLoading: Bool { if case .loading = engine.state { true } else { session.isOpening } }

    private var engine: any PlaybackEngine { session.engine }

    var body: some View {
        ZStack {
            OpeningArt()
            PlayerSurface(engine: engine).accessibilityIdentifier("player.picture")
            if session.kind == .video { CommentLayer(remote: remote) }
            // Under the subtitles: they stay as bright as they are.
            if remote.showsControls {
                // No darker than the words need: glass over black is only grey.
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.4), location: 0.45), .init(color: .black.opacity(0.6), location: 0.75), .init(color: .black.opacity(0.66), location: 1)], startPoint: .top, endPoint: .bottom)
                    .frame(height: remote.shelf == nil ? 560 : 860).frame(maxHeight: .infinity, alignment: .bottom).transition(.opacity)
            }
            subtitles
            RangeMark(isCovered: curtain.isClosed)
            if let r = remote.hurry { HurryMark(rate: r).transition(.blurFade) }
            if remote.showsStatistics { StatisticsCard().transition(.blurFade) }
            // A channel that is gone has its words on the bar, and the others are one press away.
            if session.problem == nil || session.kind == .live {
                Controls(remote: remote)
                PanelHost(remote: remote)
                if session.kind == .live, session.liveState.state == "failed", remote.panel == nil { NoSignal().transition(.opacity) }
                if remote.isOver { EndCard(remote: remote).transition(.blurFade) }
            } else {
                Color.black.opacity(0.45).ignoresSafeArea().transition(.opacity)
                PlayerProblem(session: session).transition(.opacity)
            }
            Flash(count: remote.flashes)
            if curtain.isClosed { Color.black.transition(.opacity).accessibilityElement().accessibilityIdentifier("player.black") }
            WaitingMark(patience: curtain.isClosed ? 3 : 0.4, isHeld: display.isRunning || session.isLeaving)
        }
        .onChange(of: scene, initial: true) { _, now in withMotion(.fade) { curtain.take(now) } }
        .task(id: isLoading || engine.hasPicture) {
            isLate = false
            guard !isLoading, !engine.hasPicture else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { isLate = true }
        }
        .onAppear { session.wayOut = { DisplaySwitch.shared.wayOut() } }
        .motion(.fade, value: session.problem)
        .motion(.fade, value: remote.showsStatistics)
        .motion(.fade, value: session.liveState.state)
        .onExitCommand { if !remote.back() { session.close() } }
        .onPlayPauseCommand { remote.playPause() }
        .onChange(of: engine.state) { _, now in if now == .ended { remote.ended() } }
        .onChange(of: session.request?.displayPath) { remote.began() }
        .onChange(of: engine.wantsToPlay, initial: true) { _, plays in
            // The screen saver may come over a picture that stands still.
            UIApplication.shared.isIdleTimerDisabled = plays
            // Whoever paused it: this remote, the iPhone, Siri.
            if !plays { remote.endHurry() }
            if !plays, engine.hasPicture, remote.panel == nil, !remote.isOver { remote.show() }
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; remote.leave() }
        #if DEBUG
        .task { await PlayerDebug.follow(remote) }
        #endif
    }

    private var subtitles: some View {
        GeometryReader { g in
            let video = engine.details?.video?.displaySize ?? CGSize(width: 16, height: 9)
            SubtitleSurface(engine: engine, input: SubtitleInput(
                style: model.subtitleStyle, picture: PictureFrame.rect(of: video, in: g.size, fills: engine.aspect == .fill),
                coded: engine.details?.video.map { CGSize(width: $0.width, height: $0.height) } ?? video,
                // Beside an open panel, not under it.
                screen: g.size, bottomInset: 0, page: remote.panel.map { g.size.width - $0.width - Measure.side - 40 },
                primary: engine.selectedSubtitleTrack, secondary: engine.selectedSecondarySubtitleTrack,
                header: engine.subtitles.assHeader, secondHeader: engine.secondarySubtitles.assHeader, fonts: engine.attachedFonts.count,
                isHidden: engine.pictureInPicture.isActive || remote.isOver || engine.scrub != nil || (session.problem != nil && session.kind != .live),
                ceiling: remote.showsControls ? g.size.height - (remote.shelf == nil ? Controls.height : Controls.heightWithShelf) : .infinity,
                sample: remote.isAdjusting ? L("pl.sample") : nil,
                light: model.subtitleStyle.light(overHDR: engine.details?.video.map { $0.dynamicRange != .sdr } ?? false)))
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The light of a picture that was taken.
private struct Flash: View {
    let count: Int
    @State private var light = 0.0
    var body: some View {
        Color.white.opacity(light).allowsHitTesting(false).accessibilityHidden(true)
            .onChange(of: count) { light = Motion.isReduced ? 0.25 : 0.7; withAnimation(.easeOut(duration: 0.45)) { light = 0 } }
    }
}

private struct SubtitleSurface: UIViewRepresentable {
    let engine: any PlaybackEngine
    let input: SubtitleInput
    func makeUIView(context: Context) -> SubtitleView { SubtitleView(engine: engine) }
    func updateUIView(_ v: SubtitleView, context: Context) { v.take(input) }
    static func dismantleUIView(_ v: SubtitleView, coordinator: ()) { v.stop() }
}

/// 弹幕 over the picture; it steps back while there is something to read.
private struct CommentLayer: View {
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session
    @AppStorage("danmakuDensity") private var density = 100

    var body: some View {
        let s = session.danmaku, isOn = s.on && !session.comments.isEmpty
        GeometryReader { g in
            let e = session.engine, video = e.details?.video?.displaySize ?? CGSize(width: 16, height: 9), all = CGRect(origin: .zero, size: g.size)
            let picture = PictureFrame.rect(of: video, in: g.size, fills: e.aspect == .fill).intersection(all)
            if isOn {
                DanmakuStage(engine: e, comments: session.comments, revision: s.rev, style: s.style, density: density, offset: Double(s.offsetMs) / 1000)
                    .frame(width: g.size.width, height: picture.height).position(x: all.midX, y: picture.midY)
                    .opacity(Double(s.style.opacity == 0 ? 80 : s.style.opacity) / 100 * (remote.showsControls ? 0.3 : 1))
                    .motion(.fade, value: remote.showsControls)
                    .transition(.opacity)
            }
        }
        .motion(.fade, value: isOn)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

// MARK: Before and beside the film

/// Until the first picture is there: the film's own art, out of focus.
private struct OpeningArt: View {
    @Environment(PlayerSession.self) private var session
    var body: some View {
        let i = session.item, art = i.map { $0.backdropUrl.isEmpty ? $0.posterUrl : $0.backdropUrl } ?? ""
        ZStack {
            Color.black
            if !session.engine.hasPicture, !art.isEmpty, session.kind == .video, session.problem == nil {
                RemoteImage(art, placeholder: false).blur(radius: 50, opaque: true).overlay(.black.opacity(0.5)).clipped().transition(.opacity)
            }
        }
        .motion(.fade, value: session.engine.hasPicture)
        .accessibilityHidden(true)
    }
}

/// It takes longer than a moment: a ring, and how fast the film comes in if
/// that is wanted.
private struct WaitingMark: View {
    /// Seconds until it shows.
    var patience = 0.4
    /// The screen is dark anyway.
    var isHeld = false
    @Environment(PlayerSession.self) private var session
    @Environment(AppModel.self) private var model
    @State private var isSlow = false

    private var isWaiting: Bool { !isHeld && session.problem == nil && (session.isOpening || session.engine.state.isWaiting) }

    var body: some View {
        ZStack {
            if isSlow {
                VStack(spacing: 24) {
                    ProgressView().controlSize(.extraLarge).tint(.white).scaleEffect(1.5).frame(width: 72, height: 72)
                    if model.settings.showNetSpeed, session.isRemote, session.speed > 0 {
                        Text(verbatim: PlayerText.network(session.speed)).font(.tvFacts).foregroundStyle(.white).rolling(session.speed)
                    }
                }
                // White on a white picture would not be seen.
                .padding(34)
                .playerBed(RoundedRectangle(cornerRadius: 40, style: .continuous))
                .transition(.opacity)
            }
        }
        .task(id: isWaiting) {
            guard isWaiting else { withMotion(.fade) { isSlow = false }; return }
            try? await Task.sleep(for: .seconds(patience))
            if !Task.isCancelled { withMotion(.fade) { isSlow = true } }
        }
        .accessibilityHidden(true)
    }
}

/// The film's dynamic range, quietly, as it starts.
private struct RangeMark: View {
    let isCovered: Bool
    @Environment(PlayerSession.self) private var session
    @Environment(AppModel.self) private var model
    @State private var shown: Feature?
    @State private var seen = ""

    private var feature: Feature? {
        guard !isCovered, session.engine.hasPicture, let v = session.engine.details?.video else { return nil }
        return switch v.dynamicRange { case .sdr: nil; case .hdr10: .hdr10; case .hdr10Plus: .hdr10plus; case .hlg: .hlg; case .dolbyVision: .dolbyVision }
    }

    var body: some View {
        ZStack {
            if let f = shown {
                HStack(spacing: 12) {
                    if f.kind == .dolbyVision { DoubleD().fill(.white).frame(width: 36, height: 24) }
                    Text(verbatim: f.kind == .dolbyVision ? "Dolby Vision" : f.label).font(.system(size: 32, weight: .medium)).tracking(0.4)
                }
                .foregroundStyle(.white.opacity(0.9)).shadow(color: .black.opacity(0.5), radius: 10, y: 2)
                .blurFade()
                .accessibilityElement(children: .ignore).accessibilityLabel(f.title).accessibilityIdentifier("player.range")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(.top, 60).padding(.trailing, Measure.side)
        .task(id: "\(session.request?.displayPath ?? "") \(feature?.id ?? "")") {
            let path = session.request?.displayPath ?? ""
            guard let feature, !model.settings.hideHdrSplash, seen != path, session.kind == .video else { return }
            seen = path
            try? await Task.sleep(for: .seconds(0.5))
            withMotion(.fade) { shown = feature }
            try? await Task.sleep(for: .seconds(3))
            withMotion(.fade) { shown = nil }
        }
    }
}

/// How fast it runs while a finger rests on the remote.
private struct HurryMark: View {
    let rate: Double
    var body: some View {
        HStack(spacing: 14) {
            Icon(.fastForward, style: .solid, size: 32)
            Text(verbatim: PlayerText.speed(rate)).font(.system(size: 29, weight: .semibold)).monospacedDigit()
        }
        .foregroundStyle(.white).padding(.horizontal, 30).frame(height: 66)
        .playerBed(Capsule())
        .accessibilityElement(children: .combine).accessibilityIdentifier("player.hurry")
        .frame(maxHeight: .infinity, alignment: .top).padding(.top, 60)
    }
}

/// What really happens, once a second.
private struct StatisticsCard: View {
    @Environment(PlayerSession.self) private var session
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: L("player.stats.title")).font(.system(size: 25, weight: .semibold)).padding(.bottom, 6)
            ForEach(Array(PlaybackFacts.statistics(session).enumerated()), id: \.offset) { _, l in
                HStack(alignment: .firstTextBaseline, spacing: 30) {
                    Text(verbatim: l.label).foregroundStyle(.white.opacity(0.6)).fixedSize()
                    Spacer(minLength: 0)
                    Text(verbatim: l.value).multilineTextAlignment(.trailing).foregroundStyle(l.warns ? Color(hex: "#FFB86B") : .white)
                }
                .font(.system(size: 23, weight: .medium)).monospacedDigit()
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 32).padding(.vertical, 26)
        .frame(width: 660)
        .playerBed(RoundedRectangle(cornerRadius: 32, style: .continuous))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.leading, Measure.side).padding(.top, 60)
        .accessibilityElement(children: .contain).accessibilityIdentifier("player.statistics")
    }
}

// MARK: What went wrong

/// A channel that is off the air; what can be done is on the bar.
private struct NoSignal: View {
    var body: some View {
        VStack(spacing: 30) {
            Icon(.tv, size: 88).foregroundStyle(.white.opacity(0.5))
            Text(verbatim: L("playback.error.live")).font(.title3.weight(.semibold)).foregroundStyle(.white)
        }
        .accessibilityElement(children: .combine).accessibilityIdentifier("player.nosignal")
    }
}

/// In plain words, with the two ways on.
struct PlayerProblem: View {
    let session: PlayerSession
    @FocusState private var retries: Bool

    private var text: String {
        switch session.problem {
        case .message(let s): s
        case .playback(let f, let server): PlaybackText.failure(f, server: server)
        case nil: ""
        }
    }

    var body: some View {
        VStack(spacing: 36) {
            Icon(.circleAlert, size: 88).foregroundStyle(.white)
            VStack(spacing: 14) {
                Text(verbatim: text).font(.title3.weight(.semibold)).foregroundStyle(.white).accessibilityIdentifier("player.problem")
                Text(verbatim: session.shownTitle).font(.tvBody).foregroundStyle(.white.opacity(0.6)).lineLimit(2)
            }
            .multilineTextAlignment(.center)
            HStack(spacing: 40) {
                Button(L("common.retry")) { session.retry() }.focused($retries).accessibilityIdentifier("player.retry")
                Button(L("common.back")) { session.close() }.accessibilityIdentifier("player.leave")
            }
            .buttonStyle(.glass)
            .padding(.top, 12)
        }
        .padding(.horizontal, 90).padding(.vertical, 60)
        .frame(minWidth: 760, maxWidth: 1100).fixedSize(horizontal: false, vertical: true)
        .playerBed(RoundedRectangle(cornerRadius: 52, style: .continuous))
        .defaultFocus($retries, true)
    }
}

// MARK: The bed

extension View {
    /// Under what lies on the picture: the system's glass, hardly tinted: words
    /// hold over a white picture, and more would hide the glass.
    func playerBed(_ shape: some Shape) -> some View { glassEffect(.regular.tint(.black.opacity(0.15)), in: shape) }

    /// What a click takes now looks as a button of glass with the focus.
    func chosenGlass(_ shape: some Shape) -> some View { foregroundStyle(.black).glassEffect(.regular.tint(.white), in: shape) }
}
