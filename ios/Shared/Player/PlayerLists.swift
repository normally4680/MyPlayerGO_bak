import CoreGraphics
import Foundation
import Observation
import PlayerEngine

extension PlayQueue {
    /// 剧集, or 文件 when they are only what lies in a folder.
    var listTitle: String { L(current?.isAudio == true ? "pl.queue" : items.contains { !$0.episodeLabel.isEmpty } ? "pl.episodes" : "detail.files") }
    /// Songs, and files nothing is known of: no column of empty frames.
    var isPlain: Bool { current?.isAudio == true || items.allSatisfy { $0.posterUrl.isEmpty } }
}

extension API.MediaItem {
    /// In a list of its own show the name of an episode, else its number.
    var listTitle: String { episodeLabel.isEmpty ? title : title == originalTitle || title.isEmpty ? episodeLabel : title }
    var listDetail: String { episodeLabel.isEmpty || title == originalTitle ? (durationSec > 0 ? PlayerText.time(Double(durationSec)) : "") : episodeLabel }
}

extension AppModel {
    /// How far one of a queue was seen; nothing when it was hardly begun or is over.
    func seen(_ i: API.MediaItem) -> Double {
        let p = i.progress > 0 ? i.progress : progress(of: i)
        return p > 0.02 && p < Continue.done ? p : 0
    }
}

extension DiscTitle {
    /// The engine numbers them in English.
    var listTitle: String { name.isEmpty || name.hasPrefix("Title ") ? "\(L("pl.discTitle")) \(id + 1)" : name }
}

extension PlayerSession {
    /// What the button of a part says: 跳过片头 …, or 下一集.
    var segmentTitle: String {
        guard let s = segment else { return "" }
        if segmentPlaysNext { return L("skip.next") }
        return L(["intro", "recap", "outro", "preview"].contains(s.kind) ? "skip.\(s.kind)" : "skip.intro")
    }
}

/// A picture of each chapter.
@Observable
final class ChapterStills {
    private(set) var stills: [Int: CGImage] = [:]
    @ObservationIgnored private var film = ""

    /// Fetches those that are missing, from where the film is outwards: those
    /// are seen first. Ends with the task it runs in.
    func fetch(_ e: any PlaybackEngine, film: String) async {
        if film != self.film { self.film = film; stills = [:] }
        guard e.thumbnails.isAvailable else { return }
        let all = e.chapters, now = e.chapter(at: e.timeline.position)?.id, at = all.firstIndex { $0.id == now } ?? 0
        for c in all.enumerated().sorted(by: { abs($0.offset - at) < abs($1.offset - at) }).map(\.element) where stills[c.id] == nil {
            // A chapter often starts black.
            if let s = await e.thumbnails.still(at: min(c.start + 4, (c.start + max(c.end, c.start)) / 2)) { withMotion(.fade) { stills[c.id] = s.image } }
            if Task.isCancelled { return }
        }
    }
}

/// 翻译字幕: what the state means in words.
extension SubtitleTranslation {
    static func name(_ code: String) -> String { languages.first { $0.0 == code }.map { L("subTrans.lang.\($0.1)") } ?? code }
    static func service(_ s: API.SubTransState) -> String { s.engine == "ai" ? (s.model.isEmpty ? L("subTrans.custom") : s.model) : L("subTrans.microsoft") }

    static func isBusy(_ s: API.SubTransState) -> Bool { s.phase == "reading" || s.phase == "translating" }
    /// What a translation needs comes once, at the first one.
    static var loading: Double? { Extensions.shared.progress[.subtitleTranslation] }
    static func part(_ s: API.SubTransState) -> Double { loading ?? (s.total > 0 ? Double(s.done) / Double(s.total) : 0) }

    static func note(_ s: API.SubTransState) -> (text: String, isError: Bool)? {
        if loading != nil { return (L("subTrans.preparing"), false) }
        switch s.phase {
        case "error": return (s.error, true)
        case "reading": return (L("subTrans.reading"), false)
        case "translating": return (L("subTrans.progress", ["done": s.done, "total": s.total]), false)
        case "done": return (L("subTrans.done"), false)
        default: return nil
        }
    }

    static func start() async throws -> API.SubTransState {
        try await Extensions.shared.need(.subtitleTranslation)
        return try await Backend.shared.subTransStart()
    }
}

/// 弹幕: what the state means in words.
extension API.DanmakuState {
    var isBusy: Bool { on && (phase == "matching" || phase == "loading") }
    var line: String {
        guard on else { return L("danmaku.off") }
        return switch phase {
        case "matching": L("danmaku.matching")
        case "loading": L("danmaku.loading")
        case "ready": L("danmaku.count", ["count": count])
        case "none": L("pl.danmaku.none")
        case "error": error
        default: ""
        }
    }
    /// What the comments belong to.
    var name: String { file.isEmpty ? [anime, episode].filter { !$0.isEmpty }.joined(separator: "  ") : (file as NSString).lastPathComponent }
}
