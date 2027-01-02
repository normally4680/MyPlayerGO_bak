import SwiftUI

/// Plex: the phone reads the code and says yes; then one of the account's
/// servers. Address and token by hand as well.
struct PlexScreen: View {
    let draft: ServerDraft
    @State private var login = PlexLogin()
    @State private var isSaving = false
    @FocusState private var focus: String?
    @Environment(Router.self) private var router

    var body: some View {
        HStack(alignment: .top, spacing: 80) {
            side
            Form {
                Group {
                    if !login.servers.isEmpty { servers }
                    Section {
                        Button { login.signIn(draft) } label: {
                            FormAction(L(login.page != nil ? "sources.newCode" : "servers.editor.plexSignInAgain"), icon: .qrCode, detail: draft.server.username, isBusy: login.phase == .finding)
                        }
                        .focused($focus, equals: "code").accessibilityIdentifier("plex.code")
                    }
                    hand
                }
                .glassRows()
            }
            .roomForFocus()
        }
        .padding(.horizontal, Measure.side)
            .ignoresSafeArea(edges: [.horizontal, .bottom])
            .opened()
        .defaultFocus($focus, "code", priority: .userInitiated)
        .task {
            #if DEBUG
            if CommandLine.arguments.contains("-plex-lab") { login.service = .lab }
            #endif
            if login.phase == .idle { login.signIn(draft) }
        }
        .onDisappear { login.stop() }
        .onChange(of: focus) { was, _ in if was == "host" { Task { await draft.split() } } }
        // One server only: nothing to choose.
        .onChange(of: login.phase) { _, p in
            guard p == .done else { return }
            let on = login.servers.filter(\.online)
            if on.count == 1, login.servers.count == 1 { open(on[0]) } else if let f = on.first { focus = f.clientId }
        }
    }

    private var side: some View {
        VStack(spacing: 28) {
            ZStack {
                if let p = login.page { ScanCode(text: p.url.absoluteString, label: L("sources.plexScan")).transition(.opacity).accessibilityIdentifier("plex.qr") } else {
                    ZStack { KindMark(kind: .of("Plex"), size: 150); if login.phase == .waiting || login.phase == .finding { ProgressView().offset(y: 130) } }.transition(.opacity)
                }
            }
            .frame(width: 400, height: 400)
            .motion(.fade, value: login.page?.id)
            if let t = trouble {
                Text(verbatim: t).font(.tvFacts).foregroundStyle(.bad).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).transition(.opacity).accessibilityIdentifier("plex.failed")
            }
            if draft.result != nil { Verdict(draft: draft) }
        }
        .frame(width: 460).padding(.top, 90)
    }

    private var trouble: String? {
        if case .failed(let t) = login.phase { return t }
        return login.phase == .done && login.servers.isEmpty ? L("servers.editor.plexNoServers") : nil
    }

    private var servers: some View {
        Section(L("servers.editor.plexChooseServer")) {
            ForEach(login.servers, id: \.clientId) { s in
                Button { open(s) } label: { FormAction(s.name, icon: .server, detail: PlexLogin.note(s), isBusy: isSaving && draft.server.host == s.host) }
                    .disabled(!s.online).focused($focus, equals: s.clientId).accessibilityIdentifier("plex.server.\(s.name)")
            }
        }
    }

    @ViewBuilder private var hand: some View {
        @Bindable var draft = draft
        Section(L("sources.plexByHand")) {
            FormField(L("servers.editor.host")) { TextField("nas.local", text: $draft.server.host).keyboardType(.URL).onSubmit { Task { await draft.split() } }.focused($focus, equals: "host").accessibilityIdentifier("server.host") }
            FormField(L("servers.editor.port")) { TextField("32400", text: ServerDraft.digits($draft.server.port)).keyboardType(.numberPad).accessibilityIdentifier("server.port") }
            Toggle(L("sources.https"), isOn: draft.scheme("https", "http")).accessibilityIdentifier("server.https")
            if draft.server.scheme == "https" { Toggle(L("servers.editor.skipTls"), isOn: $draft.server.skipTlsVerify).accessibilityIdentifier("server.skipTls") }
            FormField(L("servers.protocols.plexPathLabel")) { TextField(L("common.optional"), text: $draft.server.path).accessibilityIdentifier("server.path") }
            FormField(L("servers.editor.plexToken")) { SecureField("X-Plex-Token", text: $draft.server.password).accessibilityIdentifier("server.password") }
            Button { connect() } label: { FormAction(L(draft.isTesting ? "servers.editor.testing" : "sources.connect"), icon: .link, isBusy: draft.isTesting || isSaving) }
                .disabled(draft.host.isEmpty).accessibilityIdentifier("server.connect")
        }
    }

    private func open(_ s: API.PlexServer) { login.pick(s, draft); connect() }

    private func connect() {
        guard !draft.isTesting, !isSaving else { return }
        Task {
            await draft.split()
            guard let r = await draft.test(), r.ok else { return }
            isSaving = true
            defer { isSaving = false }
            do { router.replace(.place(.server(try await draft.save().id))) } catch { Toast.error(error.localizedDescription) }
        }
    }
}

#if DEBUG
extension PlexLogin.Service {
    /// An account of nobody, whose server is the lab's: `-plex-lab`.
    static var lab: Self {
        var pin = API.PlexPin(), asked = 0
        (pin.id, pin.authUrl) = (1, "https://app.plex.tv/auth#?clientID=lab&code=lab-code-for-pictures&context%5Bdevice%5D%5Bproduct%5D=MyPlayerGO")
        var s = API.PlexServer(), off = API.PlexServer()
        (s.name, s.clientId, s.scheme, s.host, s.port, s.token, s.online, s.owned, s.local) = ("Lab Plex", "lab", "http", "127.0.0.1", 13240, "lab-plex-token", true, true, true)
        (off.name, off.clientId) = ("Holiday House", "away")
        return Self(start: { pin }, check: { _ in asked += 1; var a = API.PlexAccount(); if asked > 4 { (a.token, a.username) = ("lab", "lab") }; return a }, servers: { _ in [s, off] })
    }
}
#endif
