import Foundation

/// The music of a media server.
enum MusicLibrary {
    /// In the order of the discs.
    static func tracks(of album: API.MSItem) async throws -> [API.MSItem] {
        var q = API.MSQuery()
        // A playlist has an order of its own, and may hold films.
        if album.type == "Playlist" {
            (q.parentId, q.limit) = (album.id, 500)
            return try await MediaServers.shared.items(album.serverId, q).items.filter { $0.media != nil }
        }
        (q.parentId, q.types, q.recursive, q.limit, q.sortBy) = (album.id, ["Audio"], true, 500, "name")
        return try await MediaServers.shared.items(album.serverId, q).items.sorted { ($0.parentIndex, $0.index) < ($1.parentIndex, $1.index) }
    }

    /// As the player takes them. The servers' songs carry no album: what plays
    /// says where it is from.
    static func queue(_ tracks: [API.MSItem], of album: API.MSItem) -> [API.MediaItem] {
        tracks.compactMap { t in
            t.playItem.map { var m = $0; if m.isAudio, m.originalTitle.isEmpty || m.originalTitle == m.title { m.originalTitle = album.name }; return m }
        }
    }

    /// The newest first.
    static func albums(of artist: API.MSItem) async throws -> [API.MSItem] {
        var q = API.MSQuery()
        (q.parentId, q.types, q.recursive, q.limit, q.sortBy, q.sortOrder) = (artist.id, ["MusicAlbum"], true, 200, "premiere", "desc")
        return try await MediaServers.shared.items(artist.serverId, q).items
    }

    static func artists(in library: API.MSItem) async throws -> [API.MSItem] {
        var q = API.MSQuery()
        (q.parentId, q.types, q.recursive, q.sortBy, q.limit) = (library.id, ["MusicArtist"], true, "name", 200)
        return try await MediaServers.shared.items(library.serverId, q).items
    }
}
