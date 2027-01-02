import SwiftUI

/// Something done in a few steps over the page: an account, a server, a
/// playlist. It has a way of its own and goes when it is done.
enum Flow: Identifiable, Hashable {
    case signIn, enable, move, create, add, edit
    case password(PasswordPage.Mode)
    case addServer
    /// nil: a new one.
    case playlist(API.Source?)
    var id: Self { self }

    var cloud: CloudPurpose? { switch self { case .signIn: .signIn; case .enable: .enable; case .move: .move; default: nil } }
}

/// A step of a flow that no other page has.
enum FlowPage: Hashable {
    case account(API.RemoteAccount, API.LocalProfile)
    case conflict(API.RemoteAccount, API.LocalProfile)
    /// A new account that goes into the folder at once (在这里创建账户).
    case createAt(API.LocalProfile)
}

extension EnvironmentValues {
    /// Ends the whole flow, from whatever step.
    @Entry var endFlow: () -> Void = {}
}

/// Its pages open through a `Router` of its own, so that pages of the app (a
/// server's editor) can be steps of it: what they open lands here.
struct FlowView: View {
    let flow: Flow
    @State private var router = Router()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack(path: router.path(of: router.tab)) {
            first.toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Page.self) { page($0).toolbar(.hidden, for: .navigationBar) }
        }
        .environment(router)
        .environment(\.endFlow, { dismiss() })
        .background { AmbientBackground() }
        .onChange(of: router.top) { _, top in
            // The new server's page would open now: that is the end of adding one.
            if flow == .addServer, case .place(.server) = top { dismiss() }
        }
    }

    @ViewBuilder private var first: some View {
        switch flow {
        case .signIn, .enable, .move: CloudServers(purpose: flow.cloud!)
        case .create: AccountEditor(mode: .create)
        case .add: AccountEditor(mode: .add)
        case .edit: AccountEditor(mode: .edit)
        case .password(let m): PasswordPage(mode: m)
        case .addServer: AddServerScreen()
        case .playlist(let s): PlaylistEditor(source: s)
        }
    }

    @ViewBuilder private func page(_ p: Page) -> some View {
        switch p {
        case .place(.server(let id)): if let c = flow.cloud { CloudFolder(purpose: c, server: id, path: "/", isFirst: true) } else { Color.clear }
        case .place(.folder(let server, let path)): if let c = flow.cloud { CloudFolder(purpose: c, server: server, path: path, isFirst: false) }
        case .flow(.account(let r, let at)): CloudSignIn(account: r, location: at)
        case .flow(.conflict(let r, let at)): CloudConflict(account: r, location: at)
        case .flow(.createAt(let at)): AccountEditor(mode: .create, cloudAt: at)
        default: Screens.page(p)
        }
    }
}
