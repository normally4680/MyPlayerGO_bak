import SwiftUI

struct TranslationSettings: View {
    @Environment(AppModel.self) private var model
    @State private var answer = ""

    var body: some View {
        @Bindable var model = model
        let format = SubtitleTranslation.formats.first { $0.0 == model.settings.subTransProtocol } ?? SubtitleTranslation.formats[0]
        SettingsFrame(SettingsPage.translation.title, .icon(.languages)) {
            SetSection {
                SetChoice(L("subTrans.engine"), Binding { model.settings.subTransEngine == "ai" ? "ai" : "" } set: { model.settings.subTransEngine = $0; answer = "" },
                          [("", L("subTrans.microsoft")), ("ai", L("subTrans.custom"))]).accessibilityIdentifier("translation.engine")
                SetChoice(L("subTrans.target"), Binding { model.settings.subTransLang.isEmpty ? (model.settings.language == "en-US" ? "en" : model.settings.language) : model.settings.subTransLang } set: { model.settings.subTransLang = $0 },
                          SubtitleTranslation.languages.map { ($0.0, L("subTrans.lang.\($0.1)")) })
                SetToggle(L("subTrans.both"), isOn: $model.settings.subTransBoth)
            }
            if model.settings.subTransEngine == "ai" {
                SetSection(L("subTrans.custom")) {
                    SetChoice(L("subTrans.protocol"), Binding { format.0 } set: { model.settings.subTransProtocol = $0 }, SubtitleTranslation.formats.map { ($0.0, $0.1) })
                    SetField(L("subTrans.baseUrl"), $model.settings.subTransBaseUrl, prompt: format.base).keyboardType(.URL)
                    SetField(L("subTrans.model"), $model.settings.subTransModel)
                    SetField("API Key", $model.settings.subTransKey, isSecret: true)
                }
            }
            SetSection {
                SetAction(L("subTrans.test")) {
                    let s = model.settings
                    withMotion(.layout) { answer = "" }
                    try await Extensions.shared.need(.subtitleTranslation)
                    let a = try await Backend.shared.subTransTest(s)
                    withMotion(.layout) { answer = a }
                }
                if !answer.isEmpty { Text(verbatim: answer).foregroundStyle(.ink2).transition(.opacity) }
            }
        }
    }
}

struct OnlineSubtitleSettings: View {
    @Environment(AppModel.self) private var model
    @State private var sources: [API.OnlineSubSource] = []

    var body: some View {
        @Bindable var model = model
        SettingsFrame(SettingsPage.online.title, .icon(.search)) {
            SetSection(L("prefs.subSources")) {
                ForEach(sources) { s in
                    SetToggle(s.name, isOn: Binding { s.on } set: { on in
                        if let i = sources.firstIndex(where: { $0.id == s.id }) { sources[i].on = on }
                        // The list in the settings follows by itself.
                        Task { do { try await Backend.shared.onlineSubSetSource(s.id, on: on) } catch { Toast.error(error.localizedDescription); await load() } }
                    })
                    .accessibilityIdentifier("online.\(s.id)")
                }
            }
            // Where a key is had: for the phone's camera.
            SetSection {
                SetField(L("onlineSubs.assrtKey"), $model.settings.assrtKey, prompt: L("settings.scrape.pasteKeyPlaceholder"), isSecret: true).side(code: "https://assrt.net/usercp.php")
                SetField(L("onlineSubs.openSubKey"), $model.settings.openSubKey, prompt: L("settings.scrape.pasteKeyPlaceholder"), isSecret: true).side(code: "https://www.opensubtitles.com/consumers")
            }
        }
        .whenOpen { await load() }
    }

    private func load() async { if let l = try? await Backend.shared.onlineSubSources() { withMotion(.fade) { sources = l } } }
}

struct DanmakuSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @AppStorage("danmakuDensity") private var density = 100
    @State private var server = ""

    var body: some View {
        @Bindable var model = model
        SettingsFrame(SettingsPage.danmaku.title, .icon(.messageSquare)) { DanmakuSample(style: model.settings.danmaku, density: density) } rows: {
            SetSection {
                SetField(L("danmaku.server"), $server, prompt: "https://").keyboardType(.URL).startsHere().accessibilityIdentifier("danmaku.server")
                if server.trimmingCharacters(in: .whitespaces) != model.settings.danmakuServer {
                    SetAction(L(server.isEmpty ? "common.remove" : "danmaku.connect")) {
                        await model.saveNow()
                        try await Backend.shared.danmakuSetServer(server)
                        await model.refresh()
                        server = model.settings.danmakuServer
                    }
                    .accessibilityIdentifier("danmaku.connect")
                }
                if !model.settings.danmakuServer.isEmpty { SetToggle(L("danmaku.title"), isOn: Binding { !model.settings.danmakuOff } set: { model.settings.danmakuOff = !$0 }) }
            }
            SetSection(L("danmaku.style")) {
                percent("danmaku.size", \.size, 100, 50...200, step: 10)
                percent("danmaku.opacity", \.opacity, 80, 10...100, step: 10)
                percent("danmaku.speed", \.speed, 100, 50...200, step: 10)
                SetStep(L("pl.danmaku.density"), $density, Array(stride(from: 10, through: 100, by: 10))) { "\($0)%" }
                SetChoice(L("danmaku.area"), Binding { let a = model.settings.danmaku.area; return a == 0 ? 50 : a } set: { model.settings.danmaku.area = $0 },
                          [(25, "25%"), (50, L("danmaku.half")), (75, "75%"), (100, L("danmaku.full"))])
            }
            SetSection {
                shows("danmaku.scroll", \.hideScroll); shows("danmaku.top", \.hideTop); shows("danmaku.bottom", \.hideBottom)
                SetLink(L("danmaku.words"), model.settings.danmaku.words.isEmpty ? "" : "\(model.settings.danmaku.words.count)") { router.push(.setting(.words)) }.accessibilityIdentifier("danmaku.words")
            }
        }
        .onAppear { server = model.settings.danmakuServer }
    }

    /// 0 stands for the default.
    private func percent(_ key: String, _ path: WritableKeyPath<API.DanmakuStyle, Int>, _ normal: Int, _ range: ClosedRange<Int>, step: Int) -> some View {
        SetStep(L(key), Binding { let v = model.settings.danmaku[keyPath: path]; return v == 0 ? normal : v } set: { model.settings.danmaku[keyPath: path] = $0 }, Array(stride(from: range.lowerBound, through: range.upperBound, by: step))) { "\($0)%" }.accessibilityIdentifier(key)
    }
    private func shows(_ key: String, _ path: WritableKeyPath<API.DanmakuStyle, Bool>) -> some View {
        SetToggle(L(key), isOn: Binding { !model.settings.danmaku[keyPath: path] } set: { model.settings.danmaku[keyPath: path] = !$0 })
    }
}

/// Comments over a picture, as large, dense and quick as they are set.
private struct DanmakuSample: View {
    let style: API.DanmakuStyle
    let density: Int
    private static let height: CGFloat = 428, width: CGFloat = 760

    /// Where the flight was when the speed changed last: they don't jump.
    @State private var flight = (at: Date.now, gone: 0.0)

    private var letters: CGFloat { (Self.height * 0.055 * CGFloat(style.size == 0 ? 100 : style.size) / 100).rounded() }
    /// Points in a second.
    private var pace: Double { Self.width / 9 * Double(style.speed == 0 ? 100 : style.speed) / 100 }

    var body: some View {
        let words = L("tv.danmaku.sample").split(separator: "|").map(String.init), lane = letters * 1.45
        let lanes = max(1, Int(Self.height * min(0.84, CGFloat(style.area == 0 ? 50 : style.area) / 100) / lane))
        ZStack(alignment: .topLeading) {
            Image("Landscape").resizable().aspectRatio(contentMode: .fill).frame(width: Self.width, height: Self.height)
            TimelineView(.animation(paused: Motion.isReduced)) { t in
                Canvas { c, size in
                    let gone = flight.gone + t.date.timeIntervalSince(flight.at) * pace
                    func text(_ s: String) -> GraphicsContext.ResolvedText { c.resolve(Text(verbatim: s).font(.system(size: letters, weight: .semibold)).foregroundStyle(.white)) }
                    c.addFilter(.shadow(color: .black.opacity(0.7), radius: 2, y: 1))
                    let reserved = style.hideTop ? 0 : 1
                    if !style.hideTop { c.draw(text(words[0]), at: CGPoint(x: size.width / 2, y: lane / 2 + 6)) }
                    if !style.hideBottom { c.draw(text(words[1]), at: CGPoint(x: size.width / 2, y: size.height * 0.88 - lane / 2)) }
                    guard !style.hideScroll else { return }
                    let round = size.width * 1.7
                    for i in 0..<max(0, lanes - reserved) {
                        for k in 0..<2 where (i * 37 + k * 53) % 100 < density {
                            let r = text(words[2 + (i * 2 + k) % (words.count - 2)]), w = r.measure(in: size).width
                            let x = round - (gone + Double((i * 263 + k * 640) % Int(round))).truncatingRemainder(dividingBy: round) - w
                            c.draw(r, at: CGPoint(x: x, y: (CGFloat(i + reserved) + 0.5) * lane + 6), anchor: .leading)
                        }
                    }
                }
            }
            .opacity(Double(style.opacity == 0 ? 80 : style.opacity) / 100)
        }
        .frame(width: Self.width, height: Self.height)
        .clipShape(.rect(cornerRadius: 28, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 2) }
        .onChange(of: style.speed) { old, _ in flight = (.now, flight.gone + Date.now.timeIntervalSince(flight.at) * Self.width / 9 * Double(old == 0 ? 100 : old) / 100) }
        .accessibilityHidden(true)
    }
}

/// 屏蔽词.
struct WordPage: View {
    @Environment(AppModel.self) private var model
    @State private var word = ""

    var body: some View {
        SettingsFrame(L("danmaku.words"), .icon(.filter)) {
            SetSection { SetField(L("danmaku.words"), $word, prompt: L("common.add")).onSubmit(add).startsHere().accessibilityIdentifier("danmaku.word")
                if !word.trimmingCharacters(in: .whitespaces).isEmpty { SetLink(L("common.add")) { add() }.accessibilityIdentifier("danmaku.addWord") }
            }
            if !model.settings.danmaku.words.isEmpty {
                SetSection {
                    ForEach(model.settings.danmaku.words, id: \.self) { w in
                        Menu {
                            Button(role: .destructive) { withMotion(.layout) { model.settings.danmaku.words.removeAll { $0 == w } } } label: { Label(L("common.remove"), icon: .trash) }
                        } label: { RowText(w) }
                            .accessibilityLabel(w)
                    }
                }
            }
        }
    }

    private func add() {
        let w = word.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty else { return }
        withMotion(.layout) { if !model.settings.danmaku.words.contains(w) { model.settings.danmaku.words.insert(w, at: 0) }; word = "" }
    }
}
