import SwiftUI

struct SettingsView: View {
    /// False when it is the app's only page.
    var isSheet = true
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.settingsPath) {
            List {
                if query.isEmpty { pages } else { results }
            }
            .kitForm()
            .listSectionSpacing(.compact)
            .navigationTitle(L("common.settings"))
            .navigationBarTitleDisplayMode(isSheet ? .inline : .large)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L("settings.find.placeholder"))
            .toolbar { if isSheet { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } } }
            .navigationDestination(for: SettingsPage.self) { $0.page }
        }
        .scrollEdgeEffectStyle(.soft, for: .all)
    }

    @ViewBuilder private var pages: some View {
        Section { NavigationLink(value: SettingsPage.account) { AccountRow() }.accessibilityIdentifier("settings.account") }
        ForEach(SettingsPage.groups, id: \.self) { g in
            Section { ForEach(g) { p in NavigationLink(value: p) { RowLabel(p.title, icon: p.icon) } } }
        }
    }

    @ViewBuilder private var results: some View {
        let found = SettingsIndex.find(query)
        if found.isEmpty {
            EmptyState(.search, L("settings.find.empty", ["query": query])).listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
        ForEach(found, id: \.page) { r in
            Section(r.page.title) {
                ForEach(r.keys, id: \.self) { k in
                    Button {
                        router.settingsFocus = k
                        router.settingsPath.append(r.page)
                    } label: {
                        HStack { RowLabel(L(k), icon: r.page.icon); Spacer(); Icon(.chevronRight, size: 16).foregroundStyle(.ink4) }.contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

extension SettingsPage {
    @ViewBuilder var page: some View {
        switch self {
        case .account: AccountSettings()
        case .trakt: WatchAccountPage(service: .trakt)
        case .bangumi: WatchAccountPage(service: .bangumi)
        case .appearance: AppearanceSettings()
        case .playback: PlaybackSettings()
        case .subtitles: SubtitleSettings()
        case .translation: TranslationSettings()
        case .online: OnlineSubtitleSettings()
        case .danmaku: DanmakuSettings()
        case .library: LibrarySettings()
        case .live: LiveSourceList().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        case .network: NetworkSettings()
        case .downloads: DownloadSettings()
        case .data: DataSettings()
        case .about: AboutSettings()
        }
    }
}

/// A page of the settings; scrolls to the row the search found and lets it
/// light up for a moment.
struct SettingsForm<Content: View>: View {
    let page: SettingsPage
    /// Of a page below it.
    let title: String
    @ViewBuilder let content: Content
    @Environment(Router.self) private var router
    @State private var lit: String?

    init(_ page: SettingsPage, title: String? = nil, @ViewBuilder content: () -> Content) { self.page = page; self.title = title ?? page.title; self.content = content() }

    var body: some View {
        ScrollViewReader { reader in
            Form { content }
                .kitForm()
                .environment(\.litSetting, lit)
                .task {
                    guard let k = router.settingsFocus else { return }
                    router.settingsFocus = nil
                    try? await Task.sleep(for: .milliseconds(450))
                    withMotion(.layout) { reader.scrollTo(k, anchor: .center) }
                    withMotion(.fade) { lit = k }
                    try? await Task.sleep(for: .seconds(1.2))
                    withMotion(.fade) { lit = nil }
                }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
    }
}

extension EnvironmentValues { @Entry var litSetting: String? }

extension View {
    /// The row the search finds under `key` (its text's key; also in `SettingsIndex`).
    func setting(_ key: String) -> some View { modifier(SettingAnchor(key: key)) }
}

private struct SettingAnchor: ViewModifier {
    let key: String
    @Environment(\.litSetting) private var lit
    @Environment(\.accent) private var accent
    func body(content: Content) -> some View {
        content.id(key).listRowBackground(ZStack { Color(uiColor: .secondarySystemGroupedBackground); accent.soft.opacity(lit == key ? 1.6 : 0) })
    }
}
