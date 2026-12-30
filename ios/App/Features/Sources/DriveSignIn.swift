import Photos
import SwiftUI
import WebKit

/// Signing in to a cloud drive: on its own page for phones, or by a code that
/// the drive's app reads from another screen.
struct DriveSignIn: View {
    let onDone: (API.MountServer) -> Void
    let onGiven: () -> Void
    @State private var login: DriveLogin
    @State private var way: Way
    @State private var tries = 0
    @State private var page: API.Page?
    @State private var opensPage = false
    /// Whether another way than the page is offered.
    private let offersCode: Bool

    private enum Way: String { case page, code }

    init(kind: ServerKind, server: String = "", television: String = "", onGiven: @escaping () -> Void = {}, onDone: @escaping (API.MountServer) -> Void) {
        (self.onDone, self.onGiven) = (onDone, onGiven)
        _login = State(initialValue: DriveLogin(kind, server: server, television: television))
        offersCode = kind.hasCode && television.isEmpty
        // A phone can't read a code from its own screen.
        _way = State(initialValue: !kind.hasPage || offersCode && UIDevice.current.userInterfaceIdiom == .pad ? .code : .page)
    }

    var body: some View {
        ZStack {
            Color.canvas.ignoresSafeArea()
            if showsPage {
                if let page {
                    // A page of its own look, on paper: it knows no dark.
                    DrivePage(page: page) { login.use(ticket: $0) }
                        .background(.white).clipShape(.rect(cornerRadius: 26, style: .continuous))
                        .frame(maxWidth: 460, maxHeight: page.ends.isEmpty ? 500 : 760).padding(.horizontal, Space.l).padding(.vertical, Space.m)
                        .frame(maxHeight: .infinity, alignment: .top).transition(.opacity)
                } else { Spinner(size: 26) }
            } else { code.transition(.opacity) }
        }
        .motion(.fade, value: showsPage)
        .motion(.fade, value: page)
        .safeAreaBar(edge: .top, spacing: 0) {
            if offersCode, login.kind.hasPage {
                Picker(login.kind.name, selection: $way) {
                    Text(L("drives.byPhone")).tag(Way.page)
                    Text(L("drives.howQr")).tag(Way.code)
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 420).padding(.horizontal, Space.l).padding(.vertical, 10)
                .accessibilityIdentifier("drive.way")
            }
        }
        .navigationTitle(login.kind.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: tries) { if login.kind.hasPage { page = nil; page = await login.page() } }
        .onChange(of: way, initial: true) { _, w in if w == .code { login.showCode() } else { login.reset() } }
        .onDisappear { login.stop() }
        .onChange(of: login.done) { _, s in if let s { onDone(s) } }
        .onChange(of: login.isGiven) { _, on in if on { onGiven() } }
    }

    /// Until it has signed somebody in, or was refused.
    private var showsPage: Bool { way == .page && login.phase == .loading }

    private var code: some View {
        VStack(spacing: 24) {
            ZStack {
                if case .code(let text) = login.phase { ScanCode(text: text, label: login.says).transition(.opacity).accessibilityIdentifier("drive.qr") } else {
                    VStack(spacing: 26) {
                        if let m = login.kind.mark { Image(m).resizable().scaledToFit().frame(width: 84, height: 84).accessibilityHidden(true) }
                        if isBusy { Spinner(size: 24) }
                    }
                    .transition(.opacity)
                }
            }
            .frame(width: 248, height: 248)
            Text(verbatim: login.says).font(.callout.weight(.medium)).foregroundStyle(failed ? .bad : .ink1).multilineTextAlignment(.center)
                .contentTransition(.opacity).accessibilityIdentifier("drive.says")
            if failed { SoftButton(L("common.retry"), icon: .rotateCw) { if way == .code { login.showCode() } else { login.reset(); tries += 1 } }.transition(.opacity) }
            else if login.kind.codeIsPage { SoftButton(L("drives.openPage"), icon: .externalLink) { opensPage = true }.disabled(address == nil).accessibilityIdentifier("drive.open") }
            // Its app reads a code out of the photos, too: there may be no other screen.
            else if case .code = login.phase, UIDevice.current.userInterfaceIdiom == .phone { SoftButton(L("drives.saveCode"), icon: .download) { save() }.accessibilityIdentifier("drive.save") }
        }
        .padding(Space.xl)
        .motion(.fade, value: login.phase)
        .sheet(isPresented: $opensPage) { if let address { SafariPage(url: address).ignoresSafeArea() } }
        .onChange(of: login.phase) { _, p in if case .code = p {} else { opensPage = false } }
    }

    private var address: URL? { if case .code(let text) = login.phase { URL(string: text) } else { nil } }

    private func save() {
        Task {
            guard let text = await login.freshCode(), let png = ScanCode.picture(text)?.pngData() else { return }
            do {
                try await PHPhotoLibrary.shared().performChanges { @Sendable in PHAssetCreationRequest.forAsset().addResource(with: .photo, data: png, options: nil) }
                Toast.show(L("drives.codeSaved"), icon: .check)
            } catch { Toast.error(L(PHPhotoLibrary.authorizationStatus(for: .addOnly) == .denied ? "pl.shotDenied" : "player.shotFailed")) }
        }
    }

    private var isBusy: Bool { switch login.phase { case .loading, .opening, .scanned: true; default: false } }
    private var failed: Bool { if case .failed = login.phase { true } else { false } }
}

/// The drive's own page. It keeps nothing here and can call nothing of the app.
/// Once somebody has signed in it posts a ticket of 32 letters, or goes to an
/// address that is the ticket.
private struct DrivePage: UIViewRepresentable {
    let page: API.Page
    let onTicket: (String) -> Void

    func makeUIView(context: Context) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        c.userContentController.add(context.coordinator, name: "ticket")
        c.userContentController.addUserScript(WKUserScript(source: """
        addEventListener('message', (e) => { if (e.source === window && typeof e.data === 'string' && /^[\\x21-\\x7e]{20,200}$/.test(e.data)) webkit.messageHandlers.ticket.postMessage(e.data); });
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        // Its fields go to the edges.
        if page.ends.isEmpty { c.userContentController.addUserScript(WKUserScript(source: """
        const css = document.createElement('style'); css.textContent = 'body{box-sizing:border-box!important;padding:14px 18px 20px!important}'; document.head.append(css);
        """, injectionTime: .atDocumentEnd, forMainFrameOnly: true)) }
        let v = WKWebView(frame: .zero, configuration: c)
        v.overrideUserInterfaceStyle = .light
        v.navigationDelegate = context.coordinator
        v.scrollView.alwaysBounceVertical = false
        if let url = URL(string: page.url) { v.load(URLRequest(url: url)) }
        return v
    }

    func updateUIView(_ v: WKWebView, context: Context) {}
    static func dismantleUIView(_ v: WKWebView, coordinator: Coordinator) {
        v.configuration.userContentController.removeScriptMessageHandler(forName: "ticket")
        v.stopLoading()
    }
    func makeCoordinator() -> Coordinator { Coordinator(page: page, onTicket: onTicket) }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let host: String, ends: String, onTicket: (String) -> Void
        private var isDone = false
        init(page: API.Page, onTicket: @escaping (String) -> Void) { (host, ends, self.onTicket) = (URL(string: page.url)?.host() ?? "", page.ends, onTicket) }

        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            // Only from the drive's own page.
            guard ends.isEmpty, !isDone, m.frameInfo.isMainFrame, m.frameInfo.securityOrigin.host == host, let t = m.body as? String else { return }
            isDone = true
            onTicket(t)
        }

        /// Its terms and the like open in the browser.
        func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let u = a.request.url else { return .cancel }
            if !ends.isEmpty {
                guard u.absoluteString.hasPrefix(ends) else {
                    // It may want to open its own app instead.
                    return ["http", "https", "about"].contains(u.scheme) ? .allow : .cancel
                }
                if !isDone { isDone = true; onTicket(u.absoluteString) }
                return .cancel
            }
            guard a.navigationType == .linkActivated, u.scheme?.hasPrefix("http") == true else { return .allow }
            await UIApplication.shared.open(u)
            return .cancel
        }
    }
}

/// A drive that is there: its name, and signing in to it again.
struct DriveEditor: View {
    @State private var draft: ServerDraft
    @State private var signsIn: Bool
    let onDone: () -> Void

    init(server: API.MountServer, onDone: @escaping () -> Void) {
        _draft = State(initialValue: ServerDraft(server, isNew: false))
        self.onDone = onDone
        _signsIn = State(initialValue: false)
    }

    private var opens: Bool { ServerKind.drives.contains { $0.id == draft.kind.id } }

    var body: some View {
        Form {
            Section {
                LabeledContent(L("servers.editor.name")) { TextField(draft.kind.name, text: $draft.server.name).multilineTextAlignment(.trailing).accessibilityIdentifier("server.name") }
            }
            Section {
                if opens {
                    Button { signsIn = true } label: {
                        HStack { Text(L("drives.signInAgain")).foregroundStyle(.ink1); Spacer(); Icon(.chevronRight, style: .line, size: 14).foregroundStyle(.ink4) }.contentShape(.rect)
                    }
                    .accessibilityIdentifier("drive.signIn")
                }
                if draft.server.isBad { Text(verbatim: draft.server.lastError.isEmpty ? draft.server.state : draft.server.lastError).foregroundStyle(.bad) }
            }
        }
        .kitForm()
        .navigationTitle(draft.server.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(role: .confirm) { Task { do { _ = try await draft.save(); onDone() } catch { Toast.error(error.localizedDescription) } } }.accessibilityIdentifier("server.save")
            }
        }
        .navigationDestination(isPresented: $signsIn) { DriveSignIn(kind: draft.kind, server: draft.server.id) { _ in onDone() } }
        .onAppear { if draft.server.needsLogin, opens { signsIn = true } }
    }
}

/// A television has shown a code: whether this phone signs in there.
struct TelevisionSheet: View {
    let code: String
    @State private var tv: API.Television?
    @State private var trouble: String?
    @State private var agrees = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let tv, agrees { TelevisionPage(kind: .drive(tv.kind), code: code, name: tv.name) { dismiss() } } else {
                    VStack(spacing: 24) {
                        if let tv {
                            let kind = ServerKind.drive(tv.kind)
                            if let m = kind.mark { Image(m).resizable().scaledToFit().frame(width: 84, height: 84).accessibilityHidden(true) }
                            Text(verbatim: L("drives.forTV", ["name": tv.name])).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                            PrimaryButton(L("drives.signIn")) { withMotion(.fade) { agrees = true } }.accessibilityIdentifier("tv.agree")
                        } else if let trouble { EmptyState(.circleAlert, trouble) } else { Spinner(size: 26) }
                    }
                    .padding(Space.xl).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.canvas)
                    .navigationTitle(tv.map { ServerKind.drive($0.kind).name } ?? "").navigationBarTitleDisplayMode(.inline)
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
        }
        .task { do { tv = try await Backend.shared.hostDriveCode(code) } catch { trouble = error.localizedDescription } }
    }
}

private struct TelevisionPage: View {
    let kind: ServerKind
    let code: String
    let name: String
    let onDone: () -> Void
    var body: some View {
        DriveSignIn(kind: kind, television: code, onGiven: { Toast.show(L("drives.tvDone", ["name": name]), icon: .check); onDone() }) { _ in }
    }
}
