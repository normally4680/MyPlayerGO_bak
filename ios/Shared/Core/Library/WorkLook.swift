import Foundation

/// Title and pictures of a work.
struct WorkLook {
    var title: String, subtitle: String, poster: String, wide: String
    /// The lettering on `wide`.
    var logo = ""

    init(_ w: Work, meta: API.MetaView?, cover: String?) {
        let i = w.sample.dressed(with: meta)
        let own = AppModel.shared.settings.showScrapedTitle
        logo = meta?.wideLogo ?? ""
        if w.isShow {
            let folder = w.folders.first
            title = own && meta?.kind == "tv" && !(meta?.title.isEmpty ?? true) ? meta!.title : folder?.name ?? i.title
            subtitle = L("detail.series.episodesCount", ["count": w.files.count])
            poster = [meta?.custom == true ? meta!.posterUrl : "", cover ?? "", meta?.posterUrl ?? "", w.sample.posterUrl].first { !$0.isEmpty } ?? ""
            wide = [meta?.backdropUrl ?? "", w.sample.backdropUrl].first { !$0.isEmpty } ?? poster
        } else {
            title = i.shownTitle
            subtitle = i.year > 0 ? String(i.year) : ""
            poster = i.posterUrl
            wide = i.backdropUrl.isEmpty ? i.posterUrl : i.backdropUrl
        }
    }
}

extension AppModel {
    /// The episode to go on with: the one left half way last, else the one
    /// after the last watched, else the first.
    func nextEpisode(_ files: [API.MediaItem]) -> API.MediaItem {
        Self.next(of: files, history: history) { isWatched($0) || progress(of: $0) >= Continue.done }
    }

    nonisolated static func next(of files: [API.MediaItem], history: [API.HistoryEntry], isDone: (API.MediaItem) -> Bool) -> API.MediaItem {
        let at = Dictionary(files.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        if let h = history.filter({ at[$0.path] != nil && $0.durationSec > 0 && $0.positionSec > $0.durationSec * 0.02 && $0.positionSec < $0.durationSec * Continue.done }).max(by: { $0.playedAt < $1.playedAt }) { return at[h.path]! }
        guard let last = files.lastIndex(where: isDone), last + 1 < files.count else { return files.first ?? API.MediaItem() }
        return files[last + 1]
    }
}

extension API.MSItem {
    var icon: IconName {
        switch type {
        case "Series", "Season", "Episode": .tv
        case "BoxSet": .layers
        case "MusicAlbum": .album
        case "MusicArtist": .micVocal
        case "Audio": .music
        case "Person": .user
        default:
            switch collectionType { case "tvshows": .tv; case "music": .music; case "boxsets": .layers; case "homevideos": .video; default: .film }
        }
    }
}

extension API.MSItem {
    /// The series of an episode or season, as far as the episode tells it.
    var series: API.MSItem {
        var s = API.MSItem()
        (s.id, s.serverId, s.type, s.name) = (seriesId, serverId, "Series", seriesName.isEmpty ? name : seriesName)
        (s.logoUrl, s.backdropUrl, s.seasonId) = (logoUrl, isEpisode ? backdropUrl : "", type == "Season" ? id : seasonId)
        return s
    }
}
