import SwiftUI

/// A wall under its title, with what sorts and filters it at the other end of the line.
private struct WallPage<Buttons: View, Content: View>: View {
    let title: String
    var detail = ""
    @ViewBuilder let buttons: Buttons
    @ViewBuilder let content: Content
    var body: some View {
        ZStack {
            AmbientBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 44) {
                    HStack(alignment: .firstTextBaseline, spacing: 28) {
                        Text(verbatim: title).font(.tvPage).foregroundStyle(.white).lineLimit(1).accessibilityAddTraits(.isHeader)
                        Text(verbatim: detail).font(.tvFacts).foregroundStyle(.ink2).monospacedDigit().lineLimit(1)
                        Spacer(minLength: 40)
                        HStack(spacing: 24) { buttons }.fixedSize()
                    }
                    .padding(.horizontal, Measure.side)
                    .focusSection()
                    content.focusSection()
                }
                .padding(.top, 20).padding(.bottom, Measure.bottom)
            }
            .scrollClipDisabled().scrollIndicators(.hidden)
            .ignoresSafeArea(edges: [.horizontal, .bottom])
        }
        .opened()
    }
}

/// A menu that says what is chosen.
private struct WallMenu<Items: View>: View {
    let icon: IconName, title: String
    @ViewBuilder let items: Items
    var body: some View {
        Menu { items } label: {
            HStack(spacing: 12) { Icon(icon, size: 30); Text(verbatim: title).lineLimit(1) }.font(.tvCard)
        }
    }
}

/// A library of a media server, or a list of it (a year, a genre, a studio).
struct ServerWallScreen: View {
    @State private var wall: WallModel
    @State private var isSlow = false
    @Environment(AppModel.self) private var model

    init(_ v: API.MSItem, genre: String = "") { _wall = State(initialValue: WallModel(v, genre: genre)) }

    private var isMusic: Bool { wall.view.collectionType == "music" }
    private var sorts: [String] { model.server(wall.view.serverId).map { ServerKind.of($0).sorts } ?? ServerKind.media[0].sorts }

    var body: some View {
        WallPage(title: wall.view.listKind == .year ? L("ms.yearTitle", ["year": wall.view.name]) : wall.view.name,
                 detail: wall.state.value == nil || wall.spots.isEmpty ? "" : L("ms.libItems", ["count": wall.spots.count])) {
            if wall.state.value != nil { filters; sorting }
        } content: {
            if isMusic { ArtistsRail(library: wall.view) }
            ZStack(alignment: .top) {
                switch wall.state {
                case .loading: if isSlow { ProgressView().controlSize(.large).frame(maxWidth: .infinity, minHeight: 600).transition(.opacity) }
                case .failed(let m): Notice(.server, m, action: L("common.retry")) { Task { await wall.reload() } }.frame(minHeight: 600).transition(.opacity)
                case .loaded:
                    if wall.spots.isEmpty {
                        Notice(.film, L(wall.filter.isActive ? "ms.libNoMatch" : wall.view.listKind == nil ? "ms.libEmpty" : "ms.listEmpty"), action: wall.filter.isActive ? L("library.clearFilters") : nil) { wall.filter = .init() }
                            .frame(minHeight: 600).transition(.opacity)
                    } else {
                        TVGrid(shape: wall.shape) { ForEach(wall.spots) { s in WallCard(spot: s, shape: wall.shape).onAppear { wall.appeared(s.id) } } }.transition(.opacity)
                    }
                }
            }
        }
        .whenOpen { await wall.start() }
        .task { try? await Task.sleep(for: .milliseconds(250)); if !Task.isCancelled { withMotion(.fade) { isSlow = true } } }
        .onChange(of: model.history.first?.playedAt) { Task { await wall.reload() } }
    }

    private var sorting: some View {
        WallMenu(icon: .sort, title: L("ms.sorts." + wall.order.key)) {
            Picker(L("browser.sortMode"), selection: Binding { wall.order.key } set: { k in wall.order = .init(key: k, descending: !["name", "random"].contains(k)) }) {
                ForEach(sorts.filter { !isMusic || ["name", "added", "played", "random"].contains($0) }, id: \.self) { Text(verbatim: L("ms.sorts." + $0)).tag($0) }
            }
            .pickerStyle(.inline)
            if wall.order.key != "random" {
                Picker(L("browser.sortMode"), selection: $wall.order.descending) {
                    Text(verbatim: L("library.ascending")).tag(false)
                    Text(verbatim: L("library.descending")).tag(true)
                }
                .pickerStyle(.inline)
            }
        }
        .accessibilityIdentifier("wall.sort")
    }

    /// What is filtered by, in words.
    private var filterName: String {
        let f = wall.filter
        let all = [f.mark.isEmpty ? "" : L("ms.filters." + f.mark), f.genre, f.year > 0 ? String(f.year) : ""].filter { !$0.isEmpty }
        return all.isEmpty ? L("library.filter") : all.joined(separator: "  ")
    }

    private var filters: some View {
        WallMenu(icon: .filter, title: filterName) {
            Picker(L("library.filter"), selection: $wall.filter.mark) {
                Text(verbatim: L("ms.filters.all")).tag("")
                if !isMusic {
                    Text(verbatim: L("ms.filters.unplayed")).tag("unplayed")
                    Text(verbatim: L("ms.filters.played")).tag("played")
                }
                Text(verbatim: L("ms.filters.favorite")).tag("favorite")
            }
            .pickerStyle(.inline)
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
            if wall.filter.isActive { Button { wall.filter = .init() } label: { Label(L("library.clearFilters"), icon: .x) } }
        }
        .accessibilityIdentifier("wall.filter")
    }
}

/// One place of a wall. It is one card before and after its film arrives: it
/// would lose the focus otherwise.
private struct WallCard: View {
    let spot: WallModel.Spot
    let shape: CardShape
    @Environment(Router.self) private var router
    var body: some View {
        let i = spot.item.map(MediaServers.shared.live)
        TVCard(title: i?.cardTitle ?? " ", subtitle: i?.cardSubtitle ?? "",
               art: TVArtwork(image: i.map { shape == .thumb && !$0.wideImage.isEmpty ? $0.wideImage : $0.posterUrl } ?? "", shape: shape, icon: i?.icon ?? .film,
                              progress: i?.progress ?? 0, watched: i?.played ?? false, count: i.map { $0.isFolder && !$0.played ? $0.unplayedCount : 0 } ?? 0),
               words: shape == .square ? .below : .inside, ahead: i?.backdropUrl ?? "", action: { if let i { router.push(.item(i)) } }) { if let i { ServerMenu(item: i) } }
    }
}

/// The films and shows of a folder, as a wall.
struct FolderWallScreen: View {
    let id: String, name: String
    @AppStorage("wall.files.order") private var order = "added"
    @AppStorage("wall.files.filter") private var filter = ""
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let shelf = LibraryStore.shared.shelves.first { $0.id == id }
        let works = WorkWall.arranged(shelf?.works ?? [], order: order, filter: filter, model)
        WallPage(title: name, detail: works.isEmpty ? "" : L("ms.libItems", ["count": works.count])) {
            if let shelf { Button { router.push(shelf.route) } label: { HStack(spacing: 12) { Icon(.folderOpen, size: 30); Text(verbatim: L("menus.openFolder")) }.font(.tvCard) } }
            WallMenu(icon: .filter, title: filter.isEmpty ? L("library.filter") : L("ms.filters." + filter)) {
                Picker(L("library.filter"), selection: $filter.animation(Motion.layout.animation)) {
                    ForEach(WorkWall.filters, id: \.self) { Text(verbatim: L("ms.filters." + ($0.isEmpty ? "all" : $0))).tag($0) }
                }
                .pickerStyle(.inline)
            }
            WallMenu(icon: .sort, title: L("ms.sorts." + order)) {
                Picker(L("browser.sortMode"), selection: $order.animation(Motion.layout.animation)) {
                    ForEach(WorkWall.orders, id: \.self) { Text(verbatim: L("ms.sorts." + $0)).tag($0) }
                }
                .pickerStyle(.inline)
            }
        } content: {
            if works.isEmpty {
                Notice(.film, L(filter.isEmpty ? "home.emptyShelf" : "ms.libNoMatch"), action: filter.isEmpty ? nil : L("library.clearFilters")) { filter = "" }.frame(minHeight: 600)
            } else { TVGrid(shape: .poster) { ForEach(works) { TileCard(tile: .work($0)) } } }
        }
    }
}

/// Favourites of the files and of every media server.
struct FavoritesScreen: View {
    @Environment(AppModel.self) private var model
    @State private var all = Favorites()
    @State private var isSlow = false

    var body: some View {
        let tiles = all.tiles(model), films = tiles.filter { !$0.isEpisode }, episodes = tiles.filter(\.isEpisode)
        WallPage(title: L("nav.favorites")) {} content: {
            VStack(alignment: .leading, spacing: Measure.rows) {
                ForEach(all.errors, id: \.self) { Text(verbatim: $0).font(.tvBody).foregroundStyle(.ink2).padding(.horizontal, Measure.side) }
                if tiles.isEmpty {
                    ZStack {
                        if all.hasLoaded { Notice(.heart, L("favorites.emptyTitle")) } else if isSlow { ProgressView().controlSize(.large) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 600)
                }
                if !films.isEmpty { TVGrid(shape: .poster) { ForEach(films) { TileCard(tile: $0) } } }
                if !episodes.isEmpty { Rail(L("common.episode"), .thumb, items: episodes) { TileCard(tile: $0, shape: .thumb) } }
            }
        }
        .whenOpen { await all.load(model) }
        .task { try? await Task.sleep(for: .milliseconds(250)); if !Task.isCancelled { withMotion(.fade) { isSlow = true } } }
    }
}
