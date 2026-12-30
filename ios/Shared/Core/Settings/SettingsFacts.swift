import SwiftUI

// What the settings of both apps know.

enum TrackLanguages {
    static let all = ["orig", "zh-Hans", "zh-Hant", "yue", "en", "ja", "ko", "fr", "de", "es", "it", "ru", "th", "pt"]
    static func name(_ id: String) -> String { all.contains(id) ? L("media.langs.\(id)") : id }
    static func summary(_ ids: [String]) -> String { ids.isEmpty ? L("settings.playback.followFileDefault") : ids.map(name).joined(separator: L("common.listSep")) }
}

extension View {
    /// Follows an event of the backend while the view is there.
    func onReceive<T>(of event: BackendEvent<T>, _ body: @escaping @MainActor (T) -> Void) -> some View {
        task { for await v in Backend.shared.events(event) { body(v) } }
    }
}

/// `Resources/Licenses.json`: [{"name", "license", "url", "text"}].
nonisolated struct License: Decodable, Identifiable, Sendable {
    var name: String
    var license: String?
    var url: String?
    var text: String?
    var id: String { name }
    static let all: [License] = Bundle.main.url(forResource: "Licenses", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([License].self, from: $0) } ?? []
}

enum SubtitleTranslation {
    /// The ways to talk to a model of one's own, and where each usually is.
    static let formats: [(String, String, base: String)] = [
        ("openai", "OpenAI Chat Completions", "https://api.openai.com/v1"), ("openai-responses", "OpenAI Responses", "https://api.openai.com/v1"),
        ("anthropic", "Anthropic Messages", "https://api.anthropic.com/v1"), ("gemini", "Google Gemini", "https://generativelanguage.googleapis.com/v1beta"),
    ]
    static let languages = [("zh-CN", "zhCN"), ("zh-TW", "zhTW"), ("en", "en"), ("ja", "ja"), ("ko", "ko"), ("fr", "fr"), ("de", "de"), ("es", "es"), ("ru", "ru"), ("pt", "pt"), ("it", "it"), ("vi", "vi"), ("th", "th")]
}

enum SubtitleFonts {
    /// Those of the user's folders, then the system's, Chinese ones first.
    static func all() async -> [API.SubtitleFont] {
        var all = (try? await Backend.shared.subtitleFonts()) ?? []
        let known = Set(all.map { $0.family.lowercased() })
        for f in UIFont.familyNames.sorted(by: { a, b in (isChinese(a) ? 0 : 1, a) < (isChinese(b) ? 0 : 1, b) }) where !known.contains(f.lowercased()) {
            var s = API.SubtitleFont(); s.family = f; s.label = f; all.append(s)
        }
        return all
    }

    private static func isChinese(_ family: String) -> Bool {
        guard let n = UIFont.fontNames(forFamilyName: family).first else { return false }
        let f = CTFontCreateWithName(n as CFString, 12, nil)
        var c: [UniChar] = Array("永".utf16), g: [CGGlyph] = [0]
        return CTFontGetGlyphsForCharacters(f, &c, &g, 1)
    }
}

extension API.OnlineSubSource {
    var name: String { OnlineSubtitles.name(id) }
}

enum MetaSources {
    static let all = ["tmdb", "bangumi", "tvmaze", "itunes"]
    static func name(_ id: String, _ known: [API.ProviderInfo]) -> String { known.first { $0.id == id }?.name ?? (id == "tmdb" ? "TMDB" : id == "bangumi" ? "Bangumi" : id == "tvmaze" ? "TVmaze" : id == "itunes" ? "iTunes" : id) }
    static let languages = [("zh-CN", "简体中文"), ("zh-TW", "繁體中文（台灣）"), ("zh-HK", "繁體中文（香港）"), ("en-US", "English"), ("ja-JP", "日本語"), ("ko-KR", "한국어")]
    static let regions = ["CN", "HK", "TW", "US", "GB", "JP", "KR"]
}

extension AppModel {
    /// 自定义数据源 as they are kept.
    var mirrors: API.MetaMirrors {
        var m = API.MetaMirrors()
        (m.tmdbApi, m.tmdbImage, m.bangumiApi, m.bangumiImage) = (settings.tmdbApiUrl, settings.tmdbImageUrl, settings.bangumiApiUrl, settings.bangumiImageUrl)
        return m
    }

    /// Tried, then kept. What is wrong with which address; empty: they are in use.
    func setMirrors(_ now: API.MetaMirrors) async throws -> [String: String] {
        let bad = try await Backend.shared.metaSetMirrors(now)
        guard bad.isEmpty else { return bad.mapValues(\.withoutTrace) }
        // They were kept by the backend, tidied up.
        let s = try await Backend.shared.getState().settings
        (settings.tmdbApiUrl, settings.tmdbImageUrl, settings.bangumiApiUrl, settings.bangumiImageUrl) = (s.tmdbApiUrl, s.tmdbImageUrl, s.bangumiApiUrl, s.bangumiImageUrl)
        MetaStore.shared.forgetAll()
        return [:]
    }

    /// 恢复全部默认设置.
    func resetSettings() async throws {
        await saveNow()
        let folder = settings.downloadDir, language = settings.language
        receive(try await Backend.shared.settingsReset("all"))
        // The desktop's defaults: a phone follows the system, and has its own folder.
        // The language stays: it is synced, and the PC would switch along.
        settings.theme = "system"
        settings.language = language
        settings.downloadDir = folder
        settings.blurayMenuEnabled = false
        await saveNow()
        Preferences.shared.reset()
        try await Backend.shared.hostSetDiskCache(Preferences.shared.diskCacheMb)
    }

    func resetSubtitleStyle() async throws {
        await saveNow()
        let fresh = try await Backend.shared.settingsReset("subtitle")
        withMotion(.layout) { receive(fresh) }
    }
}
