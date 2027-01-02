import SwiftUI

/// The system's search page: its keyboard and dictation, results while one types.
struct SearchScreen: View {
    @Environment(Router.self) private var router
    @Environment(AppModel.self) private var model
    @Environment(PlayerSession.self) private var session
    /// A few of the library in today's order; those with a picture show.
    @State private var drawn: [Tile] = []
    private let search = SearchModel.shared

    private var words: String { search.query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        @Bindable var search = search
        ZStack {
            if words.isEmpty { before.transition(.opacity) } else { found.transition(.opacity) }
        }
        .motion(.fade, value: words.isEmpty)
        .searchable(text: $search.query, prompt: L("search.prompt"))
        .searchScopes($search.scope) { ForEach(search.scopes, id: \.self) { Text(verbatim: title($0)).tag($0) } }
        .autocorrectionDisabled().textInputAutocapitalization(.never)
        .onChange(of: search.query, initial: true) { _, q in search.ask(q) }
        .whenOpen { await search.start() }
        .task(id: LibraryStore.shared.matchVersion) { await search.build() }
        .task(id: LibraryStore.shared.shelves.map(\.works.count)) { drawn = SearchModel.draw(LibraryStore.shared.shelves.flatMap(\.works).map(Tile.work), 60) }
    }

    private func title(_ s: SearchScope) -> String { L(s == .online ? "search.scopeOnline" : s == .servers ? "search.scopeServers" : "search.scope.\(s.rawValue)") }

    // MARK: Before typing

    private var before: some View {
        let picks = SearchModel.suggestions(drawn)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: Measure.rows) {
                if !search.recent.isEmpty {
                    ChipRow(title: L("search.recent")) {
                        ForEach(search.recent.prefix(12), id: \.self) { r in
                            Button { search.query = r } label: { Label(r, icon: .history).lineLimit(1) }
                                .contextMenu { Button(role: .destructive) { search.forget(r) } label: { Label(L("search.removeRecent"), icon: .x) } }
                                .accessibilityIdentifier("recent." + r)
                        }
                        Button { search.forget(nil) } label: { Label(L("search.clearRecent"), icon: .trash) }.accessibilityIdentifier("recent.clear")
                    }
                    .transition(.opacity)
                }
                if !search.genres.isEmpty { ChipRow(title: L("search.genres")) { ForEach(search.genres, id: \.self) { g in Button(g) { search.query = g }.accessibilityIdentifier("genre." + g) } }.transition(.opacity) }
                if !picks.isEmpty { Rail(L("search.suggestions"), items: picks) { TileCard(tile: $0) } }
                if search.recent.isEmpty, search.genres.isEmpty, picks.isEmpty { Notice(.search, L("search.pageEmptyTitle")).frame(height: 420) }
            }
            .padding(.vertical, 30).padding(.bottom, Measure.bottom)
        }
        .scrollIndicators(.hidden).scrollClipDisabled().ignoresSafeArea(edges: .horizontal)
    }

    // MARK: Results

    /// Only what leads somewhere: a page that isn't there yet is no result.
    private var groups: [SearchResults.Group] {
        search.results.groups.filter { g in
            switch g.id {
            case .people: g.hits.first.map { h in if case .person(let n) = h.target { Screens.has(.person(server: "", id: "", name: n)) } else { true } } ?? false
            default: true
            }
        }
    }

    private var found: some View {
        let groups = groups, r = search.results
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: Measure.rows) {
                ForEach(groups) { g in ResultGroup(group: g, isAlone: search.scope != .all && groups.count == 1, query: SearchQuery(r.query), open: open) }
                if !search.waiting.isEmpty {
                    HStack(spacing: 20) { ProgressView(); Text(verbatim: L("search.searchingRemote", ["names": search.waiting.sorted().joined(separator: L("common.listSep"))])).font(.tvFacts).foregroundStyle(.white.opacity(0.6)) }
                        .padding(.horizontal, Measure.side).transition(.opacity)
                } else if groups.isEmpty, r.query == words {
                    Notice(.searchX, L("search.noResults", ["query": r.query]), action: search.scope == .all ? nil : L("search.tryAll")) { search.scope = .all }
                        .frame(height: 420).accessibilityIdentifier("search.none").transition(.opacity)
                }
                ForEach(search.errors, id: \.self) { e in
                    HStack(spacing: 16) { Icon(.circleAlert, size: 32); Text(verbatim: e).font(.tvFacts) }.foregroundStyle(.bad).padding(.horizontal, Measure.side).transition(.opacity)
                }
            }
            .padding(.vertical, 30).padding(.bottom, Measure.bottom)
        }
        .scrollIndicators(.hidden).scrollClipDisabled().ignoresSafeArea(edges: .horizontal)
        .accessibilityIdentifier("search.results")
    }

    private func open(_ h: SearchHit) {
        search.remember(search.query)
        switch h.target {
        case .work(let w): if Screens.has(.file(w.routeItem)) { router.push(.file(w.routeItem)) } else { session.play(file: w.isShow ? model.nextEpisode(w.files) : w.sample, in: w.isShow ? w.files : []) }
        case .episode(let f): if Screens.has(.file(f)) { router.push(.file(f)) } else { session.play(file: f) }
        case .person(let name): router.push(.person(server: "", id: "", name: name))
        case .server(let i):
            let r: Route = i.type == "Person" ? .person(server: i.serverId, id: i.id, name: i.name) : .item(i)
            if Screens.has(r) { router.push(r) } else if i.isPlayable { session.play(i) }
        case .online(let c): router.push(.online(c))
        case .file(let f): open(f)
        case .channel(let c): session.playChannel(c.asChannel, group: "")
        case .setting(let page, let key): router.openSetting(page, key)
        }
    }

    private func open(_ f: SearchFile) {
        if let r = f.route { router.push(r); return }
        Task {
            do {
                let m = try await Backend.shared.searchResolveFile(f.source, p: f.path)
                if Screens.has(.file(m)), !m.isAudio { router.push(.file(m)) } else { session.play(file: m) }
            } catch { Toast.error(error.localizedDescription) }
        }
    }
}

/// Words to press, in one row.
private struct ChipRow<Chips: View>: View {
    let title: String
    @ViewBuilder let chips: Chips
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(verbatim: title).font(.tvRow).foregroundStyle(.white).padding(.horizontal, Measure.side).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) { HStack(spacing: 24) { chips }.buttonBorderShape(.capsule).padding(.vertical, 14) }
                .contentMargins(.horizontal, Measure.side, for: .scrollContent).scrollIndicators(.hidden).scrollClipDisabled()
        }
        .focusSection()
    }
}
