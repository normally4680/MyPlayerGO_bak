import Foundation
import Observation

/// 日历: the week's anime. The backend reads and keeps it; here it is there at
/// once when the page is opened again.
@Observable
final class CalendarStore {
    static let shared = CalendarStore()

    private(set) var items: [API.CalendarItem] = []
    /// When it was read; 0: not yet.
    private(set) var at = 0
    private(set) var isLoading = false
    private(set) var error = ""
    /// Somebody is signed in to Bangumi: 在看 is known.
    private(set) var isSignedIn = false
    /// The big pictures, as they come.
    private(set) var arts: [Int: API.CalendarArt] = [:]
    @ObservationIgnored private var asked = Set<Int>()

    private init() {
        Task { [weak self] in for await s in Backend.shared.events(API.Events.calendar) { self?.take(s) } }
        // What is watched is the account's.
        Task { [weak self] in for await _ in Backend.shared.events(API.Events.accountSwitched) { if self?.at != 0 { await self?.load() } } }
    }

    private func take(_ s: API.CalendarState) {
        withMotion(.layout) {
            if items != s.items { items = s.items }
            (at, isLoading, error, isSignedIn) = (s.at, s.loading, s.error, s.signedIn)
        }
    }

    /// What is known, at once; what is old is read again and follows.
    func load() async { do { take(try await Backend.shared.calendarState()) } catch { withMotion(.layout) { self.error = error.localizedDescription } } }

    func refresh() async {
        do { take(try await Backend.shared.calendarRefresh()) } catch { withMotion(.layout) { self.error = error.localizedDescription }; return }
        // The pull holds until it is there.
        for _ in 0..<120 where isLoading { try? await Task.sleep(for: .milliseconds(250)) }
    }

    /// A slow one is left out of the answer and asked for again.
    func wantArt(_ ids: [Int]) async {
        for round in 0..<6 {
            let want = ids.filter { arts[$0] == nil && !asked.contains($0) }
            guard !want.isEmpty, !Task.isCancelled else { return }
            if round > 0 { try? await Task.sleep(for: .seconds(4)); if Task.isCancelled { return } }
            asked.formUnion(want)
            let got = (try? await Backend.shared.calendarArt(want)) ?? []
            withMotion(.fade) { for a in got { arts[a.id] = a } }
            asked.subtract(want)
        }
    }

    /// The week's of the regions wanted (显示范围), or only what is watched.
    func shown(mine: Bool = false) -> [API.CalendarItem] {
        mine ? items.filter(\.watching) : CalendarWeek.inRange(items, without: AppModel.shared.settings.calendarHide)
    }

    /// Today's, in the order of time.
    var today: [API.CalendarItem] {
        let day = CalendarWeek.weekday(.now)
        return CalendarWeek.sorted(shown().filter { $0.weekday == day })
    }
}

/// Days and times.
enum CalendarWeek {
    struct Day: Identifiable, Hashable {
        /// 1 (Monday) to 7.
        let id: Int
        let date: Date
        let isToday: Bool
        var number: String { String(Calendar.current.component(.day, from: date)) }
        /// 周一
        var short: String { isToday ? L("calendar.today") : date.formatted(.dateTime.weekday(.abbreviated).locale(Language.shared.code.locale)) }
        var long: String { date.formatted(.dateTime.weekday(.wide).locale(Language.shared.code.locale)) }
        var month: String { date.formatted(.dateTime.year().month(.wide).locale(Language.shared.code.locale)) }
    }

    static func weekday(_ d: Date) -> Int { (Calendar(identifier: .gregorian).component(.weekday, from: d) + 5) % 7 + 1 }

    /// This week, Monday first.
    static func days(_ now: Date = .now) -> [Day] {
        let c = Calendar.current, today = weekday(now), start = c.startOfDay(for: now)
        return (1...7).map { n in Day(id: n, date: c.date(byAdding: .day, value: n - today, to: start) ?? now, isToday: n == today) }
    }

    // MARK: Where shows are from

    static let regions = ["jp", "cn", "west", "other"]

    /// One that is watched always stays. All of them hidden is no choice
    /// anybody made: then none is.
    static func inRange(_ l: [API.CalendarItem], without hidden: [String]) -> [API.CalendarItem] {
        if hidden.isEmpty || regions.allSatisfy(hidden.contains) { return l }
        return l.filter { $0.watching || !hidden.contains($0.region.isEmpty ? "other" : $0.region) }
    }

    /// The hidden regions after a switch of one; the last one shown stays.
    static func toggled(_ region: String, in hidden: [String]) -> [String] {
        if hidden.contains(region) { return hidden.filter { $0 != region } }
        return isLast(region, in: hidden) ? hidden : hidden + [region]
    }

    static func isLast(_ region: String, in hidden: [String]) -> Bool { regions.allSatisfy { $0 == region || hidden.contains($0) } && !hidden.contains(region) }

    // MARK: The order of a day

    /// By time; those without one last, the most watched first.
    static func sorted(_ l: [API.CalendarItem]) -> [API.CalendarItem] {
        l.sorted { a, b in
            let x = a.at > 0 ? a.at : .max, y = b.at > 0 ? b.at : .max
            return x != y ? x < y : a.doing != b.doing ? a.doing > b.doing : a.id < b.id
        }
    }

    struct Part: Identifiable { let id: String, items: [API.CalendarItem] }

    /// Today what comes and what was, any other day as one; those without a time last.
    /// `byTime`: all of it in one, in which nothing moves as the day goes on.
    static func parts(_ l: [API.CalendarItem], isToday: Bool, byTime: Bool = false, now: Date = .now) -> [Part] {
        if byTime { return l.isEmpty ? [] : [Part(id: "all", items: sorted(l))] }
        let by = Dictionary(grouping: sorted(l)) { i in i.at <= 0 ? "unknown" : !isToday ? "day" : i.at > now.ms ? "next" : "aired" }
        return ["next", "aired", "day", "unknown"].compactMap { k in by[k].map { Part(id: k, items: $0) } }
    }

    /// For the big picture: one's own first, then the most watched.
    static func picks(_ l: [API.CalendarItem], _ most: Int = 5) -> [API.CalendarItem] {
        Array(l.filter { $0.tmdbId > 0 }.sorted { a, b in a.watching != b.watching ? a.watching : a.doing > b.doing }.prefix(most))
    }
}

extension API.CalendarItem {
    var clock: String { at > 0 ? LiveTime.clock(at) : "" }
    /// Which episode it is, else how many there are.
    var part: String { ep > 0 ? L("calendar.epN", ["n": ep]) : eps > 0 ? L("calendar.epsTotal", ["n": eps]) : "" }
    /// How much of it one has seen, 0 to 1.
    var share: Double { let all = eps > 0 ? eps : ep; return watching && all > 0 ? min(1, Double(seen) / Double(all)) : 0 }
    /// 每周五 23:00
    var airs: String {
        let c = Calendar(identifier: .gregorian), d = c.date(from: DateComponents(year: 2024, month: 1, day: max(1, weekday))) ?? .now
        let day = d.formatted(.dateTime.weekday(.wide).locale(Language.shared.code.locale))
        let said = Language.shared.code.rawValue.hasPrefix("en") ? day + "s" : day.replacingOccurrences(of: "星期", with: "周")
        return at > 0 ? L("calendar.airs", ["day": said, "time": clock]) : L("calendar.airsDay", ["day": said])
    }
}

/// A show of the calendar opened: its texts and episodes, and one place to
/// play it from. An episode that place lacks plays from one that has it.
@Observable
final class AiringModel {
    let item: API.CalendarItem
    private(set) var show: API.CalendarShow?
    private(set) var error = ""
    /// The place chosen by hand; "": the one used last.
    var picked = ""

    init(_ i: API.CalendarItem) { item = i }

    var art: API.CalendarArt? { show?.art ?? CalendarStore.shared.arts[item.id] }
    var poster: String { show.map(\.posterUrl).flatMap { $0.isEmpty ? nil : $0 } ?? item.coverUrl }
    var isLooking: Bool { show?.looking ?? true }
    var sources: [API.CalendarSource] { show?.sources ?? [] }
    var source: API.CalendarSource? { sources.first { $0.key == picked } ?? sources.first }
    var episodes: [API.CalendarEpisode] { show?.episodes ?? [] }

    static func name(_ s: API.CalendarSource) -> String { s.kind == "local" ? L("calendar.local") : s.name }

    /// Where an episode plays from.
    func source(of ep: Int) -> API.CalendarSource? {
        let k = String(ep)
        if let s = source, s.episodes[k] != nil { return s }
        return sources.first { $0.episodes[k] != nil }
    }

    /// The one to go on with: left half-way, else the first not seen, else the last there is.
    var next: API.CalendarEpisode? {
        let there = episodes.filter { source(of: $0.ep) != nil }
        return there.first { !$0.seen && $0.progress > 0.02 } ?? there.first { !$0.seen } ?? there.last
    }

    /// Reads it, and follows what comes later: other places, what was played.
    func follow() async {
        await read()
        await withTaskGroup(of: Void.self) { g in
            g.addTask { [weak self, id = item.id] in for await s in Backend.shared.events(API.Events.calendarShow) where s.id == id { await self?.take(s) } }
            g.addTask { [weak self] in for await _ in Backend.shared.events(API.Events.historyUpdated) { await self?.again() } }
            g.addTask { [weak self] in for await _ in Backend.shared.events(API.Events.watchedUpdated) { await self?.again() } }
        }
    }

    private func take(_ s: API.CalendarShow) { if show != s { withMotion(.layout) { show = s; error = "" } } }
    func read() async { do { take(try await Backend.shared.calendarShow(item.id)) } catch { withMotion(.layout) { self.error = error.localizedDescription } } }

    /// Playing writes the history every few seconds.
    @ObservationIgnored private var soon: Task<Void, Never>?
    private func again() {
        soon?.cancel()
        soon = Task { try? await Task.sleep(for: .milliseconds(600)); if !Task.isCancelled { await read() } }
    }

    func play(_ e: API.CalendarEpisode, _ session: PlayerSession) {
        guard var i = source(of: e.ep)?.episodes[String(e.ep)] else { return }
        let all = episodes.compactMap { x in source(of: x.ep)?.episodes[String(x.ep)] }
        // The place goes with the episode, not with the file: another source goes
        // on where the last one stopped.
        var at: Double?
        if !e.seen, e.progress > i.progress + 0.005 {
            let length = i.durationSec > 0 ? i.durationSec : e.runtimeMin * 60
            if length > 0 { at = (e.progress * Double(length)).rounded(.down) }
            i.progress = e.progress
        }
        session.play(i, in: all, at: at)
    }

    /// The day an episode airs: said as such while it is to come.
    static func day(_ e: API.CalendarEpisode) -> String {
        guard !e.air.isEmpty, let d = try? Date(e.air, strategy: .iso8601.year().month().day()) else { return "" }
        // The day as it is written, whatever the zone.
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .gmt
        let p = c.dateComponents([.year, .month, .day], from: d), here = Calendar.current.date(from: p) ?? d
        let said = here.formatted(.dateTime.month(.wide).day().locale(Language.shared.code.locale))
        return here > .now ? L("calendar.willAir", ["date": said]) : said
    }

    /// What stands below an episode's title.
    func facts(_ e: API.CalendarEpisode) -> [String] {
        let from = source(of: e.ep)
        return [Self.day(e), Clock.runtime(e.runtimeMin * 60), from != nil && from?.key != source?.key ? L("calendar.via", ["name": Self.name(from!)]) : ""].filter { !$0.isEmpty }
    }
}
