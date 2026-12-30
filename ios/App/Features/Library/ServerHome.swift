import SwiftUI

/// A media server's own start page: what goes on, what is new, its libraries.
struct ServerHomeScreen: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.horizontalSizeClass) private var width
    @State private var size = CGSize(width: 402, height: 874)
    @State private var side = EdgeInsets()
    @State private var fold: CGFloat?
    @Environment(\.sideBarEdge) private var barEdge
    @State private var edge = BoardEdge()
    private let hero = HomeHero(), around = Surroundings()

    var body: some View {
        let home = MediaServers.shared.home(id)
        let name = model.server(id)?.displayName ?? ""
        let state: Loadable<API.MSHome> = home.value.map { .loaded($0) } ?? home.error.map { .failed($0) } ?? .loading
        LoadingContent(state, retry: { Task { await MediaServers.shared.refresh(id) } }) { h in page(h) } skeleton: {
            KitBoard("server.waits", rows: [BoardRow(waiting: "1", .thumb), BoardRow(waiting: "2", .poster)], around: around, hero: hero([], height: heroHeight, isWide: size.width > 660, side: side, waits: true), edge: edge, refresh: {}).ignoresSafeArea()
        }
        .modifier(BarOverArt(edge: edge, title: name))
        .toolbar {
            MoreItem(edge: barEdge) {
                Button { router.sheet = .speedTest(.init(label: name, server: id)) } label: { Label(L("servers.speedTest"), icon: .gauge) }
                Button { router.sheet = .editServer(id) } label: { Label(L("browser.editConnection"), icon: .pencil) }
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.pageSize } action: { size = $0 }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets.sides } action: { side = $0 }
        .onGeometryChange(for: CGFloat?.self) { $0.bookFold } action: { x in withMotion(.layout) { fold = x } }
        .task { await MediaServers.shared.refresh(id, olderThan: 30) }
        .onChange(of: model.history.first?.playedAt) { Task { try? await Task.sleep(for: .seconds(1.2)); await MediaServers.shared.refreshContinue(id) } }
    }

    private var heroHeight: CGFloat { size.width > size.height ? max(300, size.height * 0.78) : width == .regular ? size.height * 0.46 : min(size.height * 0.62, size.width * 1.3) }

    private func page(_ h: API.MSHome) -> some View {
        let live = MediaServers.shared
        let resume = h.resume.map(live.live).filter { !$0.played }, next = h.nextUp.map(live.live).filter { n in !n.played && !resume.contains { $0.id == n.id } }, liked = h.favorites.map(live.live).filter(\.favorite)
        let heroes = h.featured.filter { !$0.backdropUrl.isEmpty }.prefix(6).compactMap { HeroItem(.server($0)) }
        var rows: [BoardRow] = []
        if !h.views.isEmpty { rows.append(BoardRow("libraries", L("library.libraries"), .thumb, items: h.views) { LibraryCard(view: $0) }) }
        if !resume.isEmpty { rows.append(BoardRow("resume", L("home.continueWatching"), .thumb, items: resume, more: { list(.resume, L("home.continueWatching")) }) { ServerCard(item: $0, shape: .thumb, space: "resume") }) }
        if !next.isEmpty { rows.append(BoardRow("nextup", L("home.mediaCenter.nextUp"), .thumb, items: next) { ServerCard(item: $0, shape: .thumb, space: "nextup") }) }
        for s in h.latest where !s.items.isEmpty {
            let shape: CardShape = s.view.collectionType == "homevideos" ? .thumb : .poster
            rows.append(BoardRow("latest" + s.view.id, L("home.mediaCenter.recentlyAddedIn", ["name": s.view.name]), shape, items: s.items, more: { router.push(.library(server: id, item: s.view)) }) { ServerCard(item: $0, shape: shape, space: "latest" + s.view.id) })
        }
        if !liked.isEmpty { rows.append(BoardRow("liked", L("nav.favorites"), items: liked, more: { list(.favorites, L("nav.favorites")) }) { ServerCard(item: $0, space: "liked") }) }
        return KitBoard("server.home", rows: rows, around: around, hero: hero(Array(heroes), height: heroHeight, isWide: size.width > 660, side: side, fold: fold), edge: edge, refresh: { await MediaServers.shared.refresh(id, all: true) })
            .ignoresSafeArea()
            .lightStatusBar(until: edge, !heroes.isEmpty)
            .task(id: heroes.map(\.image)) { ImageStore.shared.prefetch(heroes.map(\.image), pixels: 1800) }
    }

    private func list(_ k: API.MSItem.ListKind, _ name: String) { router.push(.library(server: id, item: .list(k, server: id, name: name))) }
}

/// The picture is under the bar: its buttons are dark and the name waits.
private struct BarOverArt: ViewModifier {
    let edge: BoardEdge, title: String
    func body(content: Content) -> some View { content.titleAfterArt(title, edge.isPast).toolbarColorScheme(edge.isPast ? nil : .dark, for: .navigationBar) }
}

/// A library with its picture and what it holds.
struct LibraryCard: View {
    let view: API.MSItem
    @Environment(Router.self) private var router
    @Environment(AppModel.self) private var model
    var body: some View {
        let on = model.isOnHome(view.serverId, "/" + view.id)
        MediaCard(.thumb, view.name, subtitle: view.libraryCount, artwork: Artwork(image: view.posterUrl.isEmpty ? view.wideImage : view.posterUrl, icon: view.icon)) {
            router.push(.library(server: view.serverId, item: view))
        } menu: {
            Button { model.setOnHome(view.serverId, "/" + view.id, !on) } label: { Label(L(on ? "menus.removeFromHome" : "home.addTo"), icon: .home) }
        }
        .hoverEffect(.lift)
        .accessibilityIdentifier("library." + view.name)
    }
}

/// An actor or director: who they are, and what the server has of them. Without
/// a server only the name is known: every media server is asked for it, and the
/// films among the files are there too.
struct PersonScreen: View {
    let server: String, id: String, name: String
    @State private var model: PersonModel
    @Environment(\.horizontalSizeClass) private var width

    init(server: String, id: String, name: String) {
        (self.server, self.id, self.name) = (server, id, name)
        _model = State(initialValue: PersonModel(server: server, id: id, name: name))
    }

    private var person: API.MSPerson? { model.person }

    var body: some View {
        let own = model.own
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header.padding(.horizontal, Space.margin(width))
                if let error = model.error { ErrorLine(error).padding(.horizontal, Space.margin(width)) }
                if let works = model.works {
                    if works.isEmpty, own.isEmpty { EmptyState(.film, L("ms.personEmpty")).padding(.top, 40) }
                    group(L("common.movie"), works.filter { $0.type != "Series" })
                    group(L("common.series"), works.filter { $0.type == "Series" })
                    if !own.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionTitle(L("person.files")).padding(.horizontal, Space.margin(width))
                            PosterGrid(items: own) { WorkCard(work: $0, space: "person") }
                        }
                    }
                }
            }
            .padding(.vertical, Space.l)
        }
        .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.load() }
        .task { if model.works == nil { await model.load() } }
    }

    private var header: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(.control)
                if !model.image.isEmpty { RemoteImage(model.image, icon: .user, alignment: .top) } else { Text(verbatim: String(name.prefix(1))).font(.system(size: 52, weight: .semibold)).foregroundStyle(.ink3) }
            }
            .frame(width: 148, height: 148).clipShape(.circle)
            VStack(spacing: 4) {
                Text(verbatim: person?.name.isEmpty == false ? person!.name : name).font(.pageTitle).foregroundStyle(.ink1)
                ForEach(model.facts, id: \.self) { Text(verbatim: $0).font(.subheadline).foregroundStyle(.ink2) }
            }
            .multilineTextAlignment(.center)
            if let o = person?.overview.paragraphs, !o.isEmpty { ExpandableText(o, lines: 4).font(.callout).lineSpacing(3).foregroundStyle(.ink2).frame(maxWidth: 720).padding(.top, 6) }
        }
        .frame(maxWidth: .infinity)
        .motion(.fade, value: person)
    }

    @ViewBuilder private func group(_ title: String, _ l: [API.MSItem]) -> some View {
        if !l.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title).padding(.horizontal, Space.margin(width))
                PosterGrid(items: l) { ServerCard(item: $0, space: "person") }
            }
        }
    }
}
