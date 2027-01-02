import SwiftUI

struct DanmakuPanel: View {
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session
    @State private var state = API.DanmakuState()
    @State private var hasState = false
    @State private var refused: String?

    var body: some View {
        PanelToggle(title: L("danmaku.title"), isOn: state.on) { on in run { try await Backend.shared.danmakuSetOn(on) } }.accessibilityIdentifier("player.danmaku.on")
            .task {
                if let s = try? await Backend.shared.danmakuGet() { state = s }
                hasState = true
                // `onChange` misses the last of two changes within a frame.
                var known = session.danmaku
                for await s in Observations({ session.danmaku }) where s != known { known = s; withMotion(.layout) { state = s } }
            }
        if state.server || !state.file.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: state.name.isEmpty ? L("danmaku.noMatch") : state.name).font(.tvCard).foregroundStyle(.white).lineLimit(2).padding(.horizontal, 24).padding(.top, 8)
                PanelNote(text: state.line, isError: state.phase == "error" && state.on, isBusy: state.isBusy)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine).accessibilityIdentifier("player.danmaku.state")
        }
        if let refused { PanelNote(text: refused, isError: true) }
        if state.server {
            PanelStepper(title: L("player.delay.label"), value: Double(state.offsetMs) / 1000, range: -600...600, step: 0.5, text: { L("player.delay.seconds", ["sec": PlayerText.signed($0)]) }) { s in
                state.offsetMs = Int(s * 1000)
                run { try await Backend.shared.danmakuSetOffset(Int(s * 1000)) }
            }
            PanelLine()
            PanelLink(title: L("danmaku.change"), to: .danmakuSearch).accessibilityIdentifier("player.danmaku.change")
            if state.on { PanelRow(title: L("danmaku.reload")) { run { try await Backend.shared.danmakuReload() } } }
        }
        if state.server || !state.file.isEmpty { PanelLink(title: L("danmaku.style"), to: .danmakuStyle).accessibilityIdentifier("player.danmaku.style") }
        if hasState { PanelLink(title: L("danmaku.server"), value: state.server ? "" : L("danmaku.add"), to: .danmakuServer).accessibilityIdentifier("player.danmaku.server") }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        refused = nil
        Task { do { try await work() } catch { withMotion(.layout) { refused = error.localizedDescription } } }
    }
}

struct DanmakuServerPanel: View {
    let remote: PlayerRemote
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var isBusy = false
    @State private var error: String?
    var body: some View {
        PanelField(prompt: "http://192.168.1.10:9321/token", text: $address, isAddress: true) {}
            .onAppear { if address.isEmpty { address = model.settings.danmakuServer } }.accessibilityIdentifier("player.danmaku.address")
        PanelRow(title: L("danmaku.connect")) { save() }.disabled(isBusy || address.isEmpty).accessibilityIdentifier("player.danmaku.connect")
        if isBusy { PanelNote(text: L("player.loading"), isBusy: true) }
        if let error { PanelNote(text: error, isError: true) }
    }
    private func save() {
        isBusy = true; error = nil
        Task {
            do { try await Backend.shared.danmakuSetServer(address.trimmingCharacters(in: .whitespaces)); remote.closePanel() } catch { withMotion(.layout) { self.error = error.localizedDescription } }
            isBusy = false
        }
    }
}

struct DanmakuStylePanel: View {
    @Environment(PlayerSession.self) private var session
    @AppStorage("danmakuDensity") private var density = 100
    @State private var style = API.DanmakuStyle()
    @State private var saving: Task<Void, Never>?

    var body: some View {
        stepper("danmaku.size", \.size, 50...200, 100).onAppear { style = session.danmaku.style }
        stepper("danmaku.opacity", \.opacity, 10...100, 80)
        stepper("danmaku.speed", \.speed, 50...200, 100)
        PanelStepper(title: L("pl.danmaku.density"), value: Double(density), range: 10...100, step: 10, home: 100, text: { "\(Int($0))%" }) { density = Int($0) }
        PanelStepper(title: L("danmaku.area"), value: Double(style.area == 0 ? 50 : style.area), range: 25...100, step: 25, home: 50, text: { [25: "1/4", 50: L("danmaku.half"), 75: "3/4"][Int($0)] ?? L("danmaku.full") }) { style.area = Int($0); save() }
        PanelLine()
        PanelToggle(title: L("danmaku.scroll"), isOn: !style.hideScroll) { style.hideScroll = !$0; save() }
        PanelToggle(title: L("danmaku.top"), isOn: !style.hideTop) { style.hideTop = !$0; save() }
        PanelToggle(title: L("danmaku.bottom"), isOn: !style.hideBottom) { style.hideBottom = !$0; save() }
    }

    private func stepper(_ key: String, _ path: WritableKeyPath<API.DanmakuStyle, Int>, _ range: ClosedRange<Double>, _ home: Double) -> some View {
        PanelStepper(title: L(key), value: style[keyPath: path] == 0 ? home : Double(style[keyPath: path]), range: range, step: 5, home: home, text: { "\(Int($0))%" }) { style[keyPath: path] = Int($0); save() }
    }

    private func save() {
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(for: .milliseconds(160))
            if !Task.isCancelled { try? await Backend.shared.danmakuSetStyle(style) }
        }
    }
}

/// 更换匹配: a title, then its episode.
struct DanmakuSearchPanel: View {
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session
    @State private var query = ""
    @State private var list: Loadable<[API.Anime]> = .loading

    var body: some View {
        PanelField(prompt: L("danmaku.query"), text: $query) { Task { await search() } }
            .task { if query.isEmpty { query = session.danmaku.query; await search() } }
        switch list {
        case .loading: PanelNote(text: L("player.loading"), isBusy: true)
        case .failed(let m): PanelNote(text: m, isError: true)
        case .loaded(let all):
            if all.isEmpty { PanelNote(text: L("tv.none")) }
            ForEach(all, id: \.bangumi) { a in PanelLink(title: a.title, value: a.type, to: .danmakuEpisodes(a)).accessibilityIdentifier("player.danmaku.result") }
        }
    }

    private func search() async {
        guard !query.isEmpty else { list = .loaded([]); return }
        withMotion(.fade) { list = .loading }
        do { let l = try await Backend.shared.danmakuSearch(query); withMotion(.fade) { list = .loaded(l) } } catch { withMotion(.fade) { list = .failed(error.localizedDescription) } }
    }
}

struct DanmakuEpisodePanel: View {
    let remote: PlayerRemote
    let anime: API.Anime
    @State private var list: Loadable<API.DanmakuEpisodes> = .loading
    @FocusState private var focus: Int?

    var body: some View {
        ZStack {
            switch list {
            case .loading: PanelNote(text: L("player.loading"), isBusy: true)
            case .failed(let m): PanelNote(text: m, isError: true)
            case .loaded(let e):
                if e.list.isEmpty { PanelNote(text: L("danmaku.noEpisodes")) } else {
                    PanelScroller(to: Int(e.current != 0 ? e.current : e.list[0].id), focus: $focus) {
                        ForEach(e.list) { x in
                            PanelChoice(title: x.title, isOn: x.id == e.current) {
                                Task { do { try await Backend.shared.danmakuPick(anime.bangumi, e: x); remote.closePanel(); remote.closePanel() } catch { Toast.error(error.localizedDescription) } }
                            }
                            .focused($focus, equals: Int(x.id)).id(Int(x.id)).accessibilityIdentifier("player.danmaku.episode")
                        }
                    }
                }
            }
        }
        .task { do { let e = try await Backend.shared.danmakuEpisodesOf(anime.bangumi); withMotion(.fade) { list = .loaded(e) } } catch { withMotion(.fade) { list = .failed(error.localizedDescription) } } }
    }
}
