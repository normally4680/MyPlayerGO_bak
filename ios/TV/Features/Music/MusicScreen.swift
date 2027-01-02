import PlayerEngine
import SwiftUI

/// What plays when it is music: the cover large, the page in its colour, the
/// words or the queue beside it. Over everything, or as a tab while it goes on.
struct MusicScreen: View {
    /// Under the tab bar.
    let isPage: Bool
    @Environment(PlayerSession.self) private var session
    @Environment(AppModel.self) private var model
    @Environment(SongPage.self) private var song
    @State private var showsQueue = false
    @FocusState private var focus: Key?

    enum Key: Hashable { case line, shuffle, previous, play, next, again, words, queue, more }

    private var engine: any PlaybackEngine { session.engine }
    private var side: Int { showsQueue ? 2 : song.lyrics.isOpen ? 1 : 0 }

    var body: some View {
        ZStack {
            LightBackground(address: song.cover(session))
            if session.problem != nil { PlayerProblem(session: session).transition(.opacity) } else {
                HStack(spacing: 100) {
                    player.frame(width: 760)
                    if side == 1 { board.transition(.blurFade) }
                    if side == 2 { SongQueue().transition(.blurFade) }
                }
                .padding(.horizontal, 110).padding(.top, isPage ? 160 : 80).padding(.bottom, 64)
                .transition(.opacity)
            }
        }
        .foregroundStyle(.white)
        .motion(.layout, value: side)
        .motion(.fade, value: session.problem)
        .ignoresSafeArea()
        .modifier(LeavesTheCover(isPage: isPage) {
            if showsQueue { withMotion(.layout) { showsQueue = false }; focus = .queue } else if session.problem != nil { session.close() } else { session.isPresented = false }
        })
        // From the tabs too, not into the words below them.
        .defaultFocus($focus, .play, priority: .userInitiated)
    }

    // MARK: Beside it

    private var board: some View {
        LyricsView(words: song.lyrics.words) { engine.currentPosition } seek: { t in Task { await engine.seek(to: t) } }
            .frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityLabel(L("player.music.lyrics")).focusSection()
    }

    // MARK: The player

    private var player: some View {
        VStack(alignment: .leading, spacing: 30) {
            RemoteImage(song.cover(session), icon: .music, adapts: true)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 28, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 40, y: 16)
                // Steps back while nothing plays.
                .scaleEffect(engine.wantsToPlay || Motion.isReduced ? 1 : 0.9)
                .animation(Motion.isReduced ? nil : .spring(duration: 0.5, bounce: 0.28), value: engine.wantsToPlay)
                .frame(maxWidth: 620, maxHeight: .infinity, alignment: side == 0 ? .center : .leading)
                .frame(maxWidth: .infinity, alignment: side == 0 ? .center : .leading)
                .accessibilityHidden(true)
            words
            SongLine(focus: $focus)
            buttons
        }
    }

    private var words: some View {
        let album = song.info.album.isEmpty ? session.item.map { $0.originalTitle == $0.title ? "" : $0.originalTitle } ?? "" : song.info.album
        let second = [song.info.artist, album].filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: song.title(session)).font(.system(size: 42, weight: .bold)).lineLimit(1).contentTransition(.opacity).accessibilityIdentifier("player.title")
            HStack(spacing: 24) {
                if !second.isEmpty { Text(verbatim: second.joined(separator: "  ")).font(.tvBody.weight(.medium)).foregroundStyle(.white.opacity(0.7)).lineLimit(1).accessibilityIdentifier("player.artist") }
                Spacer(minLength: 0)
                Text(verbatim: PlaybackFacts.song(engine, song.info)).font(.tvDetail.weight(.medium)).monospacedDigit().foregroundStyle(.white.opacity(0.5)).fixedSize()
            }
        }
        .motion(.fade, value: song.title(session))
    }

    private var buttons: some View {
        let many = session.queue.items.count > 1
        return HStack(spacing: 22) {
            button(.shuffle, .shuffle, "pl.shuffle", isOn: session.isShuffled, isIdle: !many) { withMotion(.quick) { session.setShuffled(!session.isShuffled) } }
            button(.previous, .skipBack, "common.previous", solid: true) { if engine.currentPosition > 5 || session.queue.previous == nil { Task { await engine.seek(to: 0) } } else { session.playPrevious() } }
            button(.play, engine.wantsToPlay ? .pause : .play, engine.wantsToPlay ? "common.pause" : "common.play", solid: true) { engine.togglePlayPause() }
            button(.next, .skipForward, "common.next", solid: true, isIdle: session.queue.next == nil && session.repeats != .all) { session.playNext() }
            button(.again, session.repeats == .one ? .repeat1 : .repeat, "pl.repeat.\(session.repeats.rawValue)", isOn: session.repeats != .off) {
                withMotion(.quick) { session.repeats = session.repeats == .off ? .all : session.repeats == .all ? .one : .off }
            }
            Spacer(minLength: 0)
            button(.words, .quote, song.lyrics.isOpen ? "player.music.lyricsOff" : "player.music.lyrics", isOn: side == 1) {
                if showsQueue { withMotion(.layout) { showsQueue = false }; if model.settings.lyricsOff { model.settings.lyricsOff = false }; return }
                // Switched on already, and there are none.
                if !model.settings.lyricsOff, song.lyrics.areMissing { Toast.show(L("player.music.lyricsNone"), icon: .quote) } else { model.settings.lyricsOff.toggle() }
            }
            if many { button(.queue, .list, "pl.queue", isOn: showsQueue) { withMotion(.layout) { showsQueue.toggle() } } }
            more
        }
        .focusSection()
    }

    private func button(_ k: Key, _ icon: IconName, _ title: String, isOn: Bool = false, solid: Bool = false, isIdle: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(icon, style: solid ? .solid : .line, size: 36)
                // Switched on: a dot, as the bed says where the focus is.
                .overlay(alignment: .bottom) { Circle().frame(width: 7, height: 7).offset(y: 12).opacity(isOn ? 1 : 0) }
                .opacity(isIdle ? 0.3 : 1)
        }
        .buttonBorderShape(.circle).disabled(isIdle).focused($focus, equals: k)
        .accessibilityLabel(L(title)).accessibilityAddTraits(isOn ? .isSelected : []).accessibilityIdentifier("music.\(k)")
    }

    /// Speed and 睡眠定时器, the system's menus.
    private var more: some View {
        let t = session.sleepTimer
        return Menu {
            Picker(L("player.cards.speed"), selection: Binding { engine.rate } set: { engine.rate = $0 }) {
                ForEach([0.75, 1, 1.25, 1.5, 2].filter { engine.rateRange.contains($0) }, id: \.self) { Text(verbatim: PlayerText.speed($0)).tag($0) }
            }
            .pickerStyle(.menu)
            Picker(L("pl.sleep"), selection: Binding { t.choice } set: { t.set($0) }) {
                Text(verbatim: L("common.off")).tag(SleepTimer.Choice?.none)
                ForEach(SleepTimer.minutes, id: \.self) { Text(verbatim: L("pl.minutes", ["n": $0])).tag(SleepTimer.Choice?.some(.minutes($0))) }
                Text(verbatim: L("pl.sleepEnd")).tag(SleepTimer.Choice?.some(.end))
            }
            .pickerStyle(.menu)
            Button(role: .destructive) { session.close() } label: { Label(L("pl.stop"), icon: .x) }
        } label: { Icon(.moreHorizontal, size: 36) }
            .buttonBorderShape(.circle).focused($focus, equals: .more)
            .accessibilityLabel(L("common.more")).accessibilityIdentifier("music.more")
    }
}

/// Back closes the cover; a tab leaves that to the tab bar.
private struct LeavesTheCover: ViewModifier {
    let isPage: Bool
    let leave: () -> Void
    @Environment(PlayerSession.self) private var session
    func body(content: Content) -> some View { if isPage { content } else {
            content.onExitCommand(perform: leave)
                // The app's own is behind the cover and hears nothing.
                .onPlayPauseCommand { session.problem == nil ? session.engine.togglePlayPause() : session.retry() }
        } }
}

/// Where the song is. With the ring on it left and right move in it.
private struct SongLine: View {
    var focus: FocusState<MusicScreen.Key?>.Binding
    @Environment(PlayerSession.self) private var session
    @AppStorage("musicLineTotal") private var showsTotal = false

    private func jump(_ by: Double) {
        let e = session.engine
        Task { await e.seek(to: min(max(0, e.currentPosition + by), max(0, e.timeline.duration - 1))) }
    }

    var body: some View {
        let e = session.engine, t = e.timeline, isFocused = focus.wrappedValue == .line
        VStack(spacing: 12) {
            GeometryReader { g in
                Capsule().fill(.white.opacity(0.24)).overlay(alignment: .leading) { Rectangle().fill(.white).frame(width: g.size.width * t.progress) }.clipShape(.capsule)
            }
            .frame(height: isFocused ? 14 : 8).frame(height: 14)
            HStack {
                Text(verbatim: PlayerText.time(t.position))
                Spacer()
                Text(verbatim: showsTotal ? PlayerText.time(t.duration) : "−" + PlayerText.time(max(0, t.duration - t.position)))
            }
            .font(.tvDetail.weight(.medium)).monospacedDigit().foregroundStyle(.white.opacity(isFocused ? 1 : 0.65))
        }
        .motion(.quick, value: isFocused)
        .contentShape(.rect)
        .focusable(e.canSeek).focused(focus, equals: .line)
        .onMoveCommand { d in if d == .right { jump(10) } }
        .takesLeft(isFocused) { focus.wrappedValue = .line } step: { jump(-10) }
        .onTapGesture { showsTotal.toggle() }
        .accessibilityElement(children: .combine).accessibilityIdentifier("music.line")
    }
}

/// The songs before and after, beside the player.
private struct SongQueue: View {
    @Environment(PlayerSession.self) private var session
    @FocusState private var focus: Int?

    var body: some View {
        let q = session.queue
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 20) {
                Text(verbatim: L("pl.queue")).font(.tvRow)
                Text(verbatim: L("player.playlist.songOf", ["n": q.index + 1, "count": q.items.count])).font(.tvDetail).monospacedDigit().foregroundStyle(.white.opacity(0.6))
            }
            .padding(.leading, 24)
            ScrollViewReader { r in
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(q.items.enumerated()), id: \.offset) { n, i in
                            let on = n == q.index
                            Button { if on { session.engine.togglePlayPause() } else { session.play(fromQueue: i) } } label: {
                                HStack(spacing: 22) {
                                    ZStack { if on { Icon(.audioLines, size: 30) } else { Text(verbatim: "\(n + 1)").font(.tvCard).monospacedDigit().opacity(0.55) } }.frame(width: 48)
                                    Text(verbatim: i.title).font(.system(size: 28, weight: on ? .semibold : .medium)).lineLimit(1)
                                    Spacer(minLength: 20)
                                    if i.durationSec > 0 { Text(verbatim: PlayerText.time(Double(i.durationSec))).font(.tvCard).monospacedDigit().opacity(0.6) }
                                }
                            }
                            .buttonStyle(PanelRowStyle()).focused($focus, equals: n).id(n)
                            .accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityIdentifier("music.queue.\(n)")
                        }
                    }
                    .padding(.vertical, 20)
                }
                .scrollIndicators(.hidden)
                .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.03), .init(color: .black, location: 0.95), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
                .task { r.scrollTo(q.index, anchor: .center); focus = q.index }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusSection().defaultFocus($focus, q.index, priority: .userInitiated)
    }
}

/// Reads the song that plays, for its page and for the system's own display,
/// wherever one is in the app.
struct FollowsTheSong: ViewModifier {
    let song: SongPage
    @Environment(PlayerSession.self) private var session
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        let isMusic = session.kind == .audio && session.isActive, cover = isMusic ? song.cover(session) : ""
        content
            .task(id: isMusic ? SongPage.mark(session) : "") { if isMusic { await song.readInfo(session); await publish() } }
            .task(id: isMusic ? "\(SongPage.mark(session)) \(model.settings.lyricsOff)" : "") { if isMusic { await song.followWords(session, on: !model.settings.lyricsOff) } }
            .task(id: cover) { if isMusic { await song.takeTone(cover); await publish() } }
    }

    private func publish() async {
        guard !Task.isCancelled, session.engine.details != nil else { return }
        let i = song.info, cover = song.cover(session)
        let picture = cover.isEmpty ? nil : await ImageStore.shared.load(cover, pixels: 600)?.image
        guard !Task.isCancelled, session.kind == .audio else { return }
        session.engine.nowPlaying = NowPlayingItem(title: song.title(session), subtitle: i.artist.isEmpty ? nil : i.artist, album: i.album.isEmpty ? nil : i.album, artwork: picture)
    }
}
