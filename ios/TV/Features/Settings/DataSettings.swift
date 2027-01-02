import SwiftUI

struct DataSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        SettingsFrame(SettingsPage.data.title, .icon(.history)) {
            SetSection(L("nav.history")) {
                SetAction(L("history.clearHistory"), value: "\(model.history.count)", isDestructive: true, confirm: L("prefs.clearHistoryAsk")) { try await model.saveHistory([]) }
                    .disabled(model.history.isEmpty).accessibilityIdentifier("data.clear")
                SetToggle(L("settings.search.historyLabel"), isOn: Binding { !model.settings.searchHistoryOff } set: { model.settings.searchHistoryOff = !$0 })
            }
            SetSection {
                SetAction(L("settings.reset.allLabel"), isDestructive: true, confirm: L("settings.reset.confirmAllTitle")) {
                    try await model.resetSettings()
                    Toast.show(L("settings.reset.doneAll"), icon: .check)
                }
                .accessibilityIdentifier("data.reset")
            }
        }
    }
}

struct AboutSettings: View {
    @Environment(Router.self) private var router
    @State private var info: API.AppInfo?

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    private var repo: String { let r = info?.repoUrl ?? ""; return r.isEmpty ? "https://github.com/WhiteBr1ck/MyPlayerGO" : r }
    @FocusState private var row: String?
    @State private var code: String?

    var body: some View {
        SettingsFrame(SettingsPage.about.title, .icon(.info)) {
            ZStack {
                if row == "repo" { PhoneCode(address: repo).transition(.opacity) } else if row == "issues" { PhoneCode(address: repo + "/issues").transition(.opacity) } else {
                    VStack(spacing: 26) {
                        Image("Brand").resizable().frame(width: 220, height: 220).clipShape(.rect(cornerRadius: 50, style: .continuous)).accessibilityHidden(true)
                        VStack(spacing: 8) {
                            Text(verbatim: "MyPlayerGO").font(.tvPage).foregroundStyle(.white)
                            Text(verbatim: L("settings.about.version", ["version": version])).font(.tvFacts).foregroundStyle(.white.opacity(0.6)).accessibilityIdentifier("about.version")
                        }
                    }
                    .transition(.opacity)
                }
            }
            .motion(.fade, value: row)
        } rows: {
            SetSection { SetLink(L("onboarding.reopen")) { Guide.shared.isReopened = true }.focused($row, equals: "guide").accessibilityIdentifier("about.guide") }
            // For the phone's camera: beside the row, and large.
            SetSection {
                line("repo", L("settings.about.repoLabel"), repo)
                line("issues", L("settings.about.feedbackLabel"), repo + "/issues")
            }
            if !License.all.isEmpty { SetSection { SetLink(L("prefs.licenses")) { router.push(.setting(.licenses)) }.focused($row, equals: "licenses").accessibilityIdentifier("about.licenses") } }
        }
        .task { info = try? await Backend.shared.appInfo() }
        .fullScreenCover(isPresented: Binding { code != nil } set: { if !$0 { code = nil } }) {
            PhoneCode(address: code ?? repo, size: 600).frame(maxWidth: .infinity, maxHeight: .infinity).background { Color.canvas.ignoresSafeArea() }.focusable()
        }
    }

    private func line(_ id: String, _ title: String, _ address: String) -> some View {
        SetLink(title) { code = address }.focused($row, equals: id).accessibilityIdentifier("about.\(id)")
    }
}

struct LicenseList: View {
    @Environment(Router.self) private var router
    var body: some View {
        SettingsFrame(L("prefs.licenses"), .icon(.bookText)) {
            ForEach(License.all) { l in SetLink(l.name, l.license ?? "") { router.push(.setting(.license(l.name))) } }
        }
    }
}

/// A long text: the focus goes through it part by part.
struct LicensePage: View {
    let name: String
    private struct Part: Identifiable { let id: Int; let text: String }
    private let license: License?
    private let parts: [Part]

    init(name: String) {
        self.name = name
        license = License.all.first { $0.name == name }
        let lines = (license?.text ?? "").components(separatedBy: "\n")
        parts = stride(from: 0, to: lines.count, by: 12).map { Part(id: $0, text: lines[$0..<min(lines.count, $0 + 12)].joined(separator: "\n")) }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 100) {
            VStack(alignment: .leading, spacing: 16) {
                Text(verbatim: name).font(.tvPage).foregroundStyle(.white).lineLimit(3).minimumScaleFactor(0.6)
                if let l = license?.license { Text(verbatim: l).font(.tvFacts).foregroundStyle(.white.opacity(0.6)) }
                Spacer()
                if let u = license?.url { PhoneCode(address: u, size: 240).frame(maxWidth: .infinity) }
                Spacer()
            }
            .frame(width: 560).padding(.top, 40)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) { ForEach(parts) { LicensePart(text: $0.text) } }.padding(.vertical, 40)
            }
            .scrollIndicators(.hidden).focusSection()
        }
        .padding(.horizontal, Measure.side).opened()
    }
}

private struct LicensePart: View {
    let text: String
    @FocusState private var isOn: Bool
    var body: some View {
        Text(verbatim: text).font(.system(size: 23, design: .monospaced)).foregroundStyle(.white.opacity(isOn ? 0.95 : 0.55)).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4).focusable().focused($isOn).motion(.quick, value: isOn)
    }
}
