import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

struct DataSettings: View {
    @Environment(AppModel.self) private var model
    @State private var picks = false
    @State private var picked: URL?
    @State private var exported: Exported?
    @State private var asksExport = false

    private struct Exported: Identifiable { let url: URL; var id: URL { url } }

    var body: some View {
        @Bindable var model = model
        SettingsForm(.data) {
            Section(L("nav.history")) {
                SettingsAction(L("history.clearHistory"), icon: .trash, role: .destructive, value: "\(model.history.count)", confirm: L("prefs.clearHistoryAsk")) { try await model.saveHistory([]) }
                    .disabled(model.history.isEmpty)
                .setting("history.clearHistory")
                SettingsToggle(L("settings.search.historyLabel"), icon: .search, isOn: Binding { !model.settings.searchHistoryOff } set: { model.settings.searchHistoryOff = !$0 }).setting("settings.search.historyLabel")
            }
            Section(L("prefs.config")) {
                Button { asksExport = true } label: { RowLabel(L("prefs.export"), icon: .export) }.setting("prefs.export")
                    .confirmationDialog(L("prefs.export"), isPresented: $asksExport, titleVisibility: .visible) {
                        Button(L("prefs.exportWithout")) { share(secrets: false) }
                        Button(L("prefs.exportWith")) { share(secrets: true) }
                    }
                Button { picks = true } label: { RowLabel(L("prefs.import"), icon: .import) }.setting("prefs.import")
            }
            Section {
                SettingsAction(L("settings.reset.allLabel"), icon: .rotateCcw, role: .destructive, confirm: L("settings.reset.confirmAllTitle")) { try await reset() }
                    .setting("settings.reset.allLabel")
            }
        }
        .fileImporter(isPresented: $picks, allowedContentTypes: [.json]) { if case .success(let u) = $0 { picked = u } }
        .confirmationDialog(L("prefs.importAsk"), isPresented: Binding { picked != nil } set: { if !$0 { picked = nil } }, titleVisibility: .visible, presenting: picked) { u in
            Button(L("prefs.import"), role: .destructive) { Task { do { try await take(u); Toast.show(L("prefs.imported"), icon: .check) } catch { Toast.error(error.localizedDescription) } } }
        }
        .sheet(item: $exported) { ShareSheet(url: $0.url).presentationDetents([.medium, .large]) }
    }

    private func share(secrets: Bool) {
        Task { do { try await export(secrets: secrets) } catch { Toast.error(error.localizedDescription) } }
    }

    private func export(secrets: Bool) async throws {
        await model.saveNow()
        let file = URL.temporaryDirectory.appending(path: "myplayergo-config.json")
        try? FileManager.default.removeItem(at: file)
        try await Backend.shared.hostPick([file.path])
        guard try await !Backend.shared.exportConfig().isEmpty else { throw Backend.Failure(message: L("common.operationFailed")) }
        if !secrets { try Self.withoutSecrets(JSONSerialization.jsonObject(with: Data(contentsOf: file))).write(to: file) }
        exported = Exported(url: file)
    }

    /// No passwords, keys and tokens, also not inside an address. The playlists
    /// of 电视直播 go: their addresses often hold the login.
    static func withoutSecrets(_ config: Any) throws -> Data {
        let secret: Set<String> = ["password", "privateKey", "keyPassphrase", "syncPassword", "tmdbKey", "subTransKey", "assrtKey", "openSubKey", "danmakuServer", "scrapeTokens", "iptv"]
        /// What the lists of ids know the records by that were left out.
        var gone = Set<String>()

        /// A server or an account stays, and is signed in to again.
        func bare(_ v: Any) -> Any {
            if let s = v as? String { return SignedAddress.without(s) }
            if let l = v as? [Any] { return l.map(bare) }
            guard let d = v as? [String: Any] else { return v }
            var out = d.filter { !secret.contains($0.key) }.mapValues(bare)
            for k in ["host", "syncHost"] { if let h = out[k] as? String, let at = h.lastIndex(of: "@") { out[k] = String(h[h.index(after: at)...]) } }
            return out
        }

        /// Nil for what would hold a sign-in: without it, it wouldn't play.
        func clean(_ v: Any, inList: Bool = false) -> Any? {
            if let s = v as? String { return SignedAddress.isIn(s) ? nil : s }
            if let l = v as? [Any] { return l.compactMap { clean($0, inList: true) } }
            guard var d = v as? [String: Any] else { return v }
            if d["protocol"] != nil || d["syncEnabled"] != nil {
                let had = d.filter { !secret.contains($0.key) } as NSDictionary
                var out = bare(d) as? [String: Any] ?? [:]
                if d["protocol"] != nil, (d["password"] as? String)?.isEmpty == false || !had.isEqual(to: out) { out["needsLogin"] = true }
                return out
            }
            // A media server's film is signed in to anew each time it plays.
            if let p = d["path"] as? String, (d["remoteId"] as? String)?.isEmpty == false, p.contains(/(?i)\/(Videos|Audio)\/[^\/]+\/|\/library\/parts\/\d+\//), !SignedAddress.isIn(String(p.prefix { $0 != "?" })) { d["path"] = SignedAddress.without(p) }
            var out: [String: Any] = [:]
            for (k, v) in d where !secret.contains(k) {
                if let c = SignedAddress.isIn(k) ? nil : clean(v) { out[k] = c; continue }
                guard inList else { continue }
                for case let id as String in [d["mediaId"], d["path"]] { gone.formUnion([id, mediaID(id)]) }
                return nil
            }
            if out["proxyUrl"] == nil, d["proxyUrl"] != nil { out["proxyMode"] = nil }
            return out
        }

        var out = clean(config) as? [String: Any] ?? [:]
        for k in ["favoriteIds", "watched"] { if let ids = out[k] as? [String] { out[k] = ids.filter { !gone.contains($0) } } }
        return try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])
    }

    /// As the backend makes it of an address (store.MediaID).
    private static func mediaID(_ address: String) -> String {
        "media-" + Insecure.SHA1.hash(data: Data(address.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    private func take(_ url: URL) async throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let file = URL.temporaryDirectory.appending(path: "import.json")
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.copyItem(at: url, to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        await model.saveNow()
        // A file of the desktop app names folders of that computer.
        let folder = model.settings.downloadDir
        try await Backend.shared.hostPick([file.path])
        model.receive(try await Backend.shared.importConfig())
        model.settings.downloadDir = folder
        model.settings.blurayMenuEnabled = false
        model.settings.multiInstance = false
        model.settings.proxyMode = ""
        await model.saveNow()
    }

    private func reset() async throws {
        try await model.resetSettings()
        Toast.show(L("settings.reset.doneAll"), icon: .check)
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

struct AboutSettings: View {
    @State private var info: API.AppInfo?
    private let update = AppUpdate.shared

    private var repo: String { let r = info?.repoUrl ?? ""; return r.isEmpty ? "https://github.com/WhiteBr1ck/MyPlayerGO" : r }

    var body: some View {
        SettingsForm(.about) {
            Section {
                VStack(spacing: 12) {
                    Image("Brand").resizable().frame(width: 88, height: 88).clipShape(.rect(cornerRadius: 20)).accessibilityHidden(true)
                    VStack(spacing: 3) {
                        Text(verbatim: "MyPlayerGO").font(.pageTitle).foregroundStyle(.ink1)
                        Text(verbatim: L("settings.about.version", ["version": AppUpdate.version])).font(.subheadline).foregroundStyle(.ink3).textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section(L("settings.about.groupUpdate")) { updates }
            Section {
                Button { Guide.shared.isReopened = true } label: { RowLabel(L("onboarding.reopen"), icon: .sparkles) }.setting("onboarding.reopen").accessibilityIdentifier("about.guide")
            }
            Section {
                LinkRow(L("settings.about.repoLabel"), repo, icon: .code).setting("settings.about.repoLabel")
                LinkRow(L("settings.about.feedbackLabel"), repo + "/issues", icon: .messageSquare)
                if !License.all.isEmpty { SettingsLink(L("prefs.licenses"), icon: .bookText) { LicenseList() }.setting("prefs.licenses") }
            }
        }
        .task { info = try? await Backend.shared.appInfo() }
    }

    @ViewBuilder private var updates: some View {
        let looks = update.phase == .looking
        Button { Task { await update.check() } } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    RowLabel(L("settings.about.checkUpdateLabel"), icon: .rotateCw)
                    Spacer()
                    if looks { Spinner(size: 20).foregroundStyle(.ink3).blurFade() }
                    else if update.phase == .latest { Text(L("settings.about.upToDate")).foregroundStyle(.ink2).blurFade() }
                }
                if update.phase == .failed { ErrorLine(L("settings.about.unavailable")).blurFade() }
            }
            .contentShape(.rect)
        }
        .disabled(looks).setting("settings.about.checkUpdateLabel").accessibilityIdentifier("update.check")
        if let u = update.found {
            SettingsLink(L("settings.about.available", ["version": u.version]), icon: .newspaper) { ReleasePage(update: u) }.accessibilityIdentifier("update.notes")
            LinkRow(L("settings.about.goDownload"), u.pageUrl, icon: .cloudDownload).accessibilityIdentifier("update.page")
        }
        if let at = update.at {
            LabeledContent { Text(verbatim: at.formatted(.dateTime.year().month().day().hour().minute().locale(Language.shared.code.locale))).foregroundStyle(.ink2).monospacedDigit() } label: { RowLabel(L("update.last"), icon: .history) }
                .accessibilityIdentifier("update.last")
        }
    }
}

/// What is new in a version.
private struct ReleasePage: View {
    let update: API.HostUpdate
    var body: some View {
        let pieces = ReleaseNotes(update.notes, english: Language.shared.code == .english).pieces
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if pieces.isEmpty { Text(L("settings.about.noNotes")).foregroundStyle(.ink3) }
                ForEach(Array(pieces.enumerated()), id: \.offset) { n, p in
                    switch p {
                    case .heading(let t): Text(verbatim: t).font(.system(.title3, weight: .semibold)).foregroundStyle(.ink1).padding(.top, n > 0 ? 14 : 0).accessibilityAddTraits(.isHeader)
                    case .text(let t): Text(verbatim: t).foregroundStyle(.ink2)
                    case .point(let tag, let t):
                        VStack(alignment: .leading, spacing: 2) {
                            if !tag.isEmpty { Text(verbatim: tag).fontWeight(.medium).foregroundStyle(.ink1) }
                            Text(verbatim: t).font(tag.isEmpty ? .body : .subheadline).foregroundStyle(.ink2)
                        }
                    }
                }
            }
            .textSelection(.enabled)
            .padding(20).frame(maxWidth: 680, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(.canvas)
        .navigationTitle(L("settings.about.notesTitle", ["version": update.version])).navigationBarTitleDisplayMode(.inline)
    }
}

private struct LicenseList: View {
    var body: some View {
        List(License.all) { l in
            SettingsLink(l.name, value: l.license) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let u = l.url.flatMap(URL.init) { Link(u.absoluteString, destination: u).font(.footnote) }
                        Text(verbatim: l.text ?? "").font(.system(.footnote, design: .monospaced)).foregroundStyle(.ink2).textSelection(.enabled)
                    }
                    .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(.canvas).navigationTitle(l.name).navigationBarTitleDisplayMode(.inline)
            }
        }
        .kitForm()
        .navigationTitle(L("prefs.licenses")).navigationBarTitleDisplayMode(.inline)
    }
}
