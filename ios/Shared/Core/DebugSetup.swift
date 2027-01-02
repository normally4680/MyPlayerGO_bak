#if DEBUG
import Foundation

/// For tests and pictures, only in debug builds:
///   -fresh            starts with an empty data folder
///   -lab [SMB,…]      adds the servers of ios/testlab (all, or the ones named)
///                     IPTV adds the lab's channels
///                     网盘 has the drives opened at the lab's look-alike of 夸克 and UC, Quark adds one signed in to
///   -home [/path]     shows the lab's folders of films and series (or that one) on the home page, and the media servers' libraries
///   -played           the files of the lab's folder 测试 were played, which nobody has a picture of
///   -guide            the first run's guide comes as in a release build; with any
///                     other argument alone it stays away
///   -show <server>/<name>   opens the page of that film, series or library of a media server;
///                     files:<name> of a film or show made of files, history, favorites, library
enum DebugSetup {
    static var isFresh: Bool { CommandLine.arguments.contains("-fresh") }

    /// Every test starts with arguments, and wants the app and not its guide.
    static var keepsGuideAway: Bool {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return true }
        let own = CommandLine.arguments.dropFirst().filter { a in a.hasPrefix("-") && !["-Apple", "-NS", "-UI"].contains { a.hasPrefix($0) } }
        return !own.isEmpty && !own.contains("-guide")
    }

    static func clear() throws {
        guard isFresh else { return }
        let base = try Folders.base(.applicationSupportDirectory)
        for d in ["data", "player"] { try? FileManager.default.removeItem(at: base.appending(path: d)) }
        try? FileManager.default.removeItem(at: URL.cachesDirectory.appending(path: "library"))
        if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
    }

    private static var played: [API.HistoryEntry] = []

    static func servers() async throws {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "-lab") else { return }
        let named = i + 1 < args.count && !args[i + 1].hasPrefix("-") ? args[i + 1].split(separator: ",").map(String.init) : ["SMB", "WebDAV", "NFS", "SFTP", "FTP", "Jellyfin"]
        for p in named {
            if p == "网盘" || p == "Quark" {
                try await Backend.shared.hostDriveLab("http://127.0.0.1:18099")
                if p == "Quark", let page = URL(string: try await Backend.shared.hostDrivePage("quark").url) {
                    let (html, _) = try await URLSession.shared.data(from: page)
                    if let t = String(decoding: html, as: UTF8.self).firstMatch(of: /[0-9a-f]{32}/) { _ = try await Backend.shared.hostDriveTicket("quark", serverID: "", ticket: String(t.0)) }
                }
                continue
            }
            if p == "Online" { try await Backend.shared.hostOnlineLab("http://127.0.0.1:18667"); continue }
            if p == "IPTV" {
                var tv = API.Source()
                (tv.name, tv.url) = ("Lab IPTV", args.firstIndex(of: "-live-url").map { args[$0 + 1] } ?? "http://127.0.0.1:18800/playlist.m3u")
                if try await Backend.shared.iptvGetData().sources.isEmpty { _ = try await Backend.shared.iptvSaveSource(tv) }
                continue
            }
            var s = API.MountServer()
            (s.id, s.name, s.protocol, s.host, s.username, s.password) = ("lab-" + p.lowercased(), "Lab " + p, p, "127.0.0.1", "test", "test123")
            switch p {
            case "SMB": (s.port, s.path) = (18445, "/media")
            case "WebDAV": (s.port, s.path, s.scheme) = (18080, "/dav", "http")
            case "NFS": (s.port, s.mountPort, s.path) = (12049, 12049, "/media")
            case "SFTP": (s.port, s.path) = (12022, "/media")
            case "FTP": (s.port, s.scheme) = (12021, "ftp")
            case "Jellyfin": (s.port, s.scheme) = (18096, "http")
            case "Emby": (s.port, s.scheme) = (18196, "http")
            // Emby with a film in two parts (lab.sh start parts).
            case "Parts": (s.protocol, s.port, s.scheme) = ("Emby", 18198, "http")
            case "Plex": (s.port, s.scheme, s.password) = (13240, "http", "lab-plex-token")
            case "Feiniu": (s.protocol, s.port, s.scheme) = (ServerKind.feiniu, 18666, "http")
            // Nobody answers there.
            case "Nobody": (s.protocol, s.port, s.path) = ("SMB", 1, "/media")
            default: continue
            }
            if args.contains("-home"), ["SMB", "NFS"].contains(p) {
                let own = args.firstIndex(of: "-home").flatMap { $0 + 1 < args.count && args[$0 + 1].hasPrefix("/") ? args[$0 + 1] : nil }
                s.libraryPaths = own.map { [$0] } ?? ["/电影", "/剧集", "/动漫"]
            }
            s = try await Backend.shared.upsertServer(s)
            if args.contains("-home"), ["Jellyfin", "Emby", "Plex", "Feiniu"].contains(p), let h = try? await Backend.shared.msHome(s.id) {
                s.libraryPaths = h.views.filter { $0.collectionType != "homevideos" }.map { "/" + $0.id }
                _ = try await Backend.shared.upsertServer(s)
            }
            if args.contains("-played") {
                for f in ["HDR", "格式", "画面", "损坏"] {
                    guard let l = try? await Backend.shared.listDirectory(s.id, path: "/测试/" + f) else { continue }
                    for i in l.entries.compactMap(\.media) where i.isRealFile && !i.isAudio {
                        var h = API.HistoryEntry()
                        (h.mediaId, h.title, h.path, h.serverId, h.container, h.isRealFile) = (i.id, i.title, i.path, i.serverId, i.container, true)
                        (h.durationSec, h.positionSec, h.playedAt) = (60, Double(6 + played.count * 3 % 48), Int(Date.now.timeIntervalSince1970 * 1000) - played.count * 60_000)
                        played.append(h)
                    }
                }
                try await Backend.shared.saveHistory(played)
            }
        }
    }
}
#endif
