import SwiftUI

/// 媒体库: every server that was added, with its state, order, editing and
/// removing; and those in the network that weren't.
struct ServersScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(PlayerSession.self) private var session
    @State private var nearby = Nearby()
    @State private var removing: API.MountServer?
    /// The servers there were when another page came over this one.
    @State private var covered: [String]?
    @FocusState private var focus: String?
    /// The focus is among the kinds that can be added, while there is no server.
    @State private var isChoosing = false
    @Environment(\.isOpenPage) private var isOpen

    private var media: [API.MountServer] { model.servers.filter(\.isMediaServer) }
    private var files: [API.MountServer] { model.servers.filter { !$0.isMediaServer } }
    private var found: [NetworkDiscovery.Found] { nearby.new(model.servers) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Measure.rows) {
                if model.servers.isEmpty {
                    PageTitle(L("sources.add"))
                    SourceKinds(nearby: nearby, hasFocus: $isChoosing)
                } else {
                    if !media.isEmpty { section(L("nav.servers"), media, adds: files.isEmpty) }
                    if !files.isEmpty { section(L("sources.fileServers"), files, adds: true) }
                    if !found.isEmpty { NearbyCards(nearby: nearby, found: found, focus: $focus).transition(.opacity) }
                    FolderRow()
                }
            }
            .padding(.bottom, Measure.bottom)
            .motion(.layout, value: model.servers.map(\.id))
        }
        .pageScroll()
        .belowTheSign()
        // Also when one comes down from the tabs, which stand in the middle.
        .defaultFocus($focus, media.first?.id ?? files.first?.id, priority: .userInitiated)
        .onCovered { covered = router.paths[.files]?.isEmpty == false ? model.servers.map(\.id) : nil }
        .onChange(of: isOpen) { _, on in
            // Back from a server that was just added: what had the focus is gone.
            guard on else { return }
            guard let known = covered else { return }
            covered = nil
            guard let new = model.servers.last(where: { !known.contains($0.id) }) else { return }
            hold(new.id)
        }
        // A phone added the first one while the kinds were here.
        .onChange(of: model.servers.isEmpty) { _, none in
            if !none, isOpen, isChoosing, let first = media.first ?? files.first { isChoosing = false; hold(first.id) }
        }
        .whenOpen { nearby.start() }
        .onCovered { nearby.stop() }
        .whenOpen(id: model.servers.map(\.id)) { await check() }
        .whenOpen(id: model.servers.map { $0.id + $0.libraryPaths.joined() }) { await LibraryStore.shared.load() }
        .whenOpen(id: media.map(\.id)) { for s in media { await MediaServers.shared.refresh(s.id, olderThan: 600) } }
        .alert(L("sources.deleteAsk", ["name": removing?.displayName ?? ""]), isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, presenting: removing) { s in
            Button(L("common.remove"), role: .destructive) { save { try await Backend.shared.deleteServer(s.id); await model.refresh() } }
            Button(L("common.cancel"), role: .cancel) {}
        }
    }

    /// Its card may not be there yet.
    private func hold(_ id: String) {
        Task {
            for _ in 0..<12 where focus != id && router.tab == .files && router.paths[.files]?.isEmpty != false {
                focus = id
                try? await Task.sleep(for: .milliseconds(120))
            }
        }
    }

    /// Whether they answer, and how fast: a look at each one's first folder. One
    /// that didn't is asked again soon, the others seldom, and nobody while a
    /// film plays.
    private func check() async {
        while !Task.isCancelled {
            if !session.isPresented {
                await withTaskGroup(of: Void.self) { g in
                    for s in model.servers where !s.needsLogin && (Self.checked[s.id] ?? .distantPast).timeIntervalSinceNow < (s.isBad ? -15 : -300) {
                        Self.checked[s.id] = .now
                        g.addTask { _ = try? await Backend.shared.listDirectory(s.id, path: "/") }
                    }
                }
            }
            try? await Task.sleep(for: .seconds(5))
        }
    }
    private static var checked: [String: Date] = [:]

    private func section(_ title: String, _ all: [API.MountServer], adds: Bool) -> some View {
        CardSection(title) {
            ForEach(all) { s in
                Button { router.push(.server(s.id)) } label: { ServerCard(server: s) }
                    .contextMenu { menu(s, among: all) }
                    .focused($focus, equals: s.id).accessibilityIdentifier("server.\(s.id)")
            }
            if adds {
                Button { router.push(.addServer) } label: { AddCard() }.focused($focus, equals: "add").accessibilityIdentifier("servers.add")
            }
        }
    }

    @ViewBuilder private func menu(_ s: API.MountServer, among all: [API.MountServer]) -> some View {
        let at = all.firstIndex { $0.id == s.id } ?? 0
        Button { router.push(.editServer(s, isNew: false)) } label: { Label(L("browser.editConnection"), icon: .pencil) }
        Button { router.push(.speedTest(.init(label: s.displayName, server: s.id))) } label: { Label(L("servers.speedTest"), icon: .gauge) }
        if at > 0 { Button { swap(s, all[at - 1]) } label: { Label(L("sources.moveEarlier"), icon: .arrowLeft) } }
        if at + 1 < all.count { Button { swap(s, all[at + 1]) } label: { Label(L("sources.moveLater"), icon: .arrowRight) } }
        Button(role: .destructive) { removing = s } label: { Label(L("common.remove"), icon: .trash) }
    }

    /// The order is one for all servers; two of a kind change their places in it.
    private func swap(_ a: API.MountServer, _ b: API.MountServer) {
        var l = model.servers
        guard let x = l.firstIndex(where: { $0.id == a.id }), let y = l.firstIndex(where: { $0.id == b.id }) else { return }
        l.swapAt(x, y)
        save { try await model.saveServers(l) }
    }

    private func save(_ work: @escaping () async throws -> Void) {
        Task { do { try await work() } catch { Toast.error(error.localizedDescription) } }
    }
}

// MARK: - Cards

/// A page's name, where reading starts.
struct PageTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(verbatim: text).font(.tvPage).foregroundStyle(.white).lineLimit(1).padding(.horizontal, Measure.side).padding(.top, 12).accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// A page that scrolls: to the edges of the screen at its sides, where the
    /// cards keep their own margin.
    func pageScroll() -> some View { scrollTargetBehavior(RestAtTop()).scrollIndicators(.hidden).scrollClipDisabled().ignoresSafeArea(edges: [.horizontal, .bottom]) }

    /// On top of a tab's first page: without the tabs. 返回 from them would leave
    /// the app instead of the page.
    /// The system keeps their place free: it is used.
    func opened() -> some View { modifier(Opened()) }
}

extension View {
    /// A first page: its rows begin below the sidebar's sign, and stay there while the
    /// focus is in the first one.
    func belowTheSign() -> some View { padding(.top, 72) }
}

private struct Opened: ViewModifier {
    @Environment(\.isFirstPage) private var isFirst
    func body(content: Content) -> some View {
        // A library of the sidebar is such a page and a first one: the sign of the sidebar stands above it.
        if isFirst { content.belowTheSign() } else { content.padding(.top, 48).ignoresSafeArea().toolbar(.hidden, for: .tabBar) }
    }
}

/// Wide cards, four beside each other, under their name.
struct CardSection<Cards: View>: View {
    let title: String
    let columns: Int
    @ViewBuilder let cards: Cards
    init(_ title: String, columns: Int = 4, @ViewBuilder cards: () -> Cards) { self.title = title; self.columns = columns; self.cards = cards() }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(verbatim: title).font(.tvRow).foregroundStyle(.white).lineLimit(1).accessibilityAddTraits(.isHeader)
            // Each row takes the focus over its whole width: also a last one
            // with nothing below the card one comes from.
            Group(subviews: cards) { all in
                VStack(alignment: .leading, spacing: Measure.gap) {
                    ForEach(Array(stride(from: 0, to: all.count, by: columns)), id: \.self) { i in
                        let row = all[i..<min(i + columns, all.count)]
                        HStack(alignment: .top, spacing: Measure.gap) {
                            ForEach(row) { $0.frame(maxWidth: .infinity) }
                            ForEach(row.count..<columns, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                        }
                        .focusSection()
                    }
                }
            }
            .buttonStyle(.card)
        }
        .padding(.horizontal, Measure.side)
        .focusSection()
    }
}

/// The maker's own mark, else the kind's icon.
struct KindMark: View {
    let kind: ServerKind
    var size: CGFloat = 56
    var body: some View {
        if let m = kind.mark { Image(m).resizable().aspectRatio(contentMode: .fit).frame(width: size, height: size).accessibilityHidden(true) } else {
            Icon(kind.icon, size: size).foregroundStyle(.white.opacity(0.9))
        }
    }
}

/// A server: whose it is, what it is called, whether it answers. What it holds
/// looks in from the side.
struct ServerCard: View {
    let server: API.MountServer

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                KindMark(kind: .of(server)).padding(.leading, server.mark != nil ? 0 : -8)
                Spacer()
            }
            Spacer(minLength: 0)
            Text(verbatim: server.displayName).font(.tvBody.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
            state
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: 256)
        .background { ServerArt(server: server) }
        .background(Color.cardPlate)
        .accessibilityElement(children: .combine)
    }

    private var state: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if server.isBad {
                Circle().fill(.bad).frame(width: 12, height: 12)
                Text(verbatim: server.needsLogin || server.lastError.isEmpty ? server.state : server.lastError.withoutTrace).lineLimit(3).foregroundStyle(.white.opacity(0.8))
            } else {
                switch server.status {
                case "online": Circle().fill(.ok).frame(width: 12, height: 12)
                case "checking": ProgressView().scaleEffect(0.5).frame(width: 12, height: 12)
                default: EmptyView()
                }
                Text(verbatim: server.kindName)
                if server.status == "online", server.latencyMs > 0 { Text(verbatim: "\(server.latencyMs) ms").monospacedDigit().contentTransition(.numericText()) }
            }
        }
        .font(.tvDetail).foregroundStyle(.white.opacity(0.6))
        .motion(.quick, value: server.status).motion(.quick, value: server.latencyMs)
    }
}

/// A film of the server, melting into its card.
private struct ServerArt: View {
    let server: API.MountServer

    static func image(of server: API.MountServer) -> String {
        if server.isMediaServer {
            guard let h = MediaServers.shared.home(server.id).value else { return "" }
            return (h.featured + h.latest.flatMap(\.items)).lazy.map { $0.backdropUrl.isEmpty ? $0.wideImage : $0.backdropUrl }.first { !$0.isEmpty } ?? ""
        }
        for w in LibraryStore.shared.shelves.filter({ $0.server == server.id }).flatMap(\.works).prefix(12) {
            let m = MetaStore.shared.slot(for: w.sample).meta
            if let b = [m?.backdropUrl ?? "", w.sample.backdropUrl].first(where: { !$0.isEmpty }) { return b }
        }
        return ""
    }

    var body: some View {
        let image = Self.image(of: server)
        ZStack {
            if !image.isEmpty {
                RemoteImage(image, placeholder: false).transition(.opacity)
                // The words stand on it whatever it shows.
                LinearGradient(stops: [.init(color: Color.black.opacity(0.62), location: 0.1), .init(color: Color.black.opacity(0.42), location: 0.5), .init(color: Color.black.opacity(0.05), location: 1)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: Color.black.opacity(0.66), location: 1)], startPoint: .top, endPoint: .bottom)
            }
        }
        .motion(.fade, value: image)
    }
}

private struct AddCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Icon(.plus, size: 56).foregroundStyle(.white.opacity(0.9)).padding(.leading, -8)
            Spacer(minLength: 0)
            Text(verbatim: L("sources.add")).font(.tvBody.weight(.semibold)).foregroundStyle(.white).lineLimit(2)
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: 256)
        .background(Color.cardPlate.opacity(0.6))
    }
}

/// Mark and name in one line: a kind of server, a share, somebody in the network.
struct ChoiceCard: View {
    let title: String
    var detail = ""
    var kind: ServerKind?
    var icon: IconName = .folder
    var isBusy = false

    var body: some View {
        HStack(spacing: 22) {
            ZStack {
                if isBusy { ProgressView().transition(.opacity) } else if let kind { KindMark(kind: kind, size: 52).transition(.opacity) } else { Icon(icon, size: 52).foregroundStyle(.white.opacity(0.9)).transition(.opacity) }
            }
            .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.tvBody.weight(.semibold)).foregroundStyle(.white).lineLimit(detail.isEmpty ? 2 : 1).truncationMode(.middle)
                if !detail.isEmpty { Text(verbatim: detail).font(.tvDetail).foregroundStyle(.white.opacity(0.6)).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: 128)
        .background(Color.cardPlate)
        .motion(.quick, value: isBusy)
        .accessibilityElement(children: .combine)
    }
}
