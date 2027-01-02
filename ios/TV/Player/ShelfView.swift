import PlayerEngine
import SwiftUI

/// Chapters or episodes as a row of pictures below the bar.
struct ShelfView: View {
    let remote: PlayerRemote
    let shelf: PlayerRemote.Shelf
    @Environment(PlayerSession.self) private var session
    @Environment(AppModel.self) private var model
    @State private var pictures = ChapterStills()
    @FocusState private var focus: Int?
    static let card = CGSize(width: 320, height: 180), inset = Measure.side

    private var current: Int {
        switch shelf {
        case .chapters: session.engine.chapters.lastIndex { $0.start <= session.engine.timeline.position + 0.01 } ?? 0
        case .episodes: session.queue.index
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { r in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 36) {
                        switch shelf {
                        case .chapters: chapters
                        case .episodes: episodes
                        }
                    }
                    .padding(.horizontal, Self.inset).padding(.vertical, 24)
                }
                .scrollIndicators(.hidden).scrollClipDisabled()
                .padding(.horizontal, -Measure.side)
                .frame(height: Self.card.height + 48)
                .task {
                    r.scrollTo(current, anchor: .center)
                    // With several the name has the focus first.
                    if remote.shelves.count < 2 { focus = current }
                }
                .onChange(of: remote.shelfCalls) { focus = current }
            }
        }
        .focusSection()
        .defaultFocus($focus, current, priority: .userInitiated)
        .onChange(of: focus) { remote.poke() }
        .task(id: session.engine.chapters.count) { if shelf == .chapters { await pictures.fetch(session.engine, film: session.request?.displayPath ?? "") } }
    }

    private var chapters: some View {
        let all = session.engine.chapters, now = current
        return ForEach(Array(all.enumerated()), id: \.offset) { n, c in
            card(n, title: c.title.isEmpty ? L("player.chapterN", ["n": n + 1]) : c.title, detail: PlayerText.time(c.start), isOn: n == now, progress: 0) { remote.go(to: c) } picture: {
                ZStack {
                    Rectangle().fill(Color(white: 0.16))
                    if let s = pictures.stills[c.id] { Color.clear.overlay { Image(decorative: s, scale: 1).resizable().scaledToFill() }.clipped().transition(.opacity) } else { Icon(.film, size: 44).foregroundStyle(.white.opacity(0.25)) }
                }
            }
        }
    }

    private var episodes: some View {
        ForEach(Array(session.queue.items.enumerated()), id: \.offset) { n, i in
            let on = n == session.queue.index
            card(n, title: i.rawName ?? i.listTitle, detail: i.listDetail, isOn: on, progress: on ? 0 : model.seen(i)) {
                if on { remote.closeShelf() } else { remote.hide(); session.play(fromQueue: i) }
            } picture: { RemoteImage(i.backdropUrl.isEmpty ? i.posterUrl : i.backdropUrl, icon: .tv, adapts: true) }
        }
    }

    private func card(_ n: Int, title: String, detail: String, isOn: Bool, progress: Double, action: @escaping () -> Void, @ViewBuilder picture: () -> some View) -> some View {
        Button(action: action) {
            picture().frame(width: Self.card.width, height: Self.card.height)
                .overlay(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            Text(verbatim: title).font(.system(size: 25, weight: .semibold)).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(verbatim: detail).font(.tvDetail.weight(.medium)).monospacedDigit().foregroundStyle(.white.opacity(0.75)).fixedSize()
                        }
                        if progress > 0 { SeenLine(value: progress) }
                    }
                    .foregroundStyle(.white).padding(.horizontal, 18).padding(.bottom, 14).padding(.top, 50)
                    .background { LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom) }
                }
                .overlay(alignment: .topTrailing) {
                    if isOn { Icon(.audioLines, size: 26).frame(width: 42, height: 42).chosenGlass(.circle).padding(12) }
                }
                .clipShape(.rect(cornerRadius: Measure.radius, style: .continuous))
                .hoverEffect(.highlight)
        }
        .buttonStyle(.borderless)
        .focused($focus, equals: n)
        .accessibilityElement(children: .combine).accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("player.\(shelf == .chapters ? "chapter" : "episode").\(n)")
    }
}
