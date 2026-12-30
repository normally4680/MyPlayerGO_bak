import SwiftUI

/// A library of a media server, or a list of it (a year, a genre, a studio).
struct ServerWallScreen: View {
    @State private var wall: WallModel
    @State private var showsArtists = false
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    init(_ v: API.MSItem, genre: String = "") { _wall = State(initialValue: WallModel(v, genre: genre)) }

    private var isMusic: Bool { wall.view.collectionType == "music" }

    var body: some View {
        WallScroll(wall: wall) {
            if isMusic { ArtistsShelf(library: wall.view) }
        }
        .navigationTitle(wall.view.listKind == .year ? L("ms.yearTitle", ["year": wall.view.name]) : wall.view.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItemGroup(placement: .primaryAction) { filters; sorting } }
        .task { await wall.start() }
        .onChange(of: model.history.first?.playedAt) { Task { await wall.reload() } }
    }

    private var sorts: [String] { model.server(wall.view.serverId).map { ServerKind.of($0).sorts } ?? ServerKind.media[0].sorts }

    private var sorting: some View {
        Menu {
            Picker(L("browser.sortMode"), selection: Binding { wall.order.key } set: { k in wall.order = .init(key: k, descending: !["name", "random"].contains(k)) }) {
                ForEach(sorts.filter { !isMusic || ["name", "added", "played", "random"].contains($0) }, id: \.self) { Text(verbatim: L("ms.sorts." + $0)).tag($0) }
            }
            if wall.order.key != "random" {
                Picker(L("browser.sortMode"), selection: $wall.order.descending) {
                    Text(verbatim: L("library.ascending")).tag(false)
                    Text(verbatim: L("library.descending")).tag(true)
                }
            }
            if wall.view.listKind == nil, ["CollectionFolder", "UserView"].contains(wall.view.type) {
                let on = model.isOnHome(wall.view.serverId, "/" + wall.view.id)
                Section { Button { model.setOnHome(wall.view.serverId, "/" + wall.view.id, !on) } label: { Label(L(on ? "menus.removeFromHome" : "home.addTo"), icon: .home) } }
            }
        } label: { Label(L("browser.sortMode"), icon: .sort, style: .line) }
        .accessibilityIdentifier("wall.sort")
    }

    private var filters: some View {
        Menu {
            Picker(L("library.filter"), selection: $wall.filter.mark) {
                Text(verbatim: L("ms.filters.all")).tag("")
                if !isMusic {
                    Text(verbatim: L("ms.filters.unplayed")).tag("unplayed")
                    Text(verbatim: L("ms.filters.played")).tag("played")
                }
                Text(verbatim: L("ms.filters.favorite")).tag("favorite")
            }
            if !wall.genres.isEmpty {
                Picker(selection: $wall.filter.genre) {
                    Text(verbatim: L("library.anyGenre")).tag("")
                    ForEach(wall.genres, id: \.self) { Text(verbatim: $0).tag($0) }
                } label: { Label(L("ms.genre"), icon: .tag) }
                .pickerStyle(.menu)
            }
            if !isMusic {
                Picker(selection: $wall.filter.year) {
                    Text(verbatim: L("library.anyYear")).tag(0)
                    let now = Calendar.current.component(.year, from: .now)
                    ForEach((1930...now + 1).reversed(), id: \.self) { Text(verbatim: String($0)).tag($0) }
                } label: { Label(L("library.year"), icon: .calendar) }
                .pickerStyle(.menu)
            }
            if wall.filter.isActive { Section { Button { wall.filter = .init() } label: { Label(L("library.clearFilters"), icon: .x) } } }
        } label: { Label(L("library.filter"), icon: .filter, style: .line) }
        .tint(wall.filter.isActive ? model.accent.ink : nil)
        .accessibilityValue([wall.filter.genre, wall.filter.year > 0 ? String(wall.filter.year) : ""].filter { !$0.isEmpty }.joined(separator: " "))
        .accessibilityIdentifier("wall.filter")
    }
}

/// The wall itself, with a handle at the edge that flies through it.
struct WallScroll<Top: View>: View {
    let wall: WallModel
    @ViewBuilder let top: Top

    var body: some View {
        LoadingContent(wall.state, retry: { Task { await wall.reload() } }) { _ in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    top
                    if wall.spots.isEmpty {
                        EmptyState(.film, L(wall.filter.isActive ? "ms.libNoMatch" : wall.view.listKind == nil ? "ms.libEmpty" : "ms.listEmpty"), action: wall.filter.isActive ? L("library.clearFilters") : nil) { wall.filter = .init() }
                            .padding(.top, 120)
                    } else {
                        PosterGrid(wall.shape, items: wall.spots) { s in WallCard(spot: s, shape: wall.shape).onAppear { wall.appeared(s.id) } }
                    }
                }
                .padding(.vertical, Space.m)
            }
            .fastScroller(wall.spots.count) { wall.label(at: $0) }
            .refreshable { await wall.reload() }
        } skeleton: { ScrollView { GridSkeleton(shape: wall.shape) }.scrollDisabled(true) }
    }
}

extension View {
    /// A handle at the edge that flies through a wall of `count` cards, with
    /// what stands there (a letter, a year) beside it. For a `ScrollView`.
    func fastScroller(_ count: Int, label: @escaping (Int) -> String) -> some View { modifier(FastScroller(count: count, label: label)) }
}

private struct FastScroller: ViewModifier {
    let count: Int
    let label: (Int) -> String
    @State private var position = ScrollPosition()
    @State private var scroller = Scroller()
    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .scrollIndicators(count > 60 ? .hidden : .automatic)
            .onScrollGeometryChange(for: Scroller.Place.self) { g in
                .init(offset: g.contentOffset.y + g.contentInsets.top, range: max(1, g.contentSize.height + g.contentInsets.top + g.contentInsets.bottom - g.containerSize.height))
            } action: { _, p in scroller.moved(p) }
            .onScrollPhaseChange { _, p in scroller.phase(p.isScrolling) }
            .overlay(alignment: .trailing) {
                if count > 60 { ScrollHandle(scroller: scroller) { label(Int(($0 * Double(count - 1)).rounded())) } jump: { position.scrollTo(y: $0) } }
            }
    }
}

private struct WallCard: View {
    let spot: WallModel.Spot
    let shape: CardShape
    var body: some View {
        if let i = spot.item { ServerCard(item: i, shape: shape, space: "wall") } else { CardSkeleton(shape: shape) }
    }
}

/// Where the wall is, for the handle alone: the wall isn't drawn again for it.
@Observable
final class Scroller {
    struct Place: Equatable { var offset: CGFloat; var range: CGFloat }
    private(set) var place = Place(offset: 0, range: 1)
    private(set) var isShown = false
    var isHeld = false { didSet { if isHeld != oldValue { phase(isHeld) } } }
    @ObservationIgnored private var hiding: Task<Void, Never>?

    func moved(_ p: Place) { if abs(p.offset - place.offset) > 2 || p.range != place.range { place = p } }

    func phase(_ moves: Bool) {
        hiding?.cancel()
        if moves { if !isShown { withMotion(.quick) { isShown = true } } } else if !isHeld {
            hiding = Task {
                try? await Task.sleep(for: .seconds(2.2))
                if !Task.isCancelled { withMotion(.fade) { isShown = false } }
            }
        }
    }
    var fraction: Double { min(1, max(0, place.offset / max(1, place.range))) }
}

private struct ScrollHandle: View {
    let scroller: Scroller
    let label: (Double) -> String
    let jump: (CGFloat) -> Void
    @State private var said = ""

    var body: some View {
        GeometryReader { g in
            let room = max(1, g.size.height - 56 - 32), y = 16 + room * scroller.fraction
            let text = scroller.isHeld ? label(scroller.fraction) : ""
            HStack(spacing: 12) {
                if scroller.isHeld, !text.isEmpty {
                    Text(verbatim: text).font(.system(.title3, weight: .bold)).monospacedDigit().foregroundStyle(.ink1).contentTransition(.opacity)
                        .padding(.horizontal, 16).frame(minWidth: 52, minHeight: 46).glassEffect(.regular, in: .capsule).blurFade()
                }
                Capsule().fill(.ink2).frame(width: scroller.isHeld ? 8 : 5, height: 44).frame(width: 30, height: 56).contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("wall.handle")).onChanged { v in
                        if !scroller.isHeld { Haptics.tap(); withMotion(.quick) { scroller.isHeld = true } }
                        let f = min(1, max(0, (v.location.y - 44) / room))
                        jump(f * scroller.place.range)
                        let now = label(f)
                        if now != said { if !said.isEmpty { Haptics.select() }; said = now }
                    }.onEnded { _ in withMotion(.quick) { scroller.isHeld = false }; said = "" })
                    .accessibilityElement()
                    .accessibilityLabel(L("library.scroller")).accessibilityValue(label(scroller.fraction)).accessibilityIdentifier("wall.handle")
                    .accessibilityAdjustableAction { d in jump(min(1, max(0, scroller.fraction + (d == .increment ? 0.1 : -0.1))) * scroller.place.range) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .offset(y: y)
            .opacity(scroller.isShown ? 1 : 0)
            .allowsHitTesting(scroller.isShown)
        }
        .coordinateSpace(.named("wall.handle"))
        .frame(width: 180)
    }
}
