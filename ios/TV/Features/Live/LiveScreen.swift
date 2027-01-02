import SwiftUI

/// Places of the live tab below its first page.
enum LivePlace: Hashable {
    /// A channel's programmes.
    case channel(API.ChannelView)
    case programme(API.ChannelView, API.Programme)
    case search

    @ViewBuilder var page: some View {
        switch self {
        case .channel(let c): ChannelPage(channel: c)
        case .programme(let c, let p): ProgrammePage(channel: c, programme: p)
        case .search: LiveSearch()
        }
    }
}

/// The channels as a wall, or against the time.
struct LiveScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(PlayerSession.self) private var session
    @Environment(Router.self) private var router
    @State private var flow: Flow?
    @State private var isSlow = false
    private let store = LiveStore.shared

    var body: some View {
        ZStack {
            switch store.state {
            case .loading: if isSlow { ProgressView().controlSize(.large).transition(.opacity) }
            case .failed(let m): Notice(.tv, m, action: L("common.retry")) { Task { await store.load() } }.transition(.opacity)
            case .loaded:
                if store.sources.isEmpty {
                    Notice(.tv, L("iptv.emptyTitle"), action: L("iptv.addPlaylist")) { flow = .playlist(nil) }.accessibilityIdentifier("live.empty").transition(.opacity)
                } else { page.transition(.opacity) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .whenOpen { store.query = ""; await store.run() }
        .task(id: store.state.phase) { isSlow = false; try? await Task.sleep(for: .milliseconds(250)); if !Task.isCancelled { withMotion(.fade) { isSlow = true } } }
        // A keyboard that goes away over it may give the focus to what lies here.
        .disabled(flow != nil)
        .fullScreenCover(item: $flow) { FlowView(flow: $0).environment(session).tvLook(model) }
    }

    private var page: some View {
        ZStack {
            if store.showsGuide, !store.shown.isEmpty {
                VStack(spacing: 0) {
                    LiveLists(flow: $flow).padding(.bottom, 18)
                    GuideTable(flow: $flow)
                }
                .padding(.top, 136)
                .transition(.opacity)
            } else { wall.transition(.opacity) }
        }
        .ignoresSafeArea()
    }

    private var wall: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                LiveLists(flow: $flow)
                LiveProblems(flow: $flow)
                if store.shown.isEmpty { empty.frame(height: 560) } else {
                    ChannelWall(channels: store.shown, flow: $flow).id(store.list).transition(.opacity)
                }
            }
            .padding(.top, 150).padding(.bottom, Measure.bottom)
        }
        .scrollClipDisabled().scrollIndicators(.hidden)
    }

    @ViewBuilder private var empty: some View {
        if store.list == "fav:" { Notice(.heart, L("iptv.noFavorites")) }
        else if store.list == "recent:" { Notice(.history, L("iptv.noRecent")) }
        else if !store.busy.isEmpty { VStack(spacing: 28) { ProgressView(); Text(L("iptv.source.loading")).font(.tvBody).foregroundStyle(.ink2) }.frame(maxWidth: .infinity, maxHeight: .infinity) }
        else { Notice(.tv, L("live.err.noChannels"), action: L("iptv.refreshAll")) { Task { await store.refresh() } } }
    }
}

/// The lists side by side; at the end the other view, the search and the rest.
private struct LiveLists: View {
    @Binding var flow: Flow?
    @Environment(Router.self) private var router
    @FocusState private var focus: String?
    @FocusState private var hasTools: Bool
    @State private var leftTools = Date.distantPast
    private let store = LiveStore.shared
    private struct Item: Identifiable { let id: String; let title: String; var of: String? }

    private var groups: [Item] {
        let all = store.sources.flatMap { store.index.groups[$0.id] ?? [] }
        // Two playlists may have a group of the same name.
        let names = Dictionary(grouping: all, by: \.name).mapValues(\.count)
        return all.map { g in Item(id: g.key, title: g.title, of: names[g.name]! > 1 ? store.sources.first { $0.id == g.source }?.name : nil) }
    }

    var body: some View {
        let groups = groups, items = [Item(id: "", title: L("iptv.allChannels")), Item(id: "fav:", title: L("iptv.favorites")), Item(id: "recent:", title: L("iptv.recent"))] + groups
        HStack(spacing: 28) {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 20) {
                        ForEach(items) { i in
                            chip(i).id(i.id)
                        }
                    }
                    .padding(.vertical, 20)
                }
                .contentMargins(.leading, Measure.side, for: .scrollContent)
                .contentMargins(.trailing, 60, for: .scrollContent)
                .scrollIndicators(.hidden)
                .mask { LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.95), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing).padding(.vertical, -60).padding(.leading, -60) }
                .onAppear { reader.scrollTo(store.list, anchor: .center) }
                // Left alone it shows the list that is chosen, not where the focus went away.
                .onChange(of: focus == nil) { _, isLeft in if isLeft { withMotion(.layout) { reader.scrollTo(store.list, anchor: .center) } } }
            }
            .frame(height: 106)
            .focusSection()
            // From above and below to the list that is shown, wherever one came
            // from. (`defaultFocus` would hold on to a press downwards.)
            .onChange(of: focus) { old, new in if old == nil, new != nil, new != store.list, -leftTools.timeIntervalSinceNow > 0.3 { focus = store.list } }
            HStack(spacing: 22) {
                if groups.count > 8 {
                    Menu {
                        ForEach(store.sources) { s in
                            Section(s.name) {
                                Picker(s.name, selection: Binding { store.list } set: { l in withMotion(.fade) { store.list = l } }) {
                                    ForEach(store.index.groups[s.id] ?? []) { Text(verbatim: "\($0.title)  \($0.count)").tag($0.key) }
                                }.pickerStyle(.inline).labelsHidden()
                            }
                        }
                    } label: { Icon(.layoutGrid, size: 36) }.accessibilityLabel(L("live.groups")).accessibilityIdentifier("live.groups")
                }
                Button { withMotion(.fade) { store.showsGuide.toggle() } } label: { Icon(store.showsGuide ? .grid : .calendarDays, size: 36) }
                    .accessibilityLabel(L(store.showsGuide ? "live.channels" : "live.guide")).accessibilityIdentifier("live.guide")
                Button { router.push(.live(.search)) } label: { Icon(.search, size: 36) }.accessibilityLabel(L("common.search")).accessibilityIdentifier("live.search")
                Menu {
                    Button { Task { await store.refresh() } } label: { Label(L("iptv.refreshAll"), icon: .rotateCw) }.disabled(!store.busy.isEmpty)
                    Button { router.push(.settings(.live)) } label: { Label(L("live.playlists"), icon: .list) }
                    Button { flow = .playlist(nil) } label: { Label(L("iptv.addPlaylist"), icon: .plus) }
                } label: { Icon(.moreHorizontal, size: 36) }.accessibilityLabel(L("common.more")).accessibilityIdentifier("live.more")
            }
            .buttonBorderShape(.circle)
            .focused($hasTools).onChange(of: hasTools) { _, on in if !on { leftTools = .now } }
            .padding(.trailing, Measure.side)
            .focusSection()
        }
    }

    private func chip(_ i: Item) -> some View {
        let on = store.list == i.id
        return Button { withMotion(.fade) { store.list = i.id } } label: {
            HStack(spacing: 12) {
                if i.id == "fav:" { Icon(.heart, style: on ? .solid : .line, size: 28) }
                if i.id == "recent:" { Icon(.history, size: 28) }
                Text(verbatim: i.title)
                if let of = i.of { Text(verbatim: of).foregroundStyle(.secondary) }
            }
            .font(.tvFacts.weight(on ? .semibold : .medium)).lineLimit(1)
        }
        // The system's glass; the chosen one is brighter under it.
        .buttonStyle(.glass)
        .background { if on { Capsule().fill(.white.opacity(0.24)).transition(.opacity) } }
        .focused($focus, equals: i.id)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("group.\(i.title)")
    }
}

/// Playlists that couldn't be read, each with its way out.
private struct LiveProblems: View {
    @Binding var flow: Flow?
    private let store = LiveStore.shared
    var body: some View {
        let bad = store.sources.filter { !$0.lastError.isEmpty }
        if !bad.isEmpty {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(bad) { s in
                    HStack(spacing: 30) {
                        Icon(.circleAlert, size: 40).foregroundStyle(.bad)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: s.name).font(.tvBody.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                            Text(verbatim: LiveError.plain(s.lastError)).font(.tvDetail).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
                        }
                        Spacer(minLength: 40)
                        if store.busy.contains(s.id) { ProgressView() }
                        Button(L("common.retry")) { if !store.busy.contains(s.id) { Task { await store.refresh(s.id) } } }.accessibilityIdentifier("live.retry")
                        Button(L("settings.account.editAccount")) { flow = .playlist(s) }
                    }
                    .padding(.horizontal, 36).padding(.vertical, 24).background(.white.opacity(0.07), in: .rect(cornerRadius: 24, style: .continuous))
                }
            }
            .padding(.horizontal, Measure.side).focusSection()
        }
    }
}

struct ChannelWall: View {
    let channels: [API.ChannelView]
    @Binding var flow: Flow?
    /// The page's own margin; 0 where the system has one.
    var side = Measure.side
    @Environment(PlayerSession.self) private var session
    @FocusState private var focus: String?
    /// The channel the player was opened with, and the one it is at.
    @State private var opened: String?
    @State private var played: String?
    /// Down from any button leads to a first row that isn't full. Around
    /// thousands of channels a section costs the focus seconds for each step.
    var body: some View {
        ScrollViewReader { r in
            Group { if channels.count < 5 { grid.focusSection() } else { grid } }
                .onChange(of: session.channelId) { _, id in
                    guard let id, session.isPresented else { return }
                    if opened == nil { opened = id }
                    played = id
                }
                .onChange(of: session.isPresented) { _, on in
                    guard !on else { return }
                    if let played, played != opened, channels.contains(where: { $0.id == played }) { land(on: played, r) }
                    (opened, played) = (nil, nil)
                }
        }
    }

    /// Another channel was chosen in the player: its card has the focus then.
    private func land(on id: String, _ r: ScrollViewProxy) {
        r.scrollTo(id, anchor: .center)
        Task {
            // Not before the player is gone: until then nothing here can have it.
            for _ in 0..<15 {
                try? await Task.sleep(for: .milliseconds(100))
                if session.isPresented || focus == id { return }
                r.scrollTo(id, anchor: .center)
                focus = id
            }
        }
    }

    private var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Measure.gap, alignment: .top), count: 5), spacing: 48) {
            ForEach(channels) { c in ChannelCard(channel: c, flow: $flow).focused($focus, equals: c.id) }
        }
        .padding(.horizontal, side)
    }
}

/// The logo on its plate, the name, what is on and how far it is.
private struct ChannelCard: View {
    let channel: API.ChannelView
    @Binding var flow: Flow?
    @Environment(PlayerSession.self) private var session
    @FocusState private var isFocused: Bool

    var body: some View {
        let store = LiveStore.shared, now = channel.onAir(at: store.now).now
        Button { session.watch(channel) } label: {
            LogoTile(address: channel.logo, radius: Measure.radius, pad: 0.2).aspectRatio(16 / 9, contentMode: .fit).hoverEffect(.highlight)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text(verbatim: "\(channel.number)").foregroundStyle(.white.opacity(0.5)).monospacedDigit()
                    Text(verbatim: channel.name).foregroundStyle(isFocused ? .white : .white.opacity(0.82))
                    if store.isFavorite(channel.id) { Icon(.heart, style: .solid, size: 22).foregroundStyle(.white.opacity(0.6)).accessibilityLabel(L("iptv.favorites")).transition(.opacity) }
                }
                .font(.tvCard).lineLimit(1)
                Text(verbatim: now?.title ?? L("iptv.noGuide")).font(.tvDetail).foregroundStyle(.white.opacity(now == nil ? 0.35 : 0.6)).lineLimit(1)
                SeenLine(value: now?.part(at: store.now) ?? 0).scaleEffect(y: 0.6).opacity(now == nil ? 0 : isFocused ? 0.9 : 0.5).padding(.top, 5)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .motion(.quick, value: store.isFavorite(channel.id))
        }
        .buttonStyle(.borderless)
        .focused($isFocused)
        .contextMenu { ChannelMenu(channel: channel, flow: $flow) }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("channel.\(channel.name)")
    }
}

/// What can be done with a channel.
struct ChannelMenu: View {
    let channel: API.ChannelView
    @Binding var flow: Flow?
    @Environment(PlayerSession.self) private var session
    @Environment(Router.self) private var router
    var body: some View {
        let store = LiveStore.shared, on = store.isFavorite(channel.id)
        Button { session.watch(channel) } label: { Label(L("iptv.menu.play"), icon: .play) }
        Button { store.toggleFavorite(channel) } label: { Label(L(on ? "iptv.menu.unfavorite" : "iptv.menu.favorite"), icon: on ? .heartMinus : .heartPlus) }
        Button { router.push(.live(.channel(channel))) } label: { Label(L("live.channelGuide"), icon: .calendarDays) }
        if let s = store.sources.first(where: { $0.id == channel.sourceId }) { Button { flow = .playlist(s) } label: { Label(L("iptv.menu.editSource"), icon: .pencil) } }
    }
}

/// By number, name, pinyin, group or what is on.
private struct LiveSearch: View {
    @Environment(AppModel.self) private var model
    @Environment(PlayerSession.self) private var session
    @State private var flow: Flow?
    @State private var query = ""
    private let store = LiveStore.shared

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        ScrollView {
            if q.isEmpty { Color.clear.frame(height: 1) }
            else if store.shown.isEmpty { Notice(.searchX, L("iptv.noResults", ["q": q])).frame(height: 420).transition(.opacity) }
            else { ChannelWall(channels: store.shown, flow: $flow, side: 0).padding(.vertical, 40) }
        }
        .scrollClipDisabled()
        .toolbar(.hidden, for: .tabBar)
        .searchable(text: $query, prompt: L("iptv.searchPlaceholder"))
        .onChange(of: query) { store.query = query }
        .onCovered { if !session.isPresented { store.query = "" } }
        // A keyboard that goes away over it may give the focus to what lies here.
        .disabled(flow != nil)
        .fullScreenCover(item: $flow) { FlowView(flow: $0).environment(session).tvLook(model) }
    }
}
