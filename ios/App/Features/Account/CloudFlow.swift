import SwiftUI

/// Finding the folder an account syncs through, and what happens there:
/// signing in to an account it holds, or putting this one into it.
@Observable
final class CloudFlow {
    enum Page: Hashable {
        case newServer(API.MountServer)
        case folder(server: String, path: String)
        case account(API.RemoteAccount, API.LocalProfile)
        case conflict(API.RemoteAccount, API.LocalProfile)
    }
    let purpose: CloudPurpose
    var path: [Page] = []
    /// A new account that goes into the folder at once (在这里创建账户).
    var creatingAt: Place?
    struct Place: Identifiable { let location: API.LocalProfile; var id: String { location.syncServerId + location.syncFolder } }

    init(_ p: CloudPurpose) { purpose = p }
}

struct CloudSheet: View {
    @State private var flow: CloudFlow
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    init(_ purpose: CloudPurpose) { _flow = State(initialValue: CloudFlow(purpose)) }

    private var servers: [API.MountServer] { model.servers.filter { CloudPurpose.kinds.contains($0.protocol) && $0.driveKind == nil } }

    var body: some View {
        NavigationStack(path: $flow.path) {
            List {
                if !servers.isEmpty {
                    Section(L(flow.purpose == .signIn ? "account.syncWhereSignIn" : "account.syncWhere")) {
                        ForEach(servers) { s in
                            Button { flow.path.append(.folder(server: s.id, path: "/")) } label: { row(s.displayName, s.icon, detail: s.protocol) }.accessibilityIdentifier("sync.server.\(s.displayName)")
                        }
                    }
                }
                Section(L("account.addServerSection")) {
                    ForEach(CloudPurpose.kinds, id: \.self) { k in
                        Button { flow.path.append(.newServer(ServerKind.of(k).draft())) } label: { row(k, ServerKind.of(k).icon) }.accessibilityIdentifier("sync.add.\(k)")
                    }
                }
            }
            .kitForm()
            .navigationTitle(flow.purpose.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
            .navigationDestination(for: CloudFlow.Page.self) { p in
                switch p {
                case .newServer(let s): ServerEditor(server: s, isNew: true) { saved in flow.path = [.folder(server: saved.id, path: "/")] }
                case .folder(let server, let path): SyncFolderPage(flow: flow, server: server, path: path, close: { dismiss() })
                case .account(let r, let at): SignInPage(account: r, location: at, close: { dismiss() })
                case .conflict(let r, let at): ConflictPage(account: r, location: at, close: { dismiss() })
                }
            }
        }
        .sheet(item: $flow.creatingAt) { p in AccountEditor(.create, cloudAt: p.location) { dismiss() } }
    }

    private func row(_ title: String, _ icon: IconName, detail: String? = nil) -> some View {
        HStack(spacing: 14) {
            RowLabel(title, icon: icon)
            Spacer(minLength: 8)
            if let detail { Text(verbatim: detail).foregroundStyle(.ink3) }
            Icon(.chevronRight, style: .line, size: 14).foregroundStyle(.ink4)
        }
        .contentShape(.rect)
    }
}

/// One folder of the server: the accounts in it, its folders, a new one.
private struct SyncFolderPage: View {
    let flow: CloudFlow
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @State private var folder: SyncFolder
    @State private var names = false
    @State private var name = ""

    init(flow: CloudFlow, server: String, path: String, close: @escaping () -> Void) {
        (self.flow, self.close) = (flow, close)
        _folder = State(initialValue: SyncFolder(server: server, path: path))
    }

    private var suggestion: API.Entry? { folder.suggestion(isFirst: flow.path.count == 2) }

    var body: some View {
        List {
            if let error = folder.error { Section { ErrorLine(error) } }
            switch folder.listing {
            case .loading: Section { HStack { Spacer(); Spinner(size: 22).foregroundStyle(.ink3); Spacer() }.listRowBackground(Color.clear) }
            case .failed(let m): Section { ErrorLine(m); Button(L("common.retry")) { Task { await folder.load() } } }
            case .loaded:
                if let accounts = folder.accounts, !accounts.isEmpty { Section(L("account.inFolder")) { ForEach(accounts) { account($0) } } }
                Section(L("account.folders")) {
                    if folder.isTop, suggestion == nil {
                        Button { make(SyncFolder.suggested) } label: { RowLabel(L("account.createSuggested"), icon: .folderPlus) }.disabled(folder.isBusy).accessibilityIdentifier("sync.suggested")
                    }
                    if let s = suggestion { row(s, isSuggested: true) }
                    ForEach(folder.folders.filter { $0.path != suggestion?.path }) { row($0, isSuggested: false) }
                    if folder.folders.isEmpty, !folder.isTop { Text(L("account.noSubfolders")).foregroundStyle(.ink3) }
                }
            }
        }
        .kitForm()
        .navigationTitle(folder.path == "/" ? model.server(folder.server)?.displayName ?? "" : (folder.path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if folder.listing.value != nil, !folder.isShares {
                ToolbarItem(placement: .primaryAction) { Button { name = ""; names = true } label: { Label(L("account.newFolder"), icon: .folderPlus, style: .line) } }
            }
        }
        .safeAreaBar(edge: .bottom) { if folder.listing.value != nil { bottom } }
        .alert(L("account.newFolder"), isPresented: $names) {
            TextField(L("account.newFolderPlaceholder"), text: $name)
            Button(L("common.cancel"), role: .cancel) {}
            Button(L("account.create")) { make(name) }
        }
        .task { await folder.load() }
        .disabled(folder.isBusy)
        .interactiveDismissDisabled(folder.isBusy)
    }

    @ViewBuilder private var bottom: some View {
        if folder.isShares { Text(L("account.pickShare")).font(.footnote).foregroundStyle(.ink2).padding(.bottom, 12) } else if folder.accounts != nil {
            if flow.purpose == .signIn {
                // Nobody here yet: an account can begin in this folder.
                if folder.accounts?.isEmpty == true {
                    VStack(spacing: 10) {
                        Text(L("account.noAccountsHere")).font(.footnote).foregroundStyle(.ink2)
                        if !model.settings.accountEnabled { SoftButton(L("account.create.fromFolder"), icon: .userPlus, wide: true) { flow.creatingAt = .init(location: folder.location) }.accessibilityIdentifier("sync.createHere") }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 12)
                }
            } else {
                Button { Task { await use() } } label: { CapsuleLabel(title: L("account.useThisFolder"), icon: .check, isBusy: folder.isBusy) }
                    .buttonStyle(CapsuleStyle(look: .primary, wide: true)).padding(.horizontal, 20).padding(.bottom, 12).accessibilityIdentifier("sync.use")
            }
        }
    }

    private func row(_ e: API.Entry, isSuggested: Bool) -> some View {
        Button { flow.path.append(.folder(server: folder.server, path: e.path)) } label: {
            HStack(spacing: 14) {
                RowLabel(e.name, icon: isSuggested ? .folderStar : .folder)
                Spacer(minLength: 8)
                if isSuggested { Text(L("account.suggested")).font(.footnote).foregroundStyle(.ink3) }
                Icon(.chevronRight, style: .line, size: 14).foregroundStyle(.ink4)
            }
            .contentShape(.rect)
        }
        .accessibilityIdentifier("sync.folder.\(e.name)")
    }

    @ViewBuilder private func account(_ r: API.RemoteAccount) -> some View {
        let isHere = model.profiles.contains { $0.syncEnabled && $0.syncId == r.id }
        let row = RemoteAccountRow(account: r, note: isHere ? L("account.alreadyHere") : nil, leads: flow.purpose == .signIn && !isHere)
        if flow.purpose == .signIn, !isHere {
            Button { flow.path.append(.account(r, folder.location)) } label: { row }.accessibilityIdentifier("sync.account.\(r.username)")
        } else { row }
    }

    // MARK: Doing

    private func make(_ raw: String) {
        Task {
            guard let to = await folder.make(raw) else { return }
            flow.path.append(.folder(server: folder.server, path: to))
            await folder.load()
        }
    }

    private func use() async {
        switch await folder.use() {
        case .done: close()
        case .conflict(let same): flow.path.append(.conflict(same, folder.location))
        case .failed: break
        }
    }
}

/// An account in a sync folder.
struct RemoteAccountRow: View {
    let account: API.RemoteAccount
    var note: String?
    var leads = false
    var body: some View {
        HStack(spacing: 14) {
            Avatar(profile: .init(account), size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: account.name).foregroundStyle(.ink1).lineLimit(1)
                Text(verbatim: note ?? account.username).font(.footnote).foregroundStyle(.ink3).lineLimit(1)
            }
            Spacer(minLength: 8)
            if account.hasPassword { Icon(.lock, size: 18).foregroundStyle(.ink3).accessibilityLabel(L("settings.account.password")) }
            if leads { Icon(.chevronRight, style: .line, size: 14).foregroundStyle(.ink4) }
        }
        .contentShape(.rect)
    }
}

private struct AccountHead: View {
    let account: API.RemoteAccount
    var body: some View {
        VStack(spacing: 10) {
            Avatar(profile: .init(account), size: 84)
            Text(verbatim: account.name).font(.pageTitle).foregroundStyle(.ink1).multilineTextAlignment(.center)
            Text(verbatim: account.username).font(.subheadline).foregroundStyle(.ink3)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 12)
    }
}

/// 登录云端账户. A device with records of its own is asked what becomes of them.
private struct SignInPage: View {
    @State private var cloud: CloudAccount
    let close: () -> Void
    @FocusState private var isTyping: Bool

    init(account: API.RemoteAccount, location: API.LocalProfile, close: @escaping () -> Void) {
        _cloud = State(initialValue: CloudAccount(account, at: location))
        self.close = close
    }

    var body: some View {
        let account = cloud.account
        Form {
            Section { AccountHead(account: account).listRowBackground(Color.clear) }
            if account.hasPassword, !cloud.asks {
                Section(L("settings.account.password")) {
                    SecureField(L("settings.account.password"), text: $cloud.password).textContentType(.oneTimeCode).focused($isTyping).submitLabel(.go).onSubmit { if !cloud.password.isEmpty { run("") } }.accessibilityIdentifier("sync.password")
                }
            }
            Section {
                VStack(spacing: 12) {
                    if cloud.asks {
                        Text(L("account.signInAsk")).font(.callout).foregroundStyle(.ink2).multilineTextAlignment(.center).padding(.bottom, 4)
                        button("account.mergeHere", .primary, "merge")
                        button("account.addAsNew", .soft, "new")
                    } else { button("account.signInBtn", .primary, "").disabled(account.hasPassword && cloud.password.isEmpty) }
                    if let error = cloud.error { ErrorLine(error).blurFade() }
                }
                .frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear).listRowInsets(.init())
        }
        .kitForm()
        .navigationTitle(L("account.signIn"))
        .navigationBarTitleDisplayMode(.inline)
        .disabled(cloud.busy != nil)
        .interactiveDismissDisabled(cloud.busy != nil)
        .onAppear { if account.hasPassword { isTyping = true } }
    }

    private func button(_ key: String, _ look: CapsuleStyle.Look, _ mode: String) -> some View {
        Button { run(mode) } label: { CapsuleLabel(title: L(key), isBusy: cloud.busy == mode) }.buttonStyle(CapsuleStyle(look: look, wide: true)).accessibilityIdentifier(key)
    }

    private func run(_ mode: String) {
        isTyping = false
        Task { if await cloud.signIn(mode) { close() } }
    }
}

/// The folder has an account of this 用户名: merged, or this one under another.
private struct ConflictPage: View {
    @State private var cloud: CloudAccount
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @State private var saves = false
    @State private var name = ""

    init(account: API.RemoteAccount, location: API.LocalProfile, close: @escaping () -> Void) {
        _cloud = State(initialValue: CloudAccount(account, at: location))
        self.close = close
    }

    var body: some View {
        let account = cloud.account
        Form {
            Section { AccountHead(account: account).listRowBackground(Color.clear) }
            if saves {
                Section(L("account.newUsername")) { TextField(L("account.newUsername"), text: $name).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("sync.username") }
            }
            Section {
                VStack(spacing: 12) {
                    if saves { button("account.saveAsNewConfirm", .primary, "new").disabled(AccountText.username(name).isEmpty) } else {
                        Text(L("account.cloudConflict", ["name": account.username])).font(.callout).foregroundStyle(.ink2).multilineTextAlignment(.center).padding(.bottom, 4)
                        button("account.merge", .primary, "merge")
                        SoftButton(L("account.saveAsNew"), wide: true) { withMotion(.layout) { saves = true; cloud.forgetError() } }.accessibilityIdentifier("account.saveAsNew")
                    }
                    if let error = cloud.error { ErrorLine(error).blurFade() }
                }
                .frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear).listRowInsets(.init())
        }
        .kitForm()
        .navigationTitle(L("account.cloudSection"))
        .navigationBarTitleDisplayMode(.inline)
        .disabled(cloud.busy != nil)
        .interactiveDismissDisabled(cloud.busy != nil)
        .onAppear { if name.isEmpty { name = (model.profile?.username ?? "") + "_2" } }
    }

    private func button(_ key: String, _ look: CapsuleStyle.Look, _ mode: String) -> some View {
        Button { Task { if await cloud.enable(mode, username: name) { close() } } } label: { CapsuleLabel(title: L(key), isBusy: cloud.busy == mode) }
            .buttonStyle(CapsuleStyle(look: look, wide: true)).accessibilityIdentifier(key)
    }
}
