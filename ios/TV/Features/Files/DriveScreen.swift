import SwiftUI

/// A cloud drive: the phone reads the code and says yes. One that is there
/// has a name, and is signed in to again.
struct DriveScreen: View {
    let draft: ServerDraft
    @State private var login: DriveLogin
    @State private var shows: Bool
    @FocusState private var focus: Field?
    @Environment(Router.self) private var router

    private enum Field { case code, save }

    init(draft: ServerDraft) {
        self.draft = draft
        _login = State(initialValue: DriveLogin(draft.kind, server: draft.isNew ? "" : draft.server.id))
        // What isn't signed in to has nothing else to be done.
        _shows = State(initialValue: draft.isNew || draft.server.needsLogin)
    }

    private var opens: Bool { ServerKind.drives.contains { $0.id == draft.kind.id } }

    var body: some View {
        @Bindable var draft = draft
        ZStack {
            // Signing in is all there is: it stands in the middle.
            if draft.isNew {
                VStack(spacing: 40) {
                    side
                    if opens { code.buttonBorderShape(.capsule) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 80) {
                    side
                    Form {
                        Group {
                            if !draft.isNew {
                                Section { FormField(L("servers.editor.name")) { TextField(draft.kind.name, text: $draft.server.name).accessibilityIdentifier("server.name") } }
                            }
                            Section {
                                if opens {
                                    code
                                }
                                if !draft.isNew {
                                    Button { save() } label: { FormAction(L("common.save"), icon: .check) }.focused($focus, equals: .save).accessibilityIdentifier("server.save")
                                }
                            }
                        }
                        .glassRows()
                    }
                    .roomForFocus()
                }
            }
        }
        .padding(.horizontal, Measure.side)
        .ignoresSafeArea(edges: [.horizontal, .bottom])
        .opened()
        .defaultFocus($focus, opens ? .code : .save, priority: .userInitiated)
        .task { if shows, opens { login.showCode() } }
        .onDisappear { login.stop() }
        .onChange(of: login.done) { _, s in
            guard let s else { return }
            if draft.isNew { router.replace(.place(.server(s.id))) } else { router.pop() }
        }
    }

    private var code: some View {
        Button { shows = true; login.showCode() } label: { FormAction(L(shows ? "sources.newCode" : "drives.signInAgain"), icon: .qrCode).fixedSize(horizontal: draft.isNew, vertical: false) }
            .focused($focus, equals: .code).accessibilityIdentifier("drive.code")
    }

    private var side: some View {
        VStack(spacing: 28) {
            ZStack {
                if shows, case .code(let text) = login.phase { ScanCode(text: text, label: login.says).transition(.opacity).accessibilityIdentifier("drive.qr") } else {
                    ZStack {
                        KindMark(kind: draft.kind, size: 150)
                        if shows, isBusy { ProgressView().offset(y: 130) }
                    }
                    .transition(.opacity)
                }
            }
            .frame(width: 400, height: 400)
            .motion(.fade, value: login.phase)
            Text(verbatim: shows ? login.says : draft.server.displayName).font(.tvRow).foregroundStyle(failed ? .bad : .white).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity).motion(.fade, value: login.phase).accessibilityIdentifier("drive.says")
        }
        .frame(width: draft.isNew ? 900 : 460).padding(.top, draft.isNew ? 0 : 90)
    }

    private var isBusy: Bool { switch login.phase { case .loading, .opening, .scanned: true; default: false } }
    private var failed: Bool { if shows, case .failed = login.phase { true } else { false } }

    private func save() {
        Task { do { _ = try await draft.save(); router.pop() } catch { Toast.error(error.localizedDescription) } }
    }
}
