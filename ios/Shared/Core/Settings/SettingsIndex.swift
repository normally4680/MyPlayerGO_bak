import Foundation

/// What the search looks through: the rows' keys by page, and other words
/// for them.
enum SettingsIndex {
    static let rows: [(page: SettingsPage, keys: [String])] = [
        (.account, ["account.accountAndSync", "account.cloudSection", "account.signIn", "settings.account.syncNow", "settings.account.autoSync", "settings.account.password"]),
        (.trakt, ["settings.account.trakt.sheetTitle"]),
        (.bangumi, ["settings.account.bangumi.signInTitle"]),
        (.appearance, ["settings.appearance.modeLabel", "settings.appearance.groupAccent", "settings.general.homeStyleLabel", "settings.general.languageLabel", "prefs.formats", "prefs.tabBar"]),
        (.playback, ["prefs.controlStyle", "prefs.gestures", "prefs.hideControls", "settings.playback.seekForwardLabel", "settings.playback.seekBackLabel", "settings.playback.endActionLabel", "settings.playback.autoNextLabel", "settings.playback.musicEndLabel",
                     "settings.playback.rememberProgressLabel", "prefs.minimizing", "ticket.settingLabel", "prefs.background", "prefs.pip", "skip.settings.autoIntro", "skip.settings.autoOutro", "skip.settings.next",
                     "settings.playback.prefAudioLabel", "settings.playback.prefSubLabel", "prefs.fel"]),
        (.subtitles, ["player.subStyle.font", "player.subStyle.fontSize", "player.subStyle.color", "player.subStyle.textOpacityAria", "player.subStyle.bold", "player.subStyle.italic", "player.subStyle.outline", "player.subStyle.shadow",
                      "player.subStyle.background", "player.subStyle.position", "player.subStyle.assLabel", "player.subStyle.hdrPeakLimit", "player.subStyle.groupSecondary", "settings.playback.autoExternalSubLabel"]),
        (.translation, ["subTrans.engine", "subTrans.target", "subTrans.both"]),
        (.online, ["onlineSubs.assrtKey", "onlineSubs.openSubKey"]),
        (.danmaku, ["danmaku.server", "danmaku.size", "danmaku.opacity", "danmaku.speed", "pl.danmaku.density", "danmaku.area", "danmaku.words"]),
        (.library, ["settings.scrape.enableLabel", "settings.scrape.autoLabel", "settings.scrape.nfoOnlineLabel", "settings.scrape.showTitleLabel", "settings.scrape.blurAdultLabel", "prefs.sources", "settings.scrape.langLabel", "settings.scrape.regionLabel",
                    "prefs.tmdbKey", "settings.mirrors.title", "settings.scrape.rescrapeAllBtn", "settings.scrape.matchedDataLabel", "settings.search.indexLabel", "settings.search.onlineLabel"]),
        (.live, ["live.playlists"]),
        (.network, ["prefs.diskCache", "prefs.pictures", "settings.library.smbPrefetchLabel"]),
        (.downloads, ["downloads.settings.concurrencyLabel", "downloads.settings.limitLabel", "downloads.settings.pauseWhilePlayingLabel", "downloads.settings.deleteWatchedLabel"]),
        (.data, ["history.clearHistory", "settings.search.historyLabel", "prefs.export", "prefs.import", "settings.reset.allLabel"]),
        (.about, ["settings.about.checkUpdateLabel", "onboarding.reopen", "settings.about.repoLabel", "prefs.licenses"]),
    ]
    private static let words: [String: String] = [
        "settings.account.trakt.sheetTitle": "同步 观看记录 sync history scrobble", "settings.account.bangumi.signInTitle": "同步 番组计划 bgm 令牌 token sync",
        "prefs.gestures": "double tap hold brightness volume 双击 长按 倍速 亮度 音量 滑动", "prefs.fel": "dolby vision fel p7 profile 7 杜比视界 双层", "prefs.pip": "pip picture 画中画", "prefs.controlStyle": "liquid glass blur 玻璃 模糊", "prefs.tmdbKey": "tmdb api key 密钥 token",
        "onlineSubs.assrtKey": "密钥 api key token", "onlineSubs.openSubKey": "密钥 api key token", "settings.appearance.modeLabel": "dark light 深色 浅色 夜间 主题 theme", "settings.appearance.groupAccent": "color 颜色",
        "subTrans.engine": "ai openai 微软 api key 密钥", "prefs.diskCache": "空间 storage cache 清除", "settings.about.checkUpdateLabel": "版本 新版本 version new release ipa", "prefs.sources": "tmdb bangumi metatube 刮削 来源 自定义 custom", "settings.scrape.blurAdultLabel": "nsfw 隐私 private", "settings.mirrors.title": "tmdb bangumi mirror proxy 镜像 代理 接口 地址",
    ]

    /// Rows this app doesn't have; it says so when it starts.
    static var missing: Set<String> = []
    /// Rows that stand on another page of this app.
    static var moved: [String: SettingsPage] = [:]

    /// Where a row is found, in words.
    static func place(_ page: SettingsPage, _ key: String) -> String {
        #if os(tvOS)
        // The language stands on the first page.
        if key == "settings.general.languageLabel" { return L("common.settings") }
        #endif
        return page.title
    }

    static func find(_ query: String) -> [(page: SettingsPage, keys: [String])] {
        let terms = query.split(separator: " ").map { fold(String($0)) }
        guard !terms.isEmpty else { return [] }
        // A moved row is found under the page it stands on.
        let here = moved.isEmpty ? rows : rows.map { r in (r.page, r.keys.filter { moved[$0] == nil } + moved.filter { $0.value == r.page }.keys.sorted()) }
        return here.compactMap { r in
            let keys = r.1.filter { k in
                if missing.contains(k) { return false }
                // In both languages: people know either name.
                let all = fold(((StringTable.shared.entries[k] ?? []) + [r.0.title, words[k] ?? ""]).joined(separator: " "))
                let latin = L(k).applyingTransform(.toLatin, reverse: false).map { fold($0).replacingOccurrences(of: " ", with: "") } ?? ""
                return terms.allSatisfy { all.contains($0) || ($0.count > 1 && latin.contains($0)) }
            }
            return keys.isEmpty ? nil : (r.0, keys)
        }
    }

    private static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }
}
