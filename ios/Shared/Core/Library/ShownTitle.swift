import Foundation

extension API.MediaItem {
    /// 显示刮削后的片名 switched off: a file goes by its whole name, as it lies
    /// in its folder. Nil for what goes by its title: all with the switch on,
    /// and songs, pictures and what a media server has. The one place that
    /// decides it. Only for the screen: playback and the history get `title`.
    var rawName: String? {
        let model = AppModel.shared
        guard !model.settings.showScrapedTitle, isRealFile, remoteId.isEmpty, !isAudio, !["music", "image", Work.showKind].contains(kind) else { return nil }
        let server = model.server(serverId), isWeb = path.lowercased().hasPrefix("http")
        // Another address of the web is a link somebody opened.
        guard server?.isMediaServer != true, !isWeb || server?.protocol == "WebDAV" else { return nil }
        // Elsewhere a question mark is part of the name.
        let name = isWeb ? MetaStore.fileName(path) : path.split { $0 == "/" || $0 == "\\" }.last.map(String.init) ?? ""
        return name.isEmpty ? nil : name
    }

    var shownTitle: String { rawName ?? title }
}

extension PlayerSession {
    var shownTitle: String { item?.rawName ?? title }
}
