import Foundation

/// Whose media information is asked for, without playing it.
enum MediaInfoTarget: Hashable {
    case file(API.MediaItem)
    /// `version`: the one its page shows, "" for the first.
    case item(API.MSItem, version: String = "")
}

/// What a file is made of: every track with all that is known of it, and four
/// lines that say the most of it.
struct MediaInfo {
    struct Card: Identifiable { var id: String, title: String, tag = "", rows: [(String, String)] }
    /// One line: what counts most, the rest smaller below, how many there are.
    struct Line: Identifiable { var id: String, icon: IconName, label: String, main: String, more: [String] = [], count = 0 }
    let name: String
    var cards: [Card]
    var lines: [Line] = []

    init(source: API.MSSource) {
        name = source.path.split { $0 == "/" || $0 == "\\" }.last.map(String.init) ?? source.name
        func all(_ type: String) -> [(offset: Int, element: API.MSStream)] { Array(source.streams.filter { $0.type == type }.enumerated()) }
        cards = [Card(id: "file", title: L("detail.fileInfo"), rows: [(L("detail.container"), MediaNames.container(source.container)), (L("detail.size"), source.size > 0 ? Bytes.text(source.size) : ""), (L("ms.streamBitrate"), source.bitrate > 0 ? MediaNames.rate(source.bitrate) : "")])]
        cards += all("Video").map { Card(id: "video\($0.offset)", title: L("ms.streamVideo"), rows: Self.picture($0.element)) }
        cards += all("Audio").map { Card(id: "audio\($0.offset)", title: MediaNames.track($0.element), tag: $0.element.isDefault ? L("media.flagDefault") : "", rows: Self.sound($0.element)) }
        let subs = all("Subtitle").map(\.element), sounds = all("Audio").map(\.element)
        if !subs.isEmpty { cards.append(Card(id: "subtitles", title: L("ms.subtitlesCount", ["count": subs.count]), rows: subs.map { (MediaNames.track($0), MediaNames.trackDetail($0)) })) }
        if let v = all("Video").first?.element {
            lines.append(.init(id: "video", icon: .film, label: L("ms.streamVideo"), main: [v.width > 0 ? "\(v.width) × \(v.height)" : "", Self.short(MediaNames.range(v))].filter { !$0.isEmpty }.joined(separator: "  "),
                               more: [Self.short(MediaNames.video(v.codec, profile: "")), v.bitDepth > 0 ? "\(v.bitDepth) bit" : "", v.frameRate > 0 ? String(format: "%g fps", v.frameRate) : "", v.bitRate > 0 ? MediaNames.rate(v.bitRate) : ""]))
        }
        lines += Self.sounds(sounds.map { (MediaNames.track($0), Self.short(MediaNames.audio($0)), Self.short(MediaNames.channels($0.channels, layout: $0.channelLayout)), $0.isDefault) })
        lines += Self.words(subs.map { PlayerText.language($0.language) ?? MediaNames.track($0) })
        lines.append(Self.file(MediaNames.container(source.container), source.size, 0, source.bitrate))
    }

    /// "HEVC (H.265)" is HEVC where there is little room.
    static func short(_ s: String) -> String { String(s.prefix { $0 != "(" && $0 != "（" }).trimmingCharacters(in: .whitespaces) }

    static func sounds(_ all: [(name: String, codec: String, channels: String, isDefault: Bool)]) -> [Line] {
        guard let first = all.first(where: \.isDefault) ?? all.first else { return [] }
        var seen: Set = [first.name], others: [String] = []
        for t in all where seen.insert(t.name).inserted { others.append(t.name) }
        return [.init(id: "audio", icon: .audioLines, label: L("detail.audio"), main: [first.codec, first.channels].filter { !$0.isEmpty }.joined(separator: "  "), more: [first.name] + some(others, 2), count: all.count)]
    }

    /// Subtitles by their languages, each once.
    static func words(_ all: [String]) -> [Line] {
        guard !all.isEmpty else { return [] }
        var seen = Set<String>()
        let names = all.filter { seen.insert($0).inserted }
        return [.init(id: "subtitles", icon: .subtitles, label: L("detail.subtitles"), main: names.prefix(2).joined(separator: "  "), more: some(Array(names.dropFirst(2)), 4), count: all.count)]
    }

    static func file(_ container: String, _ size: Int, _ length: Double, _ rate: Int) -> Line {
        .init(id: "file", icon: .fileVideo, label: L("detail.fileInfo"), main: [size > 0 ? Bytes.text(size) : "", rate > 0 ? MediaNames.rate(rate) : ""].filter { !$0.isEmpty }.joined(separator: "  "),
              more: [container, length > 0 ? PlayerText.time(length) : ""])
    }

    private static func some(_ l: [String], _ n: Int) -> [String] { l.count > n + 1 ? l.prefix(n) + ["+\(l.count - n)"] : l }

    private static func picture(_ s: API.MSStream) -> [(String, String)] {
        [(L("ms.streamCodec"), MediaNames.video(s.codec, profile: s.profile)),
         (L("ms.streamRes"), s.width > 0 ? "\(s.width) × \(s.height)" : ""),
         (L("ms.streamRange"), MediaNames.range(s)),
         (L("ms.streamAspect"), Feature.ratio(s.width, s.height)?.label ?? "16:9"),
         (L("ms.streamBitDepth"), s.bitDepth > 0 ? "\(s.bitDepth) bit" : ""),
         (L("ms.streamGamut"), s.colorPrimaries.isEmpty ? "" : MediaNames.gamut(s.colorPrimaries)),
         (L("ms.streamFps"), s.frameRate > 0 ? String(format: "%g fps", s.frameRate) : ""),
         (L("ms.streamBitrate"), s.bitRate > 0 ? MediaNames.rate(s.bitRate) : "")]
    }

    private static func sound(_ s: API.MSStream) -> [(String, String)] {
        [(L("ms.streamCodec"), MediaNames.audio(s)), (L("ms.streamChannels"), MediaNames.channels(s.channels, layout: s.channelLayout)),
         (L("ms.streamSampleRate"), s.sampleRate > 0 ? String(format: "%g kHz", Double(s.sampleRate) / 1000) : ""),
         (L("ms.streamBitrate"), s.bitRate > 0 ? MediaNames.rate(s.bitRate) : "")]
    }
}
