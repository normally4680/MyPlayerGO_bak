import Foundation

/// How an entry of the history is shown, and what a tap does.
struct HistoryLook {
    let entry: API.HistoryEntry
    let raw: API.MediaItem
    let title: String, episode: String, image: String
    /// The lettering on `image`, where that has none.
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
        title = isEpisode ? m!.title : i.title
        episode = isEpisode ? [i.episodeLabel, m!.episodeTitle].filter { !$0.isEmpty }.joined(separator: "  ") : ""
        progress = entry.durationSec > 0 ? min(1, entry.positionSec / entry.durationSec) : 0
        // The server's own picture of an item it played.
        var served = ""
        if !entry.remoteId.isEmpty, model.server(entry.serverId)?.isMediaServer == true {
            func part(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }
            served = "\(model.gatewayBase)/proxy/image/\(part(entry.serverId))/\(part(entry.remoteId))?type=Backdrop&w=480"
        }
        logo = served.isEmpty ? m?.wideLogo ?? "" : ""
        image = [served, m?.stillUrl ?? "", i.backdropUrl, i.posterUrl].first { !$0.isEmpty } ?? ""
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
