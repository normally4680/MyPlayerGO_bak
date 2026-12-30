import SwiftUI

/// Trakt or Bangumi: signing in, and what it does once somebody has.
struct WatchAccountPage: View {
    let service: WatchAccount.Service
    @State private var token = ""
    @State private var opens = false
    private var account: WatchAccount { .of(service) }

    var body: some View {
        SettingsForm(service.page) {
            if account.isSignedIn { signedIn } else if service == .bangumi { byToken } else { byCode }
            if !account.trouble.isEmpty, account.code.isEmpty { Section { ErrorLine(account.trouble).accessibilityIdentifier("watch.trouble") } }
        }
        .task { await account.load() }
        .onDisappear { account.giveUp() }
        .onChange(of: account.isSignedIn) { _, on in if on { opens = false; token = ""; Haptics.success() } }
        .sheet(isPresented: $opens) { if let u = account.page { SafariPage(url: u).ignoresSafeArea() } }
    }

    @ViewBuilder private var signedIn: some View {
        Section {
            SettingsValue(L("servers.editor.sectionAccount"), icon: .userRound, account.user).accessibilityIdentifier("watch.user")
            Button { Task { do { try await account.sync() } catch { Toast.error(error.localizedDescription) } } } label: {
                HStack(spacing: 14) {
                    RowLabel(L("settings.account.syncNow"), icon: .sync)
                    Spacer(minLength: 8)
                    if account.isSyncing { Spinner(size: 20).foregroundStyle(.ink3).blurFade() } else { Text(verbatim: account.when).foregroundStyle(.ink2).monospacedDigit().contentTransition(.opacity).blurFade() }
                }
                .contentShape(.rect)
            }
            .disabled(account.isSyncing).accessibilityIdentifier("watch.sync")
            SettingsToggle(L("settings.account.trakt.servers"), icon: .server, isOn: Binding { account.tellsServers } set: { account.tellServers($0) }).accessibilityIdentifier("watch.servers")
        }
        Section { SettingsAction(L("settings.account.trakt.signOut"), icon: .logOut, role: .destructive) { try await account.signOut() }.accessibilityIdentifier("watch.signOut") }
    }

    @ViewBuilder private var byCode: some View {
        if account.code.isEmpty {
            Section { SettingsAction(L("settings.account.trakt.sheetTitle"), icon: .logIn) { try await account.start(); opens = account.page != nil }.setting("settings.account.trakt.sheetTitle").accessibilityIdentifier("watch.signIn") }
        } else {
            Section {
                VStack(spacing: 12) {
                    Text(verbatim: account.code).font(.system(size: 32, weight: .semibold, design: .monospaced)).tracking(4).foregroundStyle(.ink1).textSelection(.enabled)
                        .minimumScaleFactor(0.6).lineLimit(1).accessibilityIdentifier("watch.code")
                    HStack(spacing: 8) { Spinner(size: 16); Text(L("settings.account.trakt.waiting")).font(.subheadline) }.foregroundStyle(.ink3)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 14)
                Button { opens = true } label: { RowLabel(L("settings.account.trakt.openPage"), icon: .externalLink).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }.accessibilityIdentifier("watch.open")
                Button { UIPasteboard.general.string = account.code; Toast.show(L("settings.account.trakt.copied"), icon: .check) } label: { RowLabel(L("settings.account.trakt.copy"), icon: .copy).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
            }
        }
    }

    @ViewBuilder private var byToken: some View {
        Section {
            SettingsSecret(L("settings.account.bangumi.token"), text: $token).setting("settings.account.bangumi.signInTitle").accessibilityIdentifier("watch.token")
            LinkRow(L("settings.account.bangumi.getToken"), WatchAccount.tokenPage.absoluteString, icon: .keyRound)
        }
        Section { SettingsAction(L("settings.account.trakt.signIn"), icon: .logIn) { try await account.signIn(token: token) }.disabled(token.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("watch.signIn") }
    }
}

/// The two in the page of the account.
struct WatchAccountRows: View {
    var body: some View {
        ForEach(WatchAccount.Service.allCases, id: \.self) { s in
            let a = WatchAccount.of(s)
            NavigationLink(value: s.page) {
                HStack(spacing: 14) {
                    RowLabel(s.name, icon: s.page.icon)
                    Spacer(minLength: 8)
                    if a.isLost { Icon(.circleAlert, size: 20).foregroundStyle(.bad) } else { Text(verbatim: a.user).foregroundStyle(.ink2).lineLimit(1) }
                }
            }
            .accessibilityIdentifier("account.\(s.rawValue)")
            .task { await a.load() }
        }
    }
}
