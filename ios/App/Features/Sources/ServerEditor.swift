import SwiftUI
import UniformTypeIdentifiers

/// A server's address and sign-in: new, or one that exists.
struct ServerEditor: View {
    @State private var draft: ServerDraft
    let onSave: (API.MountServer) -> Void
    @State private var showsDetail = false
    @State private var showsAdvanced = false
    @State private var picksKey = false
    /// How many tests have ended.
    @State private var tests = 0
    @FocusState private var focus: Field?

    private enum Field { case host, port, path, user, password }
    private static let end = "test"

    init(server: API.MountServer, isNew: Bool, onSave: @escaping (API.MountServer) -> Void) {
        _draft = State(initialValue: ServerDraft(server, isNew: isNew))
        self.onSave = onSave
    }

    private var server: API.MountServer { get { draft.server } nonmutating set { draft.server = newValue } }
    private var kind: ServerKind { draft.kind }
    private var isNew: Bool { draft.isNew }

    var body: some View {
        ScrollViewReader { reader in form.task(id: tests) { await showResult(reader) } }
    }

    private var form: some View {
        Form {
            if server.protocol == "Plex" { PlexSignIn(draft: draft) }
            address
            if server.protocol != "Plex", server.protocol != "NFS" { account }
            Section { field("servers.editor.name", text: $draft.server.name, prompt: server.host.isEmpty ? kind.id : server.host, id: "name").autocorrectionDisabled(false) }
            advanced
            Section {
                if let result = draft.result { ResultRows(result: result, showsDetail: $showsDetail) { share in
                    server.path = share
                    test()
                } }
                Button(action: test) {
                    HStack {
                        Text(L(draft.isTesting ? "servers.editor.testing" : "servers.editor.testConnection"))
                        Spacer()
                        if draft.isTesting { Spinner(size: 18) }
                    }
                }
                .disabled(draft.isTesting || server.host.isEmpty)
                .accessibilityIdentifier("server.test")
                .id(Self.end)
            }
        }
        .kitForm()
        .toggleStyle(KitToggle())
        .navigationTitle(isNew ? kind.id : (server.name.isEmpty ? server.host : server.name))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(role: .confirm) { save() }
                    .disabled(server.host.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("server.save")
            }
        }
        .onAppear { if isNew, server.host.isEmpty, server.protocol != "Plex" { focus = .host } }
        .fileImporter(isPresented: $picksKey, allowedContentTypes: [.data, .text]) { r in
            guard case .success(let u) = r else { return }
            let access = u.startAccessingSecurityScopedResource()
            defer { if access { u.stopAccessingSecurityScopedResource() } }
            if let key = try? String(contentsOf: u, encoding: .utf8) { server.privateKey = key }
        }
    }

    // MARK: Sections

    private var address: some View {
        Section(L("servers.editor.sectionAddress")) {
            field("servers.editor.host", text: $draft.server.host, prompt: kind.id == "WebDAV" ? "dav.example.com" : "nas.local", id: "host", field: .host)
                .keyboardType(.URL)
                .onSubmit { Task { await draft.split() } }
            LabeledContent(L("servers.editor.port")) {
                TextField(String(kind.defaultPort(server.scheme)), text: ServerDraft.digits($draft.server.port))
                    .keyboardType(.digits).multilineTextAlignment(.trailing).focused($focus, equals: .port)
                    .accessibilityIdentifier("server.port")
            }
            field(kind.pathLabel, text: $draft.server.path, prompt: kind.pathPrompt.isEmpty ? L("common.optional") : kind.pathPrompt, id: "path", field: .path)
            if kind.usesHTTP { Toggle(L("sources.https"), isOn: draft.scheme("https", "http")) }
            if kind.id == "FTP" { Toggle(L("sources.ftps"), isOn: draft.scheme("ftps", "ftp")) }
        }
    }

    private var account: some View {
        Section(L("servers.editor.sectionAccount")) {
            field("servers.editor.username", text: $draft.server.username, prompt: kind.needsPassword ? "" : L("common.optional"), id: "user", field: .user)
            LabeledContent(L(kind.isMedia && !kind.needsPassword ? "servers.editor.passwordOrApiKey" : "servers.editor.password")) {
                SecureField(kind.needsPassword ? "" : L("common.optional"), text: $draft.server.password)
                    .textContentType(.oneTimeCode).multilineTextAlignment(.trailing).focused($focus, equals: .password)
                    .submitLabel(.go).onSubmit(test)
                    .accessibilityIdentifier("server.password")
            }
            if kind.id == "SFTP" {
                Button { picksKey = true } label: {
                    LabeledContent(L("servers.editor.privateKey")) {
                        Text(L(server.privateKey.isEmpty ? "sources.keyFile" : "servers.editor.keyPasted")).foregroundStyle(.ink3)
                    }
                    .foregroundStyle(.ink1)
                }
                if !server.privateKey.isEmpty {
                    LabeledContent(L("servers.editor.keyPassphrase")) { SecureField(L("common.optional"), text: $draft.server.keyPassphrase).multilineTextAlignment(.trailing) }
                    Button(L("servers.editor.clear"), role: .destructive) { withMotion(.layout) { server.privateKey = ""; server.keyPassphrase = "" } }
                }
            }
        }
    }

    @ViewBuilder private var advanced: some View {
        Section {
            DisclosureGroup(L("sources.advanced"), isExpanded: $showsAdvanced) {
                if kind.usesHTTP || kind.id == "FTP" { Toggle(L("servers.editor.skipTls"), isOn: $draft.server.skipTlsVerify) }
                if kind.usesHTTP { field("User-Agent", text: $draft.server.userAgent, prompt: L("common.default"), id: "agent", isKey: false) }
                if kind.id == "NFS" {
                    numberRow("UID", $draft.server.uid, "0")
                    numberRow("GID", $draft.server.gid, "0")
                    numberRow(L("servers.editor.mountPort"), $draft.server.mountPort, L("servers.editor.auto"))
                }
                if kind.id == "SFTP", !server.hostKey.isEmpty {
                    LabeledContent(L("servers.editor.hostKey")) {
                        Text(verbatim: server.hostKey).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                    }
                    Button(L("servers.editor.clear"), role: .destructive) { server.hostKey = "" }
                }
                field("servers.editor.remark", text: $draft.server.remark, prompt: L("common.optional"), id: "remark")
            }
            .tint(.primary)
        }
    }

    // MARK: Rows

    private func field(_ key: String, text: Binding<String>, prompt: String, id: String, field: Field? = nil, isKey: Bool = true) -> some View {
        LabeledContent(isKey ? L(key) : key) {
            TextField(prompt, text: text)
                .multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($focus, equals: field ?? .port)
                .accessibilityIdentifier("server.\(id)")
        }
    }

    private func numberRow(_ title: String, _ value: Binding<Int>, _ prompt: String) -> some View {
        LabeledContent(title) { TextField(prompt, text: ServerDraft.digits(value)).keyboardType(.digits).multilineTextAlignment(.trailing) }
    }

    // MARK: Doing

    private func test() {
        focus = nil
        Task { if await draft.test() != nil { showsDetail = false; tests += 1 } }
    }

    /// A test started from the keyboard ends below the fold of a low sheet:
    /// its result comes into sight once the keyboard has gone.
    private func showResult(_ reader: ScrollViewProxy) async {
        guard tests > 0 else { return }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        withMotion(.layout) { reader.scrollTo(Self.end) }
    }

    private func save() {
        focus = nil
        Task {
            do {
                let saved = try await draft.save()
                // An empty field: iOS would ask to save the password, over
                // the server that opens now.
                (draft.server.username, draft.server.password) = ("", "")
                try? await Task.sleep(for: .milliseconds(60))
                onSave(saved)
            } catch { Toast.error(error.localizedDescription) }
        }
    }
}

/// What a test found, with the shares to choose from.
private struct ResultRows: View {
    let result: API.TestResult
    @Binding var showsDetail: Bool
    let choose: (String) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Icon(result.ok ? .circleCheck : .circleAlert)
            Text(result.ok ? L("sources.connected", ["ms": result.latencyMs]) : result.message).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(result.ok ? .ok : .bad)
        .accessibilityIdentifier(result.ok ? "server.ok" : "server.failed")
        if !result.ok, !result.detail.isEmpty {
            DisclosureGroup(L("servers.editor.techDetail"), isExpanded: $showsDetail) {
                Text(verbatim: result.detail).font(.caption.monospaced()).foregroundStyle(.ink2).textSelection(.enabled)
            }
            .tint(.primary)
        }
        if !result.shares.isEmpty {
            Picker(L("servers.editor.chooseShare"), selection: Binding { "" } set: { choose($0) }) {
                Text(verbatim: "").tag("")
                ForEach(result.shares, id: \.self) { Text(verbatim: $0).tag($0) }
            }
        }
    }
}

/// Editing from the list of servers.
struct EditServerSheet: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            if let s = model.servers.first(where: { $0.id == id }) {
                Group { if s.driveKind != nil { DriveEditor(server: s) { dismiss() } } else { ServerEditor(server: s, isNew: false) { _ in dismiss() } } }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
            }
        }
    }
}
