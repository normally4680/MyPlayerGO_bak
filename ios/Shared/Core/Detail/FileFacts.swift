import Foundation
import PlayerEngine

/// What the page of a file looks up besides its match.
@Observable
final class FileFacts {
    private var sharp: (of: String, address: String)?

    /// The wide picture of a match, the large one once it is here.
    func backdrop(of m: API.MetaView?) -> String {
        guard let m, !m.backdropUrl.isEmpty else { return "" }
        return sharp?.of == m.backdropUrl ? sharp!.address : m.backdropUrl
    }

    /// The match's picture at its full size.
    func sharpen(_ key: String, _ m: API.MetaView?) async {
        guard let small = m?.backdropUrl, !small.isEmpty, sharp?.of != small else { return }
        if let b = try? await Backend.shared.metaBackdrop(key), !b.isEmpty {
            _ = await ImageStore.shared.load(b, pixels: 1800)
            if !Task.isCancelled { withMotion(.fade) { sharp = (small, b) } }
        }
    }
}

extension API.MediaItem {
    /// What the file says of itself, until then what its name says.
    var features: [Feature] { FileDetails.shared.slot(for: self).details.map { Feature.of($0, name: MetaStore.fileName(path)) } ?? MediaNames.features(ofFile: self) }

    /// What tells it from the other versions of its film.
    var versionName: String {
        let parts = features.filter { [.imax, .resolution, .dolbyVision, .hdr10plus, .hdr10, .hlg].contains($0.kind) }.map { $0.kind == .dolbyVision ? "Dolby Vision" : $0.label }
        let disc = hasBlurayMenu || path.lowercased().hasSuffix(".iso") ? [L("common.disc")] : []
        return parts.isEmpty && disc.isEmpty ? (container.isEmpty ? (path as NSString).pathExtension.uppercased() : container) : (parts + disc).joined(separator: " ")
    }

    /// Each another name.
    static func names(_ all: [API.MediaItem]) -> [String] {
        MediaNames.distinct(all.map(\.versionName), all.map { v in [v.path.lowercased().hasSuffix(".iso") ? "ISO" : v.hasBlurayMenu ? "BDMV" : (v.path as NSString).pathExtension.uppercased(), v.sizeBytes > 0 ? Bytes.text(v.sizeBytes) : ""] })
    }

    /// The match is still looked for: its place is kept.
    var awaitsMatch: Bool {
        let slot = MetaStore.shared.slot(for: self)
        return slot.meta == nil && isScrapable && !slot.isRemoved && !slot.isMissing && (!slot.isKnown || MetaStore.shared.isRunning)
    }

    /// The folder a file lies in, for the browser.
    var folderRoute: Route? {
        guard !path.isEmpty, remoteId.isEmpty else { return nil }
        if !shortcutId.isEmpty {
            guard let s = AppModel.shared.shortcuts.first(where: { $0.id == shortcutId }), path.hasPrefix(s.path) else { return nil }
            return .shortcut(shortcutId, path: (path as NSString).deletingLastPathComponent)
        }
        guard !serverId.isEmpty, serverId != "local", !libraryPath.isEmpty else { return nil }
        return .folder(server: serverId, path: showPath.isEmpty ? libraryPath : showPath)
    }

    /// A media server's item that only the history knows.
    var serverItem: API.MSItem {
        var i = API.MSItem()
        (i.id, i.serverId, i.type, i.name, i.posterUrl, i.backdropUrl) = (remoteId, serverId, "Movie", title, posterUrl, backdropUrl)
        return i
    }
}
