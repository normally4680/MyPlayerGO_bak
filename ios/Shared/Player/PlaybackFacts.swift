import Foundation
import PlayerEngine

/// What a film is and what really happens while it plays, line by line; the
/// apps only lay it out.
enum PlaybackFacts {
    struct Line: Identifiable, Equatable {
        var label: String, value: String
        var warns: Bool
        var id: String { label + value }
        init(key: String, value: String, warns: Bool = false) { self.init(name: L(key), value: value, warns: warns) }
        init(name: String, value: String, warns: Bool = false) { (label, self.value, self.warns) = (name, value, warns) }
    }
    struct Group: Identifiable { var id: Int; var title: String; var lines: [Line] }

    // MARK: The film

    static func media(_ d: MediaDetails, rates: API.FileRates?, path: String?) -> [Group] {
        var all: [(String, [Line])] = []
        if let v = d.video { all.append((L("player.stats.secPicture"), picture(v, rates))) }
        for (i, t) in d.audio.enumerated() {
            let rate = rates?.audio.indices.contains(i) == true ? rates!.audio[i] : 0
            all.append((d.audio.count > 1 ? "\(L("player.info.audio")) \(i + 1)" : L("player.info.audio"), audio(t, rate: rate)))
        }
        if !d.subtitles.isEmpty {
            all.append((L("player.cards.subtitle"), d.subtitles.map { Line(name: PlayerText.name($0), value: PlayerText.details($0).joined(separator: "  ")) }))
        }
        all.append((L("player.stats.file"), file(d, path)))
        return all.enumerated().map { Group(id: $0.offset, title: $0.element.0, lines: $0.element.1) }
    }

    private static func picture(_ v: VideoDetails, _ rates: API.FileRates?) -> [Line] {
        var l = [Line(key: "player.info.resolution", value: "\(v.width) × \(v.height)")]
        if let f = v.frameRate, f > 0 { l.append(.init(key: "player.info.fps", value: String(format: "%.3f fps", f))) }
        l.append(.init(key: "player.info.videoCodec", value: [PlaybackText.name(v.codec), v.profile ?? ""].filter { !$0.isEmpty }.joined(separator: "  ")))
        if let rates, rates.video > 0 { l.append(.init(key: "player.info.videoBitrate", value: rates.videoAbout ? L("player.info.about", ["val": PlayerText.bits(rates.video)]) : PlayerText.bits(rates.video))) }
        else if v.bitrate > 0 { l.append(.init(key: "player.info.videoBitrate", value: PlayerText.bits(Double(v.bitrate)))) }
        l.append(.init(key: "player.info.dynamicRange", value: PlayerText.range(v)))
        l.append(.init(key: "player.info.gamut", value: PlayerText.color(v.primaries) ?? L("player.info.untagged")))
        l.append(.init(key: "player.info.transfer", value: PlayerText.color(v.transfer) ?? L("player.info.untagged")))
        if let b = v.bitDepth { l.append(.init(key: "pl.info.bitDepth", value: "\(b) bit")) }
        if let s = v.scan { l.append(.init(key: "pl.info.scan", value: L(s == .interlaced ? "pl.info.interlaced" : "pl.info.progressive"))) }
        return l
    }

    private static func audio(_ t: AudioTrack, rate: Double) -> [Line] {
        var l = [Line(key: "pl.info.track", value: [PlayerText.name(t), t.title.isEmpty ? "" : PlayerText.language(t.language) ?? ""].filter { !$0.isEmpty }.joined(separator: "  "))]
        l.append(.init(key: "player.stats.codec", value: PlaybackText.audio(t)))
        l.append(.init(key: "pl.info.channels", value: PlaybackText.channels(t.channels, layout: t.layout)))
        if t.sampleRate > 0 { l.append(.init(key: "pl.info.sampleRate", value: String(format: "%g kHz", Double(t.sampleRate) / 1000) + (t.bitDepth > 0 ? "  \(t.bitDepth) bit" : ""))) }
        let r = rate > 0 ? rate : Double(t.bitrate)
        if r > 0 { l.append(.init(key: "player.info.audioBitrate", value: PlayerText.bits(r))) }
        return l
    }

    private static func file(_ d: MediaDetails, _ path: String?) -> [Line] {
        var l: [Line] = []
        if let c = d.container { l.append(.init(key: "pl.info.container", value: PlayerText.name(c))) }
        if d.duration > 0 { l.append(.init(key: "pl.info.duration", value: PlayerText.time(d.duration))) }
        if let s = d.fileSize, s > 0 { l.append(.init(key: "detail.size", value: PlayerText.size(s))) }
        if let b = d.bitrate, b > 0 { l.append(.init(key: "pl.info.bitrate", value: PlayerText.bits(Double(b)))) }
        if let path, !path.isEmpty { l.append(.init(key: "detail.path", value: path.removingPercentEncoding ?? path)) }
        return l
    }

    // MARK: While it plays

    /// Never more than the engine knows.
    static func statistics(_ session: PlayerSession) -> [Line] {
        let e = session.engine, s = e.statistics, d = e.details
        var l: [Line] = []
        if let v = d?.video {
            l.append(.init(key: "player.stats.resolution", value: "\(v.width) × \(v.height)" + (v.frameRate.map { String(format: "  %.3f fps", $0) } ?? "")))
            l.append(.init(key: "player.stats.codec", value: [PlaybackText.name(v.codec), v.profile ?? ""].filter { !$0.isEmpty }.joined(separator: "  ")))
            l.append(.init(key: "player.stats.dynamicRange", value: range(v, s)))
        }
        if let s {
            l.append(.init(key: "pl.stat.path", value: L("pl.stat.\(s.path.rawValue)")))
            if d?.video != nil, s.videoDecoder != .unknown {
                l.append(.init(key: "player.stats.decode", value: [L(s.videoDecoder == .hardware ? "pl.stat.hardware" : "pl.stat.softwareDecoder"), name(s.videoDecoderName)].filter { !$0.isEmpty }.joined(separator: "  ")))
            }
            if let f = s.framesPerSecond { l.append(.init(key: "player.stats.liveFps", value: String(format: "%.1f fps", f))) }
            if let n = s.droppedFrames { l.append(.init(key: "pl.stat.dropped", value: "\(n)", warns: n > 0)) }
        }
        if let a = d?.audio.first(where: { $0.id == e.selectedAudioTrack }) {
            l.append(.init(key: "player.stats.secAudio", value: "\(PlaybackText.audio(a))  \(PlaybackText.channels(a.channels, layout: a.layout))"))
            if let s, let o = output(s.audio) { l.append(.init(key: "pl.stat.output", value: o, warns: s.audio == .unplayable)) }
        }
        if let s {
            if let b = s.bitrate ?? s.averageBitrate {
                let average = s.averageBitrate.map { "  " + L("player.info.avg", ["val": String(format: "%.1f Mbps", $0)]) } ?? ""
                l.append(.init(key: s.bitrate == nil ? "pl.stat.average" : "pl.stat.bitrate", value: String(format: "%.1f Mbps", b) + (s.bitrate == nil ? "" : average)))
            }
            if let b = s.bufferSeconds { l.append(.init(key: "player.stats.cache", value: L("player.delay.seconds", ["sec": String(format: "%.0f", b)]) + (s.cacheBytes.map { $0 > 0 ? "  " + PlayerText.size($0) : "" } ?? ""))) }
            l.append(.init(key: "player.stats.readSpeed", value: session.networkSpeed > 0 || s.networkThroughput == nil ? PlayerText.network(session.networkSpeed) : String(format: "%.0f Mbps", s.networkThroughput!)))
            if let m = s.memoryMB { l.append(.init(key: "pl.stat.memory", value: "\(m) MB")) }
        }
        return l
    }

    /// Without the decoder's own "(HW)": whether it is one is said before it.
    private static func name(_ s: String?) -> String { (s ?? "").replacingOccurrences(of: #" \((HW|SW)\)"#, with: "", options: .regularExpression) }

    /// 「Dolby Vision Profile 7 FEL，曲线折叠，以 Profile 8.1 播放」.
    private static func range(_ v: VideoDetails, _ s: PlaybackStatistics?) -> String {
        if let p = s?.profile7 {
            let what = PlaybackText.profile7(p)
            return "Dolby Vision Profile 7" + (what.hasPrefix("FEL") || what.hasPrefix("MEL") ? " " : L("common.commaSep")) + what
        }
        let own = PlaybackText.dynamicRange(v)
        guard let s, s.presentedRange != v.dynamicRange else { return own }
        let name = switch s.presentedRange { case .sdr: "SDR"; case .hdr10: "HDR10"; case .hdr10Plus: "HDR10+"; case .hlg: "HLG"; case .dolbyVision: "Dolby Vision" }
        return own + L("player.stats.rangeOut", ["out": name])
    }

    private static func output(_ a: PlaybackStatistics.Audio) -> String? {
        switch a {
        case .none: nil
        case .passthrough: L("pl.stat.passthrough")
        case .converted(let c): c.map { L("pl.stat.converted", ["codec": PlaybackText.name($0)]) } ?? L("pl.stat.convertedUnknown")
        case .decoded: L("pl.stat.decoded")
        case .system: L("pl.stat.system")
        case .unplayable: L("pl.stat.unplayable")
        }
    }

    // MARK: A song

    /// "FLAC  24 bit  96 kHz".
    static func song(_ engine: any PlaybackEngine, _ info: API.MusicInfo) -> String {
        guard let t = engine.audioTracks.first(where: { $0.id == engine.selectedAudioTrack }) ?? engine.audioTracks.first else { return " " }
        let rate = info.sampleRate > 0 ? info.sampleRate : t.sampleRate, bits = info.bitDepth > 0 ? info.bitDepth : t.bitDepth
        return [PlaybackText.name(t.codec), bits > 0 ? "\(bits) bit" : "", rate > 0 ? String(format: "%g kHz", Double(rate) / 1000) : "", t.channels > 2 ? PlaybackText.channels(t.channels, layout: t.layout) : ""]
            .filter { !$0.isEmpty }.joined(separator: "  ")
    }
}
