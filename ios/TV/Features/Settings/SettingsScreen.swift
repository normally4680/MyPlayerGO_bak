import SwiftUI

/// The tab 设置: the account, then the pages by what they are about.
struct SettingsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var choosing = false
    /// A new language makes all pages anew: the focus comes back to where it was chosen.
    private static var hasSpoken = false
    /// Only the new page asks for it: the old one stands behind the closing menu for a while.
    @State private var comesBack = hasSpoken

    var body: some View {
        SettingsFrame("", .icon(.settings), isFirst: true) {
            SetSection {
                Button { router.push(.settings(.account)) } label: { AccountLine() }.accessibilityIdentifier("settings.account")
                if model.profiles.count > 1 {
                    SetLink(L("tv.switchAccount")) { choosing = true }.accessibilityIdentifier("settings.switch")
                }
            }
            SetSection {
                link(.appearance)
                SetChoice(L("settings.general.languageLabel"), Binding { Language.Code(setting: model.settings.language).rawValue } set: { Self.hasSpoken = true; model.settings.language = $0 }, Language.Code.allCases.map { ($0.rawValue, $0.name) })
                    .startsHere(comesBack, holds: true).accessibilityIdentifier("settings.language")
            }
            SetSection { ForEach([SettingsPage.playback, .subtitles, .danmaku]) { link($0) } }
            SetSection { link(.library); link(.live); link(.network) }
            SetSection { ForEach([SettingsPage.data, .about]) { link($0) } }
        }
        .onAppear { Task { try? await Task.sleep(for: .seconds(1)); Self.hasSpoken = false } }
        .fullScreenCover(isPresented: $choosing) { WhoScreen().tvLook(model) }
    }

    private func link(_ p: SettingsPage) -> some View {
        SetLink(p.title) { router.push(.settings(p)) }.accessibilityIdentifier("settings.\(p.rawValue)")
    }
}

/// A page below a page of the settings.
enum SettingsDetail: Hashable {
    case audioLanguages, subtitleLanguages, fonts, sources, mirrors, ownSource(String), words, licenses, license(String)
}

extension SettingsPage {
    @ViewBuilder var tvPage: some View {
        switch self {
        case .account: AccountScreen()
        case .trakt: WatchAccountScreen(service: .trakt)
        case .bangumi: WatchAccountScreen(service: .bangumi)
        case .appearance: HomeSettings()
        case .playback: PlaybackSettings()
        case .subtitles: SubtitleSettings()
        case .translation: TranslationSettings()
        case .online: OnlineSubtitleSettings()
        case .danmaku: DanmakuSettings()
        case .library: LibrarySettings()
        case .live: LiveSourcesScreen()
        case .network: NetworkSettings()
        case .data: DataSettings()
        case .about: AboutSettings()
        // Nothing is downloaded to a television.
        case .downloads: EmptyView()
        }
    }
}

extension SettingsDetail {
    @ViewBuilder var page: some View {
        switch self {
        case .audioLanguages: LanguageOrder(title: L("settings.playback.prefAudioLabel"), icon: .audioLines, path: \.audioLangs, allowsOriginal: true)
        case .subtitleLanguages: LanguageOrder(title: L("settings.playback.prefSubLabel"), icon: .subtitles, path: \.subLangs, allowsOriginal: false)
        case .fonts: FontPage()
        case .sources: SourceOrder()
        case .mirrors: MirrorSettings()
        case .ownSource(let id): SourceEditor(id: id)
        case .words: WordPage()
        case .licenses: LicenseList()
        case .license(let name): LicensePage(name: name)
        }
    }
}

extension View {
    /// What a tree of its own (a cover) doesn't take over from the app.
    func tvLook(_ model: AppModel) -> some View {
        environment(model).environment(\.accent, model.accent).environment(\.locale, Language.shared.code.locale).preferredColorScheme(.dark).buttonStyle(.glass)
    }
}
