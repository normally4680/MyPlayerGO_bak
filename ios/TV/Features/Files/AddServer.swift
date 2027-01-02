import SwiftUI

/// Who announces themselves in the network, and the one whose address is
/// being looked up.
@Observable
final class Nearby {
    let discovery = NetworkDiscovery()
    private(set) var resolving: String?
    /// The first moments: somebody may still answer.
    private(set) var isLooking = true
    @ObservationIgnored private var clock: Task<Void, Never>?

    func start() {
        #if DEBUG
        // Pictures and tests don't show who else is in the network.
        if CommandLine.arguments.contains("-alone") { discovery.pretend(); isLooking = false; return }
        #endif
        discovery.start()
        clock = clock ?? Task { try? await Task.sleep(for: .seconds(5)); withMotion(.layout) { isLooking = false } }
    }
    func stop() { discovery.stop() }

    /// Without those that were added: they keep the name they had here.
    func new(_ known: [API.MountServer]) -> [NetworkDiscovery.Found] {
        discovery.servers.filter { f in !known.contains { $0.protocol == f.protocol && ($0.name == f.name || $0.host.lowercased().hasPrefix(f.name.lowercased() + ".")) } }
    }

    func choose(_ f: NetworkDiscovery.Found, _ router: Router) {
        guard resolving == nil else { return }
        withMotion(.quick) { resolving = f.id }
        let from = router.top, tab = router.tab
        Task {
            let s = await discovery.draft(of: f)
            withMotion(.quick) { resolving = nil }
            // Not when the page was left meanwhile.
            if router.tab == tab, router.top == from { router.push(.editServer(s, isNew: true)) }
        }
    }
}

struct NearbyCards: View {
    let nearby: Nearby
    let found: [NetworkDiscovery.Found]
    let focus: FocusState<String?>.Binding
    @Environment(Router.self) private var router
    var body: some View {
        CardSection(L("sources.nearby")) {
            ForEach(found) { f in
                Button { nearby.choose(f, router) } label: { ChoiceCard(title: f.name, detail: f.protocol, kind: .of(f.protocol), isBusy: nearby.resolving == f.id) }
                    .focused(focus, equals: f.id).accessibilityIdentifier("nearby.\(f.name)")
            }
        }
        .motion(.layout, value: found)
    }
}

/// What can be added: first what answers in the network, then every kind.
struct SourceKinds: View {
    let nearby: Nearby
    var hasFocus: Binding<Bool> = .constant(false)
    @FocusState private var focus: String?
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let found = nearby.new(model.servers)
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: Measure.rows) {
                // Its place is kept while somebody may still answer.
                if !found.isEmpty { NearbyCards(nearby: nearby, found: found, focus: $focus).transition(.opacity) } else if nearby.isLooking {
                    CardSection(L("sources.nearby")) { ProgressView().frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 28).frame(height: 128) }.transition(.opacity)
                }
                kinds(L("sources.fileServers"), ServerKind.files)
                kinds(L("nav.servers"), ServerKind.media)
                kinds(L("drives.extName"), ServerKind.drives)
            }
            .frame(maxWidth: .infinity)
            // Or without the remote: typing is for a phone.
            PhoneSetup().padding(.trailing, Measure.side).padding(.top, 12)
        }
        // From the tabs, which stand in the middle, to where reading starts.
        .focusSection()
        .defaultFocus($focus, found.first?.id ?? ServerKind.files[0].id, priority: .userInitiated)
        .onChange(of: focus) { _, f in hasFocus.wrappedValue = f != nil }
    }

    private func kinds(_ title: String, _ all: [ServerKind]) -> some View {
        CardSection(title, columns: 4) {
            ForEach(all) { k in
                Button { router.push(.editServer(k.draft(), isNew: true)) } label: { ChoiceCard(title: k.name, kind: k) }.focused($focus, equals: k.id).accessibilityIdentifier("kind.\(k.id)")
            }
        }
    }
}

struct AddServerScreen: View {
    @State private var nearby = Nearby()
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Measure.rows) {
                PageTitle(L("sources.add"))
                SourceKinds(nearby: nearby)
            }
            .padding(.bottom, Measure.bottom)
        }
        .pageScroll()
        .opened()
        .task { nearby.start() }
        .onDisappear { nearby.stop() }
    }
}

/// The shares of a server that was signed in to: one of them, or all.
struct SharesScreen: View {
    let server: API.MountServer
    let shares: [String]
    @Environment(Router.self) private var router
    @State private var isSaving = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Measure.rows) {
                PageTitle(L("servers.editor.chooseShare"))
                CardSection(server.displayName) {
                    ForEach(shares, id: \.self) { s in Button { choose("/" + s) } label: { ChoiceCard(title: s) }.accessibilityIdentifier("share.\(s)") }
                    Button { choose("") } label: { ChoiceCard(title: L("sources.allShares"), icon: .server) }.accessibilityIdentifier("share.all")
                }
            }
            .padding(.bottom, Measure.bottom)
        }
        .pageScroll()
        .opened()
    }

    private func choose(_ path: String) {
        guard !isSaving else { return }
        isSaving = true
        var s = server
        s.path = path
        Task {
            // Back leads from the new server to the start, not to the form.
            do { router.replace(.place(.server(try await ServerDraft(s, isNew: true).save().id))) } catch { isSaving = false; Toast.error(error.localizedDescription) }
        }
    }
}
