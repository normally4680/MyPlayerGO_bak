import Foundation
import Observation

/// 在线字幕: every source is asked at once; what is picked shows at once.
@Observable
final class OnlineSubtitles {
    struct Source: Identifiable, Equatable { var id: String; var ready: Bool; var on: Bool; var isBusy = false; var error: String? }

    var query = ""
    private(set) var sources: [Source] = []
    private(set) var found: [String: [API.SubfindResult]] = [:]
    private(set) var hasAnswer = false
    /// Being fetched, in use, kept.
    private(set) var working: String?
    private(set) var picked: String?
    private(set) var saved: Set<String> = []
    private(set) var note: (text: String, isError: Bool)?
    @ObservationIgnored private var film: API.OnlineSubFilm?
    @ObservationIgnored private var run = 0

    var rows: [API.SubfindResult] { found.values.joined().sorted { $0.score > $1.score } }
    var isBusy: Bool { sources.contains { $0.isBusy } }
    /// Those that wait for a key.
    var locked: [String] { sources.filter { !$0.ready }.map { Self.name($0.id) } }
    static func name(_ id: String) -> String { id == "xunlei" ? L("onlineSubs.xunlei") : id == "assrt" ? L("onlineSubs.assrt") : "OpenSubtitles" }

    #if DEBUG
    /// `-online-sample`: what the card looks like, without asking anybody.
    private func sample() {
        sources = [.init(id: "xunlei", ready: true, on: true), .init(id: "assrt", ready: false, on: false), .init(id: "opensubtitles", ready: true, on: true, error: "HTTP 503")]
        query = "庆余年 S01E01"
        found["xunlei"] = (0..<6).map { n in
            var r = API.SubfindResult()
            (r.id, r.source, r.ext, r.lang, r.best, r.score, r.durationSec) = ("s\(n)", "xunlei", n % 2 == 0 ? "ass" : "srt", n % 3 == 0 ? "zh" : "en", n == 0, Double(10 - n), n == 3 ? 0 : 2700)
            r.name = n == 1 ? "庆余年.Joy.of.Life.S01E01.2019.2160p.WEB-DL.H265.10bit.HDR.DDP5.1-一个长得放不下的发布组名字.简体&English" : "庆余年.S01E01.1080p.WEB-DL.H265.AAC.\(n)"
            return r
        }
        picked = "s0"; hasAnswer = true
    }
    #endif

    func start() async {
        #if DEBUG
        if CommandLine.arguments.contains("-online-sample") { sample(); return }
        #endif
        do {
            film = try await Backend.shared.onlineSubPlaying()
            sources = try await Backend.shared.onlineSubSources().map { Source(id: $0.id, ready: $0.ready, on: $0.on) }
            search()
        } catch { say(error.localizedDescription, isError: true); hasAnswer = true }
    }

    func search() {
        run += 1
        found = [:]; hasAnswer = false
        let on = sources.filter { $0.on && $0.ready }
        for s in on { ask(s.id) }
        if on.isEmpty { hasAnswer = true }
    }

    private func ask(_ id: String) {
        guard let film, let i = sources.firstIndex(where: { $0.id == id }) else { return }
        let mine = run
        withMotion(.quick) { sources[i].isBusy = true; sources[i].error = nil }
        Task {
            do {
                let r = try await Backend.shared.onlineSubSearch(film, query: query.trimmingCharacters(in: .whitespaces), src: id)
                guard mine == run else { return }
                if query.isEmpty { query = r.query }
                withMotion(.layout) { found[id] = r.list; hasAnswer = true }
            } catch {
                guard mine == run else { return }
                withMotion(.layout) { hasAnswer = true; if let i = sources.firstIndex(where: { $0.id == id }) { sources[i].error = error.localizedDescription } }
            }
            if let i = sources.firstIndex(where: { $0.id == id }) { withMotion(.quick) { sources[i].isBusy = false } }
        }
    }

    func toggle(_ s: Source) {
        guard let i = sources.firstIndex(where: { $0.id == s.id }) else { return }
        let on = !s.on
        withMotion(.quick) { sources[i].on = on; sources[i].error = nil; if !on { found[s.id] = nil } }
        Task { try? await Backend.shared.onlineSubSetSource(s.id, on: on) }
        if on { ask(s.id) }
    }

    func apply(_ r: API.SubfindResult, save: Bool) {
        guard working == nil else { return }
        withMotion(.quick) { working = r.id }
        Task {
            do {
                let to = try await Backend.shared.onlineSubApply(r.id, save: save)
                Haptics.success()
                withMotion(.layout) { picked = r.id; if save { saved.insert(r.id) } }
                say(save ? L(to.place == "beside" ? "onlineSubs.savedBeside" : "onlineSubs.savedApp") : L("onlineSubs.inUse"), isError: false)
            } catch { say(error.localizedDescription, isError: true) }
            withMotion(.quick) { working = nil }
        }
    }

    private func say(_ text: String, isError: Bool) {
        withMotion(.layout) { note = (text, isError) }
        Task {
            try? await Task.sleep(for: .seconds(isError ? 5 : 2.5))
            if note?.text == text { withMotion(.layout) { note = nil } }
        }
    }
}
