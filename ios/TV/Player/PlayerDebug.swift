#if DEBUG
import AVKit
import PlayerEngine
import SwiftUI

/// For pictures and tests, only in debug builds:
///   -play <server>:<path> [-at seconds]   opens a file of a server
///   -file <path>        plays a file of this Mac, in the simulator (with -at)
///   -channel <n>        the n-th channel of the lab's playlist
///   -danmaku            the lab's comments, switched on
///   -panel subtitles    opens a panel once the film plays (more:information goes on to the next)
///   -page <server>:<name>   opens the page of an album or artist (with -artist)
///   -trace              what the engine says, once a second
///   -modeswitch <s>     a television that changes its mode for a film and back, for so many seconds
///   -finger             a finger on the remote's surface, for tests: see `fingers`
///   -shelf              pulls up the shelf; -controls only shows the bar
enum PlayerDebug {
    private static func value(_ name: String) -> String? {
        let a = CommandLine.arguments
        return a.firstIndex(of: name).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil }
    }

    static func start(_ session: PlayerSession) async {
        if let s = value("-modeswitch").flatMap(Double.init) { pretendSwitches(session, seconds: s) }
        if CommandLine.arguments.contains("-danmaku") {
            // The first start still writes its settings.
            try? await Task.sleep(for: .seconds(1.5))
            try? await Backend.shared.danmakuSetServer("http://127.0.0.1:18900/token-lab")
            try? await Backend.shared.danmakuSetOn(true)
        }
        if let n = value("-channel").flatMap(Int.init), let d = try? await Backend.shared.iptvGetData(), d.channels.indices.contains(n) {
            session.playChannel(d.channels[n].asChannel, group: "")
            return
        }
        if let path = value("-file") {
            var m = API.MediaItem()
            (m.id, m.path, m.title, m.serverId, m.isRealFile) = ("file:" + path, path, (path as NSString).lastPathComponent, "local", true)
            session.play(m, at: value("-at").flatMap(Double.init))
            return
        }
        if let v = value("-page"), let colon = v.firstIndex(of: ":") {
            let server = String(v[..<colon])
            var q = API.MSQuery()
            (q.search, q.types, q.recursive, q.limit) = (String(v[v.index(after: colon)...]), [CommandLine.arguments.contains("-artist") ? "MusicArtist" : "MusicAlbum"], true, 5)
            for _ in 0..<40 {
                if let i = try? await MediaServers.shared.items(server, q).items.first { Router.shared.push(.item(i)); break }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        guard let v = value("-play"), let colon = v.firstIndex(of: ":") else { return }
        let server = String(v[..<colon]), path = String(v[v.index(after: colon)...])
        var found: API.Listing?
        // The lab may still be starting.
        for _ in 0..<40 { found = try? await Backend.shared.listDirectory(server, path: (path as NSString).deletingLastPathComponent); if found != nil { break }; try? await Task.sleep(for: .seconds(1)) }
        guard let l = found else { return }
        let all = l.entries.compactMap(\.media).sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        guard let m = l.entries.first(where: { $0.path == path || $0.name == (path as NSString).lastPathComponent })?.media else { return }
        if let at = value("-at").flatMap(Double.init) { session.play(m, in: all, at: at) } else { session.play(file: m, in: all) }
    }

    /// A simulator has no television: the notifications of the system, at the times of a real one.
    private static func pretendSwitches(_ session: PlayerSession, seconds: Double) {
        var isInMode = false, isChanging = false
        DisplaySwitch.shared.display = { .init(follows: true, isAsked: isInMode, isChanging: isChanging) }
        Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(40))
                // Asked for while the film loads, given back when it is closed.
                guard isInMode ? !session.isActive : session.engine.request != nil else { continue }
                if isInMode { try? await Task.sleep(for: .milliseconds(120)) }
                isInMode.toggle()
                isChanging = true
                NotificationCenter.default.post(name: .AVDisplayManagerModeSwitchStart, object: nil)
                try? await Task.sleep(for: .seconds(seconds))
                isChanging = false
                NotificationCenter.default.post(name: .AVDisplayManagerModeSwitchEnd, object: nil)
            }
        }
    }

    /// A simulator's remote has no surface. A Darwin notification `mpg.finger.<name>` moves one.
    private static let fingers = ["ring", "ringback", "swipe", "tremble", "rest", "restleft"]
    private static var fingered: PlayerRemote?

    private static func listenForFingers(_ remote: PlayerRemote) {
        fingered = remote
        for f in fingers {
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, name, _, _ in
                guard let name = name?.rawValue as String? else { return }
                MainActor.assumeIsolated { PlayerDebug.move(name.replacingOccurrences(of: "mpg.finger.", with: "")) }
            }, "mpg.finger.\(f)" as CFString, nil, .deliverImmediately)
        }
    }

    private static func move(_ name: String) {
        guard let remote = fingered else { return }
        Task {
            // Two turns in three seconds, 60 points in each.
            let n = name.hasPrefix("ring") ? 180 : name.hasPrefix("rest") ? 200 : 20
            for i in 0..<n {
                let part = Double(i) / Double(n)
                let p: CGPoint = switch name {
                case "ring", "ringback":
                    CGPoint(x: 0.85 * cos((name == "ring" ? -4 : 4) * .pi * part), y: 0.85 * sin((name == "ring" ? -4 : 4) * .pi * part))
                case "swipe": CGPoint(x: 0.9 - 1.8 * part, y: 0.1)
                case "tremble": CGPoint(x: 0.85, y: 0.05 * sin(part * 20))
                default: CGPoint(x: (name == "rest" ? 0.7 : -0.7) + 0.02 * sin(part * 30), y: 0.1)
                }
                remote.touched(p)
                try? await Task.sleep(for: .milliseconds(16))
            }
            remote.touched(nil)
        }
    }

    static func follow(_ remote: PlayerRemote) async {
        let a = CommandLine.arguments
        if a.contains("-finger") { listenForFingers(remote) }
        if a.contains("-trace") {
            Task {
                while !Task.isCancelled {
                    let e = remote.engine, t = e.timeline
                    print("TRACE \(e.state) wants \(e.wantsToPlay) at \(String(format: "%.1f", e.currentPosition)) buffered \(String(format: "%.1f", t.bufferedPosition)) scrub \(e.scrub != nil) problem \(remote.session.problem.map { "\($0)" } ?? "-") slow \(e.statistics?.bufferSeconds ?? -1)")
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
        guard a.contains("-panel") || a.contains("-shelf") || a.contains("-controls") else { return }
        for _ in 0..<100 { if remote.engine.hasPicture { break }; try? await Task.sleep(for: .milliseconds(200)) }
        try? await Task.sleep(for: .seconds(2))
        remote.holds = true
        remote.show()
        try? await Task.sleep(for: .milliseconds(700))
        if a.contains("-shelf") { remote.pull() }
        let known: [String: PlayerPanel] = ["subtitles": .subtitles, "second": .secondSubtitle, "style": .subtitleStyle, "font": .subtitleFont, "online": .onlineSubtitles, "translation": .translation, "audio": .audio, "speed": .speed, "list": .list,
                                            "channels": .channels, "danmaku": .danmaku, "danmakuStyle": .danmakuStyle, "danmakuSearch": .danmakuSearch, "danmakuServer": .danmakuServer, "more": .more, "sleep": .sleep, "information": .information, "disc": .discTitles, "fel": .fel, "shot": .shot]
        for p in (value("-panel") ?? "").split(separator: ":") { if let p = known[String(p)] { remote.open(p) }; try? await Task.sleep(for: .milliseconds(600)) }
    }
}
#endif
