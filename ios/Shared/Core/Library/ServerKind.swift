import SwiftUI

/// What a kind of server needs in the editor.
struct ServerKind: Identifiable, Hashable {
    var id: String
    var icon: IconName
    var mark: String? { id == Self.feiniu ? "Servers/Feiniu" : isMedia ? "Servers/" + id : isDrive && Self.markedDrives.contains(id) ? "Servers/Drive-" + id : nil }
    /// 网盘, by the name in their address.
    var isDrive = false
    var name: String { isDrive ? L("drives.names.\(id)") : id }
    var usesHTTP = false
    var isMedia = false
    var pathLabel = "sources.path"
    var pathPrompt = ""

    /// 飞牛影视 is the protocol's name, in every language.
    static let feiniu = "飞牛影视"
    /// The backend downloads from these (`validate` in internal/service/downloads.go).
    static let downloads: Set = ["SMB", "WebDAV", "NFS", "SFTP", "FTP", "Jellyfin", "Emby", "Plex"]
    /// Signs in with a name and a password, and with nothing else.
    var needsPassword: Bool { id == Self.feiniu }
    /// The orders it can put a wall in.
    var sorts: [String] { id == Self.feiniu ? ["name", "added", "premiere", "rating"] : ["name", "added", "premiere", "rating", "runtime", "played", "random"] }

    static let media = [
        ServerKind(id: "Jellyfin", icon: .clapperboard, usesHTTP: true, isMedia: true, pathLabel: "servers.protocols.jellyfinPathLabel", pathPrompt: "/jellyfin"),
        ServerKind(id: "Emby", icon: .tv, usesHTTP: true, isMedia: true, pathLabel: "servers.protocols.embyPathLabel", pathPrompt: "/emby"),
        ServerKind(id: "Plex", icon: .film, usesHTTP: true, isMedia: true, pathLabel: "servers.protocols.plexPathLabel"),
        ServerKind(id: feiniu, icon: .film, usesHTTP: true, isMedia: true, pathLabel: "servers.protocols.plexPathLabel"),
    ]
    static let files = [
        ServerKind(id: "SMB", icon: .server, pathLabel: "servers.protocols.smbPathLabel"),
        ServerKind(id: "WebDAV", icon: .cloud, usesHTTP: true, pathPrompt: "/dav"),
        ServerKind(id: "NFS", icon: .hardDrive, pathLabel: "servers.protocols.nfsPathLabel", pathPrompt: "/volume1/media"),
        ServerKind(id: "SFTP", icon: .terminal, pathLabel: "servers.protocols.folderLabel", pathPrompt: "/home/user/media"),
        ServerKind(id: "FTP", icon: .folder, pathLabel: "servers.protocols.folderLabel", pathPrompt: "/Movies"),
    ]
    /// Cloud drives this app opens by itself; the desktop knows more of them.
    static let drives = ["quark", "115", "baidu", "aliyun", "uc", "tianyi", "pan123", "thunder", "pikpak"].map(drive)
    /// Its app reads a code; its page signs in on the phone.
    var hasCode: Bool { id != "baidu" }
    var hasPage: Bool { ["quark", "baidu", "uc"].contains(id) }
    /// Its code is the address of a page to say yes on, for any phone.
    var codeIsPage: Bool { ["pikpak", "tianyi"].contains(id) }
    private static let markedDrives: Set = ["115", "aliyun", "baidu", "pan123", "pikpak", "quark", "thunder", "tianyi", "uc"]
    static func drive(_ id: String) -> ServerKind { ServerKind(id: id, icon: .cloud, isDrive: true) }
    static func of(_ s: API.MountServer) -> ServerKind { s.driveKind.map(drive) ?? of(s.protocol) }
    static func of(_ id: String) -> ServerKind { (media + files).first { $0.id == id } ?? files[0] }

    func defaultPort(_ scheme: String) -> Int {
        switch id {
        case "SMB": 445
        case "NFS": 2049
        case "SFTP": 22
        case "FTP": scheme == "ftps" ? 990 : 21
        case "Jellyfin", "Emby": scheme == "https" ? (id == "Emby" ? 8920 : 443) : 8096
        case "Plex": 32400
        case Self.feiniu: scheme == "https" ? 5667 : 5666
        default: scheme == "https" ? 443 : 80
        }
    }

    /// The kind an address belongs to, as the desktop guesses it.
    static func detect(_ raw: String) -> String? {
        let a = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if a.isEmpty { return nil }
        if a.hasPrefix("smb://") || a.hasPrefix("\\\\") || a.hasPrefix("//") { return "SMB" }
        if a.hasPrefix("sftp://") { return "SFTP" }
        if a.hasPrefix("ftp://") || a.hasPrefix("ftps://") { return "FTP" }
        if a.hasPrefix("nfs://") || a.contains(/^[\w.-]+:\/\w/) { return "NFS" }
        guard a.contains(/^https?:\/\//) || a.contains(/:\d+/) else { return nil }
        if a.contains("dav") { return "WebDAV" }
        if a.contains("plex") || a.contains(/:32400\b/) { return "Plex" }
        if a.contains("fnos") || a.contains("5ddd.com") || a.contains(/:566[67]\b/) { return feiniu }
        if a.contains("jellyfin") { return "Jellyfin" }
        if a.contains("emby") || a.contains(/:(8096|8920)\b/) { return "Emby" }
        return "WebDAV"
    }

    func draft() -> API.MountServer {
        var s = API.MountServer()
        if isDrive { (s.protocol, s.scheme, s.host) = ("WebDAV", "http", id + "-new" + API.MountServer.driveHost); return s }
        s.protocol = id
        s.scheme = usesHTTP ? "http" : id == "FTP" ? "ftp" : ""
        s.pinned = true
        return s
    }
}

extension API.MountServer {
    var displayName: String { name.isEmpty ? host : name }
    /// The maker's own mark, in the catalogue.
    var mark: String? { ServerKind.of(self).mark }

    static let driveHost = ".drive.invalid"
    /// A cloud drive is a server at an address of the app's own making,
    /// quark-1a2b3c4d5e.drive.invalid; nil for any other.
    var driveKind: String? {
        guard `protocol` == "WebDAV", let m = host.lowercased().wholeMatch(of: /([a-z0-9]+)-[a-z0-9]+\.drive\.invalid/) else { return nil }
        return String(m.1)
    }
    /// What it is, in a word.
    var kindName: String { driveKind == nil ? `protocol` : L("drives.extName") }
    var icon: IconName {
        switch `protocol` {
        case "Jellyfin": .clapperboard
        case "Emby": .tv
        case "Plex", ServerKind.feiniu: .film
        case "WebDAV": .cloud
        case "NFS": .hardDrive
        case "SFTP": .terminal
        case "FTP": .folder
        default: .server
        }
    }

    var isBad: Bool { needsLogin || status == "error" }
    var state: String { needsLogin ? L("sources.needsLogin") : status == "error" ? L("sources.offline") : kindName }
}
