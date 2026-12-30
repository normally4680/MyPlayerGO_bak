import SafariServices
import SwiftUI

/// Signing in with a Plex account, then choosing one of its servers.
struct PlexSignIn: View {
    @Bindable var draft: ServerDraft
    @State private var login = PlexLogin()

    private var server: API.MountServer { draft.server }
    private var phase: PlexLogin.Phase { login.phase }
    private var servers: [API.PlexServer] { login.servers }

    var body: some View {
        Section(L("servers.editor.sectionAccount")) {
            Button { login.signIn(draft) } label: {
                HStack {
                    Text(L(server.password.isEmpty ? "servers.editor.plexSignIn" : "servers.editor.plexSignInAgain"))
                    Spacer()
                    if phase == .waiting || phase == .finding { Spinner(size: 18) }
                }
            }
            if !server.username.isEmpty, phase != .waiting {
                Label(L("servers.editor.plexSignedIn", ["user": server.username]), icon: .circleCheck).foregroundStyle(.ink2)
            }
            if case .failed(let text) = phase { ErrorLine(text) }
            if phase == .done, servers.isEmpty { Text(L("servers.editor.plexNoServers")).foregroundStyle(.ink3) }
            LabeledContent(L("servers.editor.plexToken")) {
                SecureField("X-Plex-Token", text: $draft.server.password).multilineTextAlignment(.trailing)
            }
        }
        if !servers.isEmpty {
            Section(L("servers.editor.plexChooseServer")) {
                ForEach(servers, id: \.self) { s in
                    Button { login.pick(s, draft) } label: {
                        HStack {
                            Text(verbatim: s.name).foregroundStyle(.ink1)
                            Spacer()
                            Text(PlexLogin.note(s)).foregroundStyle(.ink3)
                            if server.password == s.token, server.host == s.host { Icon(.check, style: .line).foregroundStyle(.ink1) }
                        }
                    }
                    .disabled(!s.online)
                }
            }
        }
        EmptyView()
            .sheet(item: $login.page) { p in SafariPage(url: p.url).ignoresSafeArea() }
            .onDisappear { login.stop() }
    }
}

struct SafariPage: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_: SFSafariViewController, context: Context) {}
}
