import Foundation

/// How an entry of the history is shown, and what a tap does.
struct HistoryLook {
    let entry: API.HistoryEntry
    let raw: API.MediaItem
    let title: String, episode: String
    /// Where its picture may lie, the best place first.
    let pictures: [String]
    var image: String { pictures.first ?? "" }
    var others: [String] { Array(pictures.dropFirst()) }
    /// Nobody has a picture of it: it gets one out of the film.
    let wantsFrame: Bool
    /// The lettering on the picture, where that has none.
    let logo: String
    let progress: Double
    var isDone: Bool { progress > Continue.done }
    var rest: String { isDone ? L("history.watched") : entry.durationSec > 0 ? Clock.left(Int(entry.durationSec - entry.positionSec)) : L("history.played") }

    init(_ entry: API.HistoryEntry) {
        let model = AppModel.shared
        self.entry = entry
        raw = LibraryStore.shared.item(id: entry.mediaId, path: entry.path) ?? API.MediaItem(history: entry)
        let m = MetaStore.shared.slot(for: raw).meta, i = raw.dressed(with: m)
        let isEpisode = m?.kind == "tv" && (m?.episode ?? 0) > 0 && model.settings.showScrapedTitle
        title = isEpisode ? m!.title : i.shownTitle
        episode = isEpisode ? [i.episodeLabel, m!.episodeTitle].filter { !$0.isEmpty }.joined(separator: "  ") : ""
        progress = entry.durationSec > 0 ? min(1, entry.positionSec / entry.durationSec) : 0
        let own = entry.ownPictures
        logo = own.isEmpty ? m?.wideLogo ?? "" : ""
        let all = (own + [m?.stillUrl ?? "", i.backdropUrl, i.posterUrl]).filter { !$0.isEmpty }
        wantsFrame = all.isEmpty && !raw.isAudio
        pictures = wantsFrame ? [FilmFrames.shared.slot(for: raw).image].filter { !$0.isEmpty } : all
    }

    /// An item of a media server that is still there.
    var isServed: Bool { !entry.remoteId.isEmpty && AppModel.shared.server(entry.serverId)?.isMediaServer == true }

    /// A server's item plays through its server, which knows the place.
    func play(_ session: PlayerSession) {
        guard isServed else { session.play(file: raw); return }
        Task { do { session.play(try await Backend.shared.msItem(entry.serverId, id: entry.remoteId)) } catch { Toast.error(error.localizedDescription) } }
    }

    /// Its page on the server, with the server's people and episodes.
    func open(_ router: Router) {
        guard isServed else { router.push(.file(raw)); return }
        Task { do { router.push(.item(try await Backend.shared.msItem(entry.serverId, id: entry.remoteId))) } catch { Toast.error(error.localizedDescription) } }
    }
}

extension API.HistoryEntry {
    /// The media server's item it was: recorded, or read from its address
    /// (entries made before it was recorded).
    var itemID: String {
        if !remoteId.isEmpty { return remoteId }
        return path.firstMatch(of: /(?i)\/(?:Videos|Audio)\/([0-9a-f-]+)\//).map { String($0.1) } ?? ""
    }

    /// The pictures its media server may have of it. Whether it has them only
    /// asking tells: an episode has a still and mostly no backdrop.
    var ownPictures: [String] {
        guard !itemID.isEmpty, let s = AppModel.shared.server(serverId), s.isMediaServer else { return [] }
        return pictures(of: itemID, Self.kinds(s.protocol, isEpisode: title.contains(/\sS\d+E\d+$/)))
    }

    /// An episode without one has its show's; the server knows which show.
    func showPictures() async -> [String] {
        guard !ownPictures.isEmpty, let i = try? await Backend.shared.msItem(serverId, id: itemID), !i.seriesId.isEmpty else { return [] }
        return pictures(of: i.seriesId, Self.kinds("", isEpisode: false))
    }

    /// Emby and Jellyfin keep an episode's still as its Primary; Plex and
    /// 飞牛影视 as its Thumb, and give the show's poster for the other.
    private static func kinds(_ server: String, isEpisode: Bool) -> [String] {
        if !isEpisode { return ["Backdrop", "Thumb", "Primary"] }
        return ["Plex", ServerKind.feiniu].contains(server) ? ["Thumb", "Backdrop", "Primary"] : ["Primary", "Thumb", "Backdrop"]
    }

    private func pictures(of id: String, _ kinds: [String]) -> [String] {
        func part(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }
        return kinds.map { "\(AppModel.shared.gatewayBase)/proxy/image/\(part(serverId))/\(part(id))?type=\($0)&w=480" }
    }
}

/// The history by day.
enum HistoryDays {
    struct Day { var label: String; var entries: [API.HistoryEntry] }

    /// Today, yesterday, each day of the week, then by month.
    static func of(_ all: [API.HistoryEntry], now: Date = .now) -> [Day] {
        let cal = Calendar.current, locale = Language.shared.code.locale
        var out: [Day] = []
        for h in all.sorted(by: { $0.playedAt > $1.playedAt }) {
            let d = Date(timeIntervalSince1970: Double(h.playedAt) / 1000)
            let ago = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: now)).day ?? 0
            let label = switch ago {
            case ...0: L("history.today")
            case 1: L("history.yesterday")
            case 2..<7: d.formatted(.dateTime.weekday(.wide).locale(locale))
            default: d.formatted(cal.isDate(d, equalTo: now, toGranularity: .year) ? .dateTime.month(.wide).day().locale(locale) : .dateTime.year().month(.wide).locale(locale))
            }
            if out.last?.label == label { out[out.count - 1].entries.append(h) } else { out.append(Day(label: label, entries: [h])) }
        }
        return out
    }
}
