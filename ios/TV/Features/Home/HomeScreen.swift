import SwiftUI

/// Suggestions, what one goes on with, the libraries, the favourites.
struct HomeScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.scenePhase) private var phase
    @State private var stage = Stage()
    /// It takes longer than a moment.
    @State private var isSlow = false

    private var hasSources: Bool { !model.servers.isEmpty || !model.history.isEmpty }

    var body: some View {
        ZStack {
            if hasSources { content.transition(.opacity) } else {
                Notice(.library, L("home.empty"), action: L("sources.add")) { router.go(.files, .addServer) }.accessibilityIdentifier("home.empty").transition(.opacity)
            }
        }
        .motion(.fade, value: hasSources)
        .whenOpen(id: sources) { await refresh(olderThan: 60) }
        .onChange(of: model.history.first?.playedAt) { Task { await goesOn() } }
        .onChange(of: phase) { _, p in if p == .active { Task { await refresh(olderThan: 60) } } }
    }

    private var sources: String { model.servers.map { $0.id + $0.libraryPaths.joined() }.joined() }

    /// The servers get a moment to take in the report of what was played.
    private func goesOn() async {
        await LibraryStore.shared.load()
        try? await Task.sleep(for: .seconds(1.2))
        await withTaskGroup(of: Void.self) { g in for s in model.mediaServers { g.addTask { await MediaServers.shared.refreshContinue(s.id) } } }
    }

    private func refresh(olderThan age: Double, byUser: Bool = false) async {
        await withTaskGroup(of: Void.self) { g in
            g.addTask { if byUser { await LibraryStore.shared.scan(byUser: true) } else { await LibraryStore.shared.load() } }
            for s in model.mediaServers { g.addTask { await MediaServers.shared.refresh(s.id, olderThan: age, all: byUser) } }
        }
        for s in HomeContent.shelves(model) { if case .server(let v) = s.source { await MediaServers.shared.refreshRow(v) } }
    }

    private var content: some View {
        let layout = HomeLayout.shared
        let goOn = HomeContent.goOn(model), next = HomeContent.nextUp(model)
        let shelves = HomeContent.shelves(model).filter { !layout.hidden.contains($0.id) && !$0.tiles.isEmpty }
        let favorites = layout.hidden.contains("favorites") ? [] : HomeContent.favorites(model)
        let heroes = HeroItem.items(model, shelves: shelves)
        let isBare = goOn.isEmpty && next.isEmpty && shelves.isEmpty && favorites.isEmpty
        return StagePage(stage: stage, heroes: heroes, isBare: isBare) {
            if !goOn.isEmpty { Rail(L("home.continueWatching"), .thumb, items: goOn, more: model.history.isEmpty ? nil : { router.push(.history) }) { ContinueCard(entry: $0) } }
            if !next.isEmpty { Rail(L("home.mediaCenter.nextUp"), .thumb, items: next.map(Tile.server)) { TileCard(tile: $0, shape: .thumb) } }
            ForEach(shelves) { s in Rail(name(s), s.shape, items: s.tiles, more: { router.push(s.route) }) { TileCard(tile: $0, shape: s.shape) } }
            if !favorites.isEmpty { Rail(L("nav.favorites"), items: favorites, more: { router.push(.favorites) }) { TileCard(tile: $0) } }
        } bare: { bare }
    }

    /// Two servers may both have a 电影.
    private func name(_ s: HomeShelf) -> String {
        HomeContent.isMerged && !s.place.isEmpty && model.mediaServers.count > 1 ? L("home.libraryWhere", ["name": s.name, "where": s.place]) : s.name
    }

    private var isWaiting: Bool {
        !LibraryStore.shared.hasLoaded || LibraryStore.shared.isScanning || model.mediaServers.contains { let h = MediaServers.shared.home($0.id); return h.value == nil && (h.isLoading || h.error == nil) }
    }
    /// Who didn't answer, and why.
    private var troubles: [String] {
        model.servers.compactMap { s in (LibraryStore.shared.failures[s.id] ?? (s.isMediaServer ? MediaServers.shared.home(s.id).error : nil)).map { "\(s.displayName): \($0)" } }
    }

    private var bare: some View {
        ZStack {
            if isWaiting { if isSlow { ProgressView().controlSize(.large).transition(.opacity) } } else if !troubles.isEmpty {
                Notice(.server, L("tv.home.empty"), troubles.joined(separator: "\n"), action: L("common.retry")) { Task { await refresh(olderThan: 0, byUser: true) } }
            } else {
                Notice(.library, L("tv.home.empty"), action: L("common.browse")) { router.go(.files) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: isWaiting) { isSlow = false; guard isWaiting else { return }; try? await Task.sleep(for: .milliseconds(250)); if !Task.isCancelled { withMotion(.fade) { isSlow = true } } }
    }
}
