import SwiftUI

/// A server's address and sign-in: new, or one that exists. New: what one has
/// to say, then 连接, which tests, asks for the share and opens it.
struct ServerEditor: View {
    @State private var draft: ServerDraft
    @State private var isSaving = false
    @State private var quick = QuickConnect()
    @FocusState private var focus: Field?
    @Environment(Router.self) private var router

    enum Field: Hashable { case host, path, user, password, port, connect }

    init(server: API.MountServer, isNew: Bool) { _draft = State(initialValue: ServerDraft(server, isNew: isNew)) }

    private var kind: ServerKind { draft.kind }

    var body: some View {
        if kind.isDrive { DriveScreen(draft: draft) } else if kind.id == "Plex", draft.isNew { PlexScreen(draft: draft) } else {
            HStack(alignment: .top, spacing: 80) {
                side
                Form {
                    Group {
                        Section(L("servers.editor.sectionAddress")) { address }
                        Section(L("servers.editor.sectionAccount")) { account }
                        Section { actions }
                        Section(L("servers.editor.sectionDisplay")) { looks }
                    }
                    .glassRows()
                }
                .roomForFocus()
                .motion(.layout, value: isSafe)
                .motion(.layout, value: draft.server.privateKey.isEmpty)
            }
            .padding(.horizontal, Measure.side)
            .ignoresSafeArea(edges: [.horizontal, .bottom])
            .opened()
            // The first thing that is still missing.
            .defaultFocus($focus, first, priority: .userInitiated)
            .onDisappear { quick.stop() }
            // A whole address is taken apart as soon as one goes on from it.
            .onChange(of: focus) { was, _ in if was == .host { Task { await draft.split() } } }
        }
    }

    private var first: Field { !draft.isNew ? .connect : draft.host.isEmpty ? .host : kind.id == "NFS" ? .path : .user }

    private var side: some View {
        VStack(spacing: 24) {
            KindMark(kind: kind, size: 150)
            Text(verbatim: draft.server.name.isEmpty ? kind.id : draft.server.name).font(.tvRow).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.center)
            ZStack(alignment: .top) {
                if let c = quick.code { QuickCode(code: c).transition(.opacity) } else if case .failed(let why) = quick.phase {
                    Text(verbatim: why).font(.tvFacts).foregroundStyle(.bad).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).transition(.opacity).accessibilityIdentifier("quick.failed")
                } else { Verdict(draft: draft).transition(.opacity) }
            }
        }
        .frame(width: 460).padding(.top, 130)
    }

    // MARK: What there is to say

    private var isSafe: Bool { ["https", "ftps"].contains(draft.server.scheme) }

    /// All parts of an address in the open: a port nobody finds is a server nobody reaches.
    @ViewBuilder private var address: some View {
        @Bindable var draft = draft
        FormField(L("servers.editor.host")) {
            TextField(kind.id == "WebDAV" ? "dav.example.com" : "nas.local", text: $draft.server.host).keyboardType(.URL).textContentType(.URL)
                .submitLabel(.next).onSubmit { Task { await draft.split() }; next(.host) }.focused($focus, equals: .host).accessibilityIdentifier("server.host")
        }
        FormField(L("servers.editor.port")) {
            TextField(String(kind.defaultPort(draft.server.scheme)), text: ServerDraft.digits($draft.server.port)).keyboardType(.numberPad)
                .submitLabel(.next).onSubmit { next(.port) }.focused($focus, equals: .port).accessibilityIdentifier("server.port")
        }
        if kind.id == "NFS" {
            FormField(L("servers.editor.mountPort")) { TextField(L("servers.editor.auto"), text: ServerDraft.digits($draft.server.mountPort)).keyboardType(.numberPad).accessibilityIdentifier("server.mountPort") }
        }
        if kind.usesHTTP { SetToggle(L("sources.https"), isOn: draft.scheme("https", "http")).accessibilityIdentifier("server.https") }
        if kind.id == "FTP" { SetToggle(L("sources.ftps"), isOn: draft.scheme("ftps", "ftp")).accessibilityIdentifier("server.https") }
        if isSafe { SetToggle(L("servers.editor.skipTls"), isOn: $draft.server.skipTlsVerify).accessibilityIdentifier("server.skipTls") }
        FormField(L(kind.pathLabel)) {
            TextField(kind.pathPrompt.isEmpty ? L("common.optional") : kind.pathPrompt, text: $draft.server.path)
                .submitLabel(.next).onSubmit { next(.path) }.focused($focus, equals: .path).accessibilityIdentifier("server.path")
        }
    }

    @ViewBuilder private var account: some View {
        @Bindable var draft = draft
        if kind.id == "NFS" {
            FormField("UID") { TextField("0", text: ServerDraft.digits($draft.server.uid)).keyboardType(.numberPad) }
            FormField("GID") { TextField("0", text: ServerDraft.digits($draft.server.gid)).keyboardType(.numberPad) }
        } else {
            FormField(L("servers.editor.username")) {
                TextField(kind.id == "SMB" ? L("servers.editor.usernameSmbPlaceholder") : kind.needsPassword ? "" : L("common.optional"), text: $draft.server.username).textContentType(.username)
                    .submitLabel(.next).onSubmit { next(.user) }.focused($focus, equals: .user).accessibilityIdentifier("server.user")
            }
            FormField(L(kind.isMedia && !kind.needsPassword ? "servers.editor.passwordOrApiKey" : "servers.editor.password")) {
                SecureField(kind.needsPassword ? "" : L("common.optional"), text: $draft.server.password).textContentType(.password)
                    .submitLabel(.done).onSubmit { next(.password) }.focused($focus, equals: .password).accessibilityIdentifier("server.password")
            }
        }
        if kind.id == "Jellyfin" {
            Button { quick.isBusy ? quick.stop() : quick.begin(draft) { connect() } } label: { FormAction(L(quick.isBusy ? "common.cancel" : "sources.quick"), icon: quick.isBusy ? .x : .link, isBusy: quick.phase == .asking) }
                .disabled(draft.host.isEmpty).accessibilityIdentifier("server.quick")
        }
        if kind.id == "SFTP" {
            FormField(L("servers.editor.privateKey")) { SecureField(L("common.optional"), text: draft.key).accessibilityIdentifier("server.key") }
            if !draft.server.privateKey.isEmpty {
                FormField(L("servers.editor.keyPassphrase")) { SecureField(L("common.optional"), text: $draft.server.keyPassphrase).accessibilityIdentifier("server.keyPassphrase") }
            }
            if !draft.server.hostKey.isEmpty {
                Button { draft.server.hostKey = "" } label: { FormAction(L("servers.editor.hostKey"), icon: .x, detail: L("servers.editor.clear")) }
            }
        }
    }

    /// From a field to the one after it, and from the last to 连接.
    private func next(_ f: Field) {
        let order: [Field] = [.host, .port, .path] + (kind.id == "NFS" ? [] : [.user, .password]) + [.connect]
        focus = order.firstIndex(of: f).flatMap { order.indices.contains($0 + 1) ? order[$0 + 1] : nil } ?? .connect
    }

    @ViewBuilder private var actions: some View {
        let isBusy = draft.isTesting || isSaving
        if draft.isNew {
            Button { connect() } label: { FormAction(L(draft.isTesting ? "servers.editor.testing" : "sources.connect"), icon: .link, isBusy: isBusy) }
                .disabled(draft.host.isEmpty).focused($focus, equals: .connect).accessibilityIdentifier("server.connect")
            if draft.result?.ok == false {
                Button { Task { await save() } } label: { FormAction(L("sources.saveAnyway"), icon: .check) }.accessibilityIdentifier("server.save")
            }
        } else {
            Button { Task { await save() } } label: { FormAction(L("common.save"), icon: .check) }
                .disabled(draft.host.isEmpty).focused($focus, equals: .connect).accessibilityIdentifier("server.save")
            Button { Task { await draft.split(); await draft.test() } } label: { FormAction(L(draft.isTesting ? "servers.editor.testing" : "servers.editor.testConnection"), icon: .activity, isBusy: isBusy) }
                .disabled(draft.host.isEmpty).accessibilityIdentifier("server.test")
            if let all = draft.result?.shares, !all.isEmpty {
                Menu {
                    ForEach(all, id: \.self) { s in Button(s) { draft.server.path = "/" + s } }
                    Button(L("sources.allShares")) { draft.server.path = "" }
                } label: { FormAction(L("servers.editor.chooseShare"), icon: .folder, detail: draft.server.path) }
            }
        }
    }

    // MARK: How it is shown, and to the server

    @ViewBuilder private var looks: some View {
        @Bindable var draft = draft
        FormField(L("servers.editor.name")) { TextField(draft.host.isEmpty ? kind.id : draft.host, text: $draft.server.name).accessibilityIdentifier("server.name") }
        FormField(L("servers.editor.remark")) { TextField(L("common.optional"), text: $draft.server.remark).accessibilityIdentifier("server.remark") }
        if kind.usesHTTP { FormField("User-Agent") { TextField(L("common.default"), text: $draft.server.userAgent).accessibilityIdentifier("server.agent") } }
    }

    // MARK: Doing

    /// Tests, and goes on by itself when there is nothing left to ask.
    private func connect() {
        guard !draft.isTesting, !isSaving else { return }
        Task {
            await draft.split()
            guard var r = await draft.test(), r.ok else { return }
            #if DEBUG
            // The lab's server has one share only.
            if CommandLine.arguments.contains("-more-shares") { r.shares += ["家庭影片", "Backups of the Living Room Mac mini 2019–2026", "music", "photo"] }
            #endif
            // It answers, but nobody said who comes.
            if kind.isMedia, draft.server.username.isEmpty, draft.server.password.isEmpty { focus = .user; return }
            if kind.id == "SMB", draft.server.path.trimmingCharacters(in: ["/", " "]).isEmpty, !r.shares.isEmpty {
                if r.shares.count > 1 { router.push(.shares(draft.server, r.shares)); return }
                draft.server.path = "/" + r.shares[0]
            }
            await save()
        }
    }

    private func save() async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            let s = try await draft.save()
            // Back leads from the new server to the start, not to the form.
            if draft.isNew { router.replace(.place(.server(s.id))) } else { router.pop() }
        } catch { Toast.error(error.localizedDescription) }
    }
}

// MARK: - Pieces of the form

/// The code to type in on the phone.
private struct QuickCode: View {
    let code: String
    var body: some View {
        VStack(spacing: 18) {
            Text(verbatim: code.count == 6 ? code.prefix(3) + " " + code.suffix(3) : code).font(.system(size: 76, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(.white).contentTransition(.numericText())
                .accessibilityLabel(code).accessibilityIdentifier("quick.code")
            Text(L("sources.quick")).font(.tvFacts).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            ProgressView().padding(.top, 10)
        }
    }
}

/// A filled field says what it is only here.
struct FormField<Field: View>: View {
    let title: String
    @ViewBuilder let field: Field
    init(_ title: String, @ViewBuilder field: () -> Field) { self.title = title; self.field = field() }
    var body: some View {
        HStack(spacing: 32) {
            Text(verbatim: title).foregroundStyle(.white.opacity(0.6)).lineLimit(1).minimumScaleFactor(0.8).frame(width: 260, alignment: .leading)
            field.autocorrectionDisabled().textInputAutocapitalization(.never)
        }
    }
}

/// Something to do; in the colours of its row, which turn round with the focus.
struct FormAction: View {
    let title: String, icon: IconName
    var detail = "", isBusy = false
    init(_ title: String, icon: IconName, detail: String = "", isBusy: Bool = false) { (self.title, self.icon, self.detail, self.isBusy) = (title, icon, detail, isBusy) }
    var body: some View {
        HStack(spacing: 24) {
            ZStack { if isBusy { ProgressView() } else { Icon(icon, size: 36) } }.frame(width: 40, height: 40)
            Text(verbatim: title)
            Spacer(minLength: 0)
            if !detail.isEmpty { Text(verbatim: detail).foregroundStyle(.secondary).lineLimit(1) }
        }
    }
}

/// What the test found, in plain words.
struct Verdict: View {
    let draft: ServerDraft
    var body: some View {
        ZStack(alignment: .top) {
            if let r = draft.result, !draft.isTesting {
                let asks = r.ok && draft.kind.isMedia && draft.server.username.isEmpty && draft.server.password.isEmpty
                VStack(spacing: 14) {
                    Icon(r.ok ? .circleCheck : .circleAlert, size: 44).foregroundStyle(r.ok ? .ok : .bad)
                    Text(verbatim: r.ok && !asks ? L("sources.connected", ["ms": r.latencyMs]) : r.message.isEmpty ? L("sources.offline") : r.message)
                        .font(.tvFacts).foregroundStyle(.white.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
                    // What exactly it was: here is nowhere to look it up later.
                    if !r.ok, !r.detail.isEmpty, r.detail != r.message { Text(verbatim: r.detail).font(.tvDetail).foregroundStyle(.white.opacity(0.55)).lineLimit(6) }
                }
                .multilineTextAlignment(.center)
                .transition(.opacity)
                .accessibilityElement(children: .combine).accessibilityIdentifier(r.ok ? "server.ok" : "server.failed")
            }
        }
        .frame(maxWidth: .infinity, minHeight: 220, alignment: .top)
        .motion(.quick, value: draft.isTesting)
    }
}
