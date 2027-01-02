import SwiftUI

/// The account in the list of the settings.
struct AccountLine: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let p = model.account {
            HStack(spacing: 26) {
                Avatar(profile: p, size: 76)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: p.shownName).lineLimit(1)
                    let failed = p.isCloud && !Accounts.shared.error(of: p).isEmpty
                    Text(verbatim: failed ? L("account.syncFailed") : p.isCloud ? p.syncedAt.map { L("account.lastSyncedAt", ["time": $0]) } ?? L("account.kindCloud") : L("account.kindLocal"))
                        .font(.tvDetail).monospacedDigit().foregroundStyle(failed ? AnyShapeStyle(.bad) : AnyShapeStyle(.secondary)).lineLimit(1)
                }
            }
            .padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
        } else { RowText(L("account.accountAndSync"), icon: .userRound) }
    }
}

/// 设置, 账号: who it is, the folder it syncs through, everybody on this device.
struct AccountScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(PlayerSession.self) private var session
    @AppStorage(WhoScreen.asks) private var asksWho = true
    @State private var flow: Flow?
    @State private var removing: API.LocalProfile?
    @State private var stops = false
    @FocusState private var focus: Row?
    /// What one can do changes with the account: the focus goes to what took the place.
    private enum Row { case first, sync, enable }
    private let accounts = Accounts.shared

    var body: some View {
        SettingsFrame(L("account.accountAndSync"), .icon(.userRound)) { side } rows: {
            if let me = model.account {
                SetSection { SetLink(L("account.editTitle")) { flow = .edit }.focused($focus, equals: .first).accessibilityIdentifier("account.edit") }
                cloud(me)
                SetSection { WatchAccountRows() }
                everybody
            } else {
                SetSection {
                    Button(L("account.signIn")) { flow = .signIn }.setting("account.signIn").accessibilityIdentifier("account.signIn")
                    Button(L("settings.account.create")) { flow = .create }.accessibilityIdentifier("account.create")
                }
                SetSection { WatchAccountRows() }
            }
        }
        .onAppear { if landed == nil { landed = mark } }
        .whenOpen { await model.refresh() }
        .onChange(of: "\(model.account?.id ?? "") \(model.account?.isCloud == true)") { land() }
        // A keyboard that goes away over it may give the focus to what lies here.
        .disabled(flow != nil)
        .fullScreenCover(item: $flow, onDismiss: land) { FlowView(flow: $0).tvLook(model) }
        .alert(L("settings.account.removeTitle", ["name": removing?.shownName ?? ""]), isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, presenting: removing) { p in
            Button(L("settings.account.removeConfirm"), role: .destructive) { remove(p, withCloud: false) }
            if p.isCloud, !p.syncId.isEmpty { Button(L("account.removeAlsoCloud"), role: .destructive) { remove(p, withCloud: true) } }
            Button(L("common.cancel"), role: .cancel) {}
        } message: { _ in Text(L("settings.account.removeDesc")) }
        .alert(L("account.cloudStopTitle"), isPresented: $stops) {
            Button(L("account.cloudStop"), role: .destructive) {
                Task { do { let s = try await Backend.shared.accountCloudDisable(model.activeProfileId); withMotion(.layout) { model.receive(s) } } catch { Toast.error(error.localizedDescription) } }
            }
            Button(L("common.cancel"), role: .cancel) {}
        }
    }

    /// The state the page was in when the focus was given last.
    @State private var landed: String?
    private var mark: String { model.account.map { "\($0.id) \($0.isCloud)" } ?? "" }

    /// Not while a flow still covers the page, and only when something changed.
    private func land() {
        guard flow == nil, let now = model.account else { landed = mark; return }
        guard landed != mark else { return }
        let had = landed ?? "", wasHere = had.hasPrefix(now.id + " ")
        landed = mark
        let row: Row = wasHere || had.isEmpty ? (now.isCloud ? .sync : .enable) : .first
        Task { try? await Task.sleep(for: .milliseconds(250)); focus = row }
    }

    @ViewBuilder private var side: some View {
        if let me = model.account {
            VStack(spacing: 28) {
                Avatar(profile: me, size: 260)
                VStack(spacing: 10) {
                    Text(verbatim: me.shownName).font(.tvPage).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6).accessibilityIdentifier("account.name")
                    if !me.signature.isEmpty { Text(verbatim: me.signature).font(.tvFacts).foregroundStyle(.white.opacity(0.6)).lineLimit(2).multilineTextAlignment(.center) }
                    Text(L(me.isCloud ? "account.kindCloud" : "account.kindLocal")).font(.tvDetail).foregroundStyle(.white.opacity(0.45))
                }
            }
            .id(me.id).transition(.opacity)
        } else { PhoneSetup(size: 360) }
    }

    @ViewBuilder private func cloud(_ me: API.LocalProfile) -> some View {
        SetSection(L("account.cloudSection")) {
            if me.isCloud {
                Button { Task { try? await accounts.syncNow() } } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 28) {
                            RowText(L("settings.account.syncNow"), accounts.isSyncing ? "" : me.syncedAt ?? L("account.neverSynced"))
                            if accounts.isSyncing { ProgressView().transition(.opacity) }
                        }
                        if !accounts.error(of: me).isEmpty { Text(verbatim: accounts.error(of: me)).font(.tvDetail).foregroundStyle(.bad).lineLimit(3).transition(.opacity) }
                    }
                }
                .focused($focus, equals: .sync).setting("settings.account.syncNow").accessibilityIdentifier("account.sync")
                SetToggle(L("settings.account.autoSync"), isOn: Binding { !me.autoSyncOff } set: { on in Task { do { try await accounts.update { $0.autoSyncOff = !on } } catch { Toast.error(error.localizedDescription) } } })
                Button { flow = .password(!me.loginRemote ? .set : me.loginSync ? .change : .enter) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("settings.account.password"))
                        let needs = me.loginRemote && !me.loginSync
                        Text(L(!me.loginRemote ? "tv.password.none" : needs ? "settings.account.passwordNeed" : "tv.password.set")).font(.tvDetail).foregroundStyle(needs ? AnyShapeStyle(.warn) : AnyShapeStyle(.secondary))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .setting("settings.account.password").accessibilityIdentifier("account.password")
                SetLink(L("account.location"), AccountText.location(me, model.servers)) { flow = .move }.setting("account.cloudSection").accessibilityIdentifier("account.location")
                SetLink(L("account.cloudStop")) { stops = true }.accessibilityIdentifier("account.stop")
            } else {
                SetLink(L("account.cloudEnable")) { flow = .enable }.focused($focus, equals: .enable).setting("account.cloudSection").accessibilityIdentifier("account.enable")
            }
        }
    }

    private var everybody: some View {
        SetSection(L("settings.account.accounts")) {
            ForEach(model.profiles) { p in
                let on = p.id == model.activeProfileId
                Menu {
                    if !on { Button { session.close(); Task { await accounts.use(p.id) } } label: { Label(L("account.switchHint"), icon: .check) } }
                    if model.profiles.count > 1 { Button(role: .destructive) { removing = p } label: { Label(L("settings.account.remove"), icon: .trash) } }
                    if on, model.profiles.count == 1 { Button { flow = .edit } label: { Label(L("account.editTitle"), icon: .pencil) } }
                } label: {
                    HStack(spacing: 24) {
                        Avatar(profile: p, size: 56)
                        RowText(p.shownName, L(p.isCloud ? "account.kindCloud" : "account.kindLocal"))
                        if accounts.switchingTo == p.id { ProgressView() } else if on { Icon(.check, size: 32) }
                    }
                }
                .accessibilityLabel(p.shownName).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("account.row.\(p.shownName)")
            }
            SetLink(L("settings.account.add")) { flow = .add }.accessibilityIdentifier("account.add")
            SetLink(L("account.addFromCloud")) { flow = .signIn }.accessibilityIdentifier("account.addFromCloud")
            if model.profiles.count > 1 { SetToggle(L("tv.askAtStart"), isOn: $asksWho).accessibilityIdentifier("account.asks") }
        }
    }

    private func remove(_ p: API.LocalProfile, withCloud: Bool) {
        if p.id == model.activeProfileId { session.close() }
        Task { do { try await accounts.remove(p.id, withCloud: withCloud) } catch { Toast.error(error.localizedDescription); await model.refresh() } }
    }
}

/// 谁在观看: everybody on this device, side by side.
struct WhoScreen: View {
    static let asks = "asksWho"
    @Environment(AppModel.self) private var model
    @Environment(PlayerSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: String?
    private let accounts = Accounts.shared

    /// At the start, when there is a choice and one wants to be asked.
    static func isWanted(_ model: AppModel) -> Bool { model.settings.accountEnabled && model.profiles.count > 1 && UserDefaults.standard.object(forKey: asks) as? Bool ?? true }

    var body: some View {
        VStack(spacing: 80) {
            Text(L("tv.whoWatches")).font(.tvTitle).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 60) { ForEach(model.profiles) { person($0) } }
                    .padding(.horizontal, Measure.side).padding(.vertical, 40)
                    .frame(minWidth: 1920)
            }
            .scrollIndicators(.hidden).scrollClipDisabled()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { AmbientBackground() }
        .ignoresSafeArea()
        .defaultFocus($focus, model.activeProfileId, priority: .userInitiated)
    }

    private func person(_ p: API.LocalProfile) -> some View {
        Button { choose(p) } label: {
            Avatar(profile: p, size: 250)
                .overlay { if accounts.switchingTo == p.id { ZStack { Circle().fill(.black.opacity(0.5)); ProgressView().controlSize(.large) }.transition(.opacity) } }
                .hoverEffect(.highlight)
            Text(verbatim: p.shownName).font(.tvRow).lineLimit(1).foregroundStyle(focus == p.id ? .white : .white.opacity(0.65))
        }
        .buttonStyle(.borderless).buttonBorderShape(.circle)
        .frame(width: 300)
        .focused($focus, equals: p.id)
        .accessibilityIdentifier("who.\(p.shownName)")
    }

    private func choose(_ p: API.LocalProfile) {
        guard accounts.switchingTo == nil else { return }
        guard p.id != model.activeProfileId else { dismiss(); return }
        session.close()
        Task { await accounts.use(p.id); if model.activeProfileId == p.id { dismiss() } }
    }
}
