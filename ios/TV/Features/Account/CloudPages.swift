import SwiftUI

/// Which server the account lies on, or goes to: one that is there, one that
/// announces itself, or a new one.
struct CloudServers: View {
    let purpose: CloudPurpose
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var nearby = Nearby()
    @Environment(\.endFlow) private var end

    private var servers: [API.MountServer] { model.servers.filter { CloudPurpose.kinds.contains($0.protocol) && $0.driveKind == nil } }
    private var found: [NetworkDiscovery.Found] { nearby.new(model.servers).filter { CloudPurpose.kinds.contains($0.protocol) } }

    var body: some View {
        SettingsFrame(purpose.title, .icon(.cloud)) { if purpose == .signIn { PhoneSetup(size: 360) } else { SidePicture(picture: .icon(.cloud)) } } rows: {
            if !servers.isEmpty {
                SetSection(L(purpose == .signIn ? "account.syncWhereSignIn" : "account.syncWhere")) {
                    ForEach(servers) { s in Button { router.push(.server(s.id)) } label: { row(s.icon, s.displayName, s.protocol) }.accessibilityIdentifier("sync.server.\(s.displayName)") }
                }
            }
            if !found.isEmpty {
                SetSection(L("sources.nearby")) {
                    ForEach(found) { f in Button { nearby.choose(f, router) } label: { row(ServerKind.of(f.protocol).icon, f.name, f.protocol, isBusy: nearby.resolving == f.id) }.accessibilityIdentifier("nearby.\(f.name)") }
                }
            }
            SetSection(L("account.addServerSection")) {
                ForEach(CloudPurpose.kinds, id: \.self) { k in
                    Button { router.push(.editServer(ServerKind.of(k).draft(), isNew: true)) } label: { row(ServerKind.of(k).icon, k, "") }.accessibilityIdentifier("sync.add.\(k)")
                }
            }
        }
        .onChange(of: PhoneLink.shared.signIns) { if purpose == .signIn { end() } }
        .whenOpen { nearby.start() }
        .onCovered { nearby.stop() }
    }

    private func row(_ icon: IconName, _ title: String, _ detail: String, isBusy: Bool = false) -> some View {
        HStack(spacing: 26) { Icon(icon, size: 38); RowText(title, isBusy ? "" : detail); if isBusy { ProgressView() } }
    }
}

/// One folder of the server: the accounts in it, its folders, a new one.
struct CloudFolder: View {
    let purpose: CloudPurpose
    let isFirst: Bool
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.endFlow) private var end
    @State private var folder: SyncFolder
    @State private var names = false
    @State private var name = ""
    @State private var isSlow = false

    init(purpose: CloudPurpose, server: String, path: String, isFirst: Bool) {
        (self.purpose, self.isFirst) = (purpose, isFirst)
        _folder = State(initialValue: SyncFolder(server: server, path: path))
    }

    private var isWaiting: Bool { folder.listing.phase == 0 || folder.isLooking }
    private var suggestion: API.Entry? { folder.suggestion(isFirst: isFirst) }
    private var title: String { folder.path == "/" ? model.server(folder.server)?.displayName ?? "" : (folder.path as NSString).lastPathComponent }

    var body: some View {
        SettingsFrame(title, .icon(.folder)) {
            switch folder.listing {
            case _ where isWaiting:
                FocusHolder()
                if isSlow { ProgressView().frame(maxWidth: .infinity).transition(.opacity) }
            case .failed(let m):
                SetSection {
                    problem(m)
                    Button(L("common.retry")) { Task { await folder.load() } }.accessibilityIdentifier("sync.retry")
                    if let s = model.server(folder.server) { Button(L("browser.editConnection")) { router.push(.editServer(s, isNew: false)) }.accessibilityIdentifier("sync.edit") }
                }
            default: loaded
            }
        }
        .whenOpen { await folder.load() }
        .task(id: isWaiting) { isSlow = false; guard isWaiting else { return }; try? await Task.sleep(for: .milliseconds(250)); if !Task.isCancelled { withMotion(.fade) { isSlow = true } } }
        .alert(L("account.newFolder"), isPresented: $names) {
            TextField(L("account.newFolderPlaceholder"), text: $name)
            Button(L("account.create")) { make(name) }
            Button(L("common.cancel"), role: .cancel) {}
        }
    }

    private func problem(_ m: String) -> some View { Text(verbatim: m).foregroundStyle(.bad).lineLimit(4) }

    @ViewBuilder private var loaded: some View {
        if let e = folder.error { SetSection { problem(e) } }
        if folder.isShares { SetSection { Text(L("account.pickShare")).foregroundStyle(.ink2) } }
        if let accounts = folder.accounts, !accounts.isEmpty { SetSection(L("account.inFolder")) { ForEach(accounts) { account($0) } } }
        if folder.accounts != nil {
            if purpose != .signIn {
                SetSection {
                    Button { Task { await use() } } label: { HStack { RowText(L("account.useThisFolder")); if folder.isBusy { ProgressView() } else { Icon(.check, size: 32) } } }.accessibilityIdentifier("sync.use")
                }
            } else if folder.accounts?.isEmpty == true, !model.settings.accountEnabled, !folder.isTop {
                // Nobody here yet: an account can begin in this folder.
                SetSection(L("account.noAccountsHere")) { SetLink(L("account.create.fromFolder")) { router.push(.flow(.createAt(folder.location))) }.accessibilityIdentifier("sync.createHere") }
            }
        }
        SetSection(L("account.folders")) {
            if let s = suggestion { row(s, isSuggested: true) }
            ForEach(folder.folders.filter { $0.path != suggestion?.path }) { row($0, isSuggested: false) }
            if !folder.isShares {
                if folder.isTop, suggestion == nil { Button { make(SyncFolder.suggested) } label: { line(.folderPlus, L("account.createSuggested")) }.accessibilityIdentifier("sync.suggested") }
                Button { name = ""; names = true } label: { line(.folderPlus, L("account.newFolder")) }.accessibilityIdentifier("sync.newFolder")
            }
        }
    }

    private func line(_ icon: IconName, _ title: String, _ detail: String = "") -> some View { HStack(spacing: 26) { Icon(icon, size: 38); RowText(title, detail) } }

    private func row(_ e: API.Entry, isSuggested: Bool) -> some View {
        Button { router.push(.folder(server: folder.server, path: e.path)) } label: { line(isSuggested ? .folderStar : .folder, e.name, isSuggested ? L("account.suggested") : "") }.accessibilityIdentifier("sync.folder.\(e.name)")
    }

    @ViewBuilder private func account(_ r: API.RemoteAccount) -> some View {
        let isHere = model.profiles.contains { $0.syncEnabled && $0.syncId == r.id }
        let row = HStack(spacing: 26) {
            Avatar(profile: .init(r), size: 64)
            RowText(r.name, isHere ? L("account.alreadyHere") : r.username)
            if r.hasPassword { Icon(.lock, size: 28).accessibilityLabel(L("settings.account.password")) }
        }
        if purpose == .signIn, !isHere { Button { router.push(.flow(.account(r, folder.location))) } label: { row }.accessibilityIdentifier("sync.account.\(r.username)") } else { row }
    }

    private func make(_ raw: String) {
        Task {
            guard let to = await folder.make(raw) else { return }
            router.push(.folder(server: folder.server, path: to))
            await folder.load()
        }
    }

    private func use() async {
        switch await folder.use() {
        case .done: end()
        case .conflict(let same): router.push(.flow(.conflict(same, folder.location)))
        case .failed: break
        }
    }
}

private struct AccountHead: View {
    let account: API.RemoteAccount
    var body: some View {
        VStack(spacing: 28) {
            Avatar(profile: .init(account), size: 260)
            VStack(spacing: 10) {
                Text(verbatim: account.name).font(.tvPage).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                Text(verbatim: account.username).font(.tvFacts).foregroundStyle(.white.opacity(0.55))
            }
        }
    }
}

/// 登录云端账户. A device with records of its own is asked what becomes of them.
struct CloudSignIn: View {
    @State private var cloud: CloudAccount
    @Environment(\.endFlow) private var end
    init(account: API.RemoteAccount, location: API.LocalProfile) { _cloud = State(initialValue: CloudAccount(account, at: location)) }

    var body: some View {
        SettingsFrame(L("account.signIn"), .icon(.cloud)) { AccountHead(account: cloud.account) } rows: {
            if cloud.asks {
                SetSection(L("account.signInAsk")) { button("account.mergeHere", "merge"); button("account.addAsNew", "new") }
            } else {
                SetSection {
                    if cloud.account.hasPassword {
                        SetField(L("settings.account.password"), $cloud.password, isSecret: true).onSubmit { if !cloud.password.isEmpty { run("") } }.startsHere().accessibilityIdentifier("sync.password")
                    }
                    button("account.signInBtn", "").disabled(cloud.account.hasPassword && cloud.password.isEmpty)
                }
            }
            if let e = cloud.error { Text(verbatim: e).foregroundStyle(.bad).lineLimit(4).transition(.opacity).accessibilityIdentifier("sync.error") }
        }
    }

    private func button(_ key: String, _ mode: String) -> some View {
        Button { run(mode) } label: { HStack { RowText(L(key)); if cloud.busy == mode { ProgressView() } } }.accessibilityIdentifier(key)
    }
    private func run(_ mode: String) { Task { if await cloud.signIn(mode) { end() } } }
}

/// The folder has an account of this 用户名: merged, or this one under another.
struct CloudConflict: View {
    @State private var cloud: CloudAccount
    @State private var name = ""
    @Environment(AppModel.self) private var model
    @Environment(\.endFlow) private var end
    init(account: API.RemoteAccount, location: API.LocalProfile) { _cloud = State(initialValue: CloudAccount(account, at: location)) }

    var body: some View {
        SettingsFrame(L("account.cloudSection"), .icon(.cloud)) { AccountHead(account: cloud.account) } rows: {
            SetSection(L("account.cloudConflict", ["name": cloud.account.username])) { button("account.merge", "merge") }
            SetSection(L("account.saveAsNew")) {
                SetField(L("account.newUsername"), $name).accessibilityIdentifier("sync.username")
                button("account.saveAsNewConfirm", "new").disabled(AccountText.username(name).isEmpty)
            }
            if let e = cloud.error { Text(verbatim: e).foregroundStyle(.bad).lineLimit(4).transition(.opacity) }
        }
        .onAppear { if name.isEmpty { name = (model.profile?.username ?? "") + "_2" } }
    }

    private func button(_ key: String, _ mode: String) -> some View {
        Button { Task { if await cloud.enable(mode, username: name) { end() } } } label: { HStack { RowText(L(key)); if cloud.busy == mode { ProgressView() } } }.accessibilityIdentifier(key)
    }
}
