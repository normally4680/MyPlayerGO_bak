import SwiftUI

/// Trakt or Bangumi on the television: the phone confirms Trakt's code, or
/// makes the token for Bangumi.
struct WatchAccountScreen: View {
    let service: WatchAccount.Service
    @State private var token = ""
    private var account: WatchAccount { .of(service) }

    var body: some View {
        SettingsFrame(service.name, .icon(service.page.icon)) { side } rows: {
            if account.isSignedIn { signedIn } else if service == .bangumi { byToken } else { byCode }
            if !account.trouble.isEmpty, account.code.isEmpty { Text(verbatim: account.trouble).font(.tvDetail).foregroundStyle(.bad).padding(.leading, 28).transition(.opacity).accessibilityIdentifier("watch.trouble") }
        }
        .whenOpen { await account.load() }
        .onDisappear { account.giveUp() }
    }

    @ViewBuilder private var side: some View {
        ZStack {
            if account.isSignedIn { SidePicture(picture: .icon(service.page.icon)).transition(.opacity) } else if service == .bangumi { PhoneCode(address: WatchAccount.tokenPage.absoluteString).transition(.opacity) } else if let page = account.page, !account.code.isEmpty {
                VStack(spacing: 34) {
                    PhoneCode(address: page.absoluteString)
                    Text(verbatim: account.code).font(.system(size: 58, weight: .semibold, design: .monospaced)).tracking(8).foregroundStyle(.white).accessibilityIdentifier("watch.code")
                }
                .transition(.opacity)
            } else { SidePicture(picture: .icon(service.page.icon)).transition(.opacity) }
        }
    }

    @ViewBuilder private var signedIn: some View {
        SetSection {
            Button { Task { do { try await account.sync() } catch { Toast.error(error.localizedDescription) } } } label: {
                HStack(spacing: 28) {
                    RowText(L("settings.account.syncNow"), account.isSyncing ? "" : account.when)
                    if account.isSyncing { ProgressView().transition(.opacity) }
                }
            }
            .startsHere().accessibilityIdentifier("watch.sync")
            SetToggle(L("settings.account.trakt.servers"), isOn: Binding { account.tellsServers } set: { account.tellServers($0) }).accessibilityIdentifier("watch.servers")
        }
        SetSection(account.user) { SetAction(L("settings.account.trakt.signOut"), isDestructive: true) { try await account.signOut() }.accessibilityIdentifier("watch.signOut") }
    }

    private var byCode: some View {
        SetSection {
            SetAction(L(account.code.isEmpty ? "settings.account.trakt.sheetTitle" : "sources.newCode")) { try await account.start() }.startsHere().accessibilityIdentifier("watch.signIn")
        }
    }

    private var byToken: some View {
        SetSection {
            SetField(L("settings.account.bangumi.token"), $token, isSecret: true).startsHere().accessibilityIdentifier("watch.token")
            SetAction(L("settings.account.trakt.signIn")) { try await account.signIn(token: token) }.disabled(token.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("watch.signIn")
        }
    }
}

/// The two in the page of the account.
struct WatchAccountRows: View {
    @Environment(Router.self) private var router
    var body: some View {
        ForEach(WatchAccount.Service.allCases, id: \.self) { s in
            let a = WatchAccount.of(s)
            SetLink(s.name, a.isLost ? L("sources.needsLogin") : a.user) { router.push(.settings(s.page)) }.accessibilityIdentifier("account.\(s.rawValue)").whenOpen { await a.load() }
        }
    }
}
