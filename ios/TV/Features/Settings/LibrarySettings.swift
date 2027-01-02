import SwiftUI

struct LibrarySettings: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var providers: [API.ProviderInfo] = []
    @State private var cache: [String: Int] = [:]
    @State private var indexed: Int?
    @State private var key = ""

    var body: some View {
        @Bindable var model = model
        @Bindable var own = Preferences.shared
        SettingsFrame(SettingsPage.library.title, .icon(.library)) {
            SetSection(L("settings.scrape.groupTitle")) {
                SetToggle(L("settings.scrape.enableLabel"), isOn: $model.settings.scrapeEnabled).accessibilityIdentifier("library.scrape")
                if model.settings.scrapeEnabled {
                    SetToggle(L("settings.scrape.autoLabel"), isOn: $model.settings.scrapeAuto)
                    SetToggle(L("settings.scrape.nfoOnlineLabel"), isOn: $model.settings.scrapeNfoOnline)
                }
                SetToggle(L("settings.scrape.showTitleLabel"), isOn: $model.settings.showScrapedTitle)
                SetToggle(L("settings.scrape.blurAdultLabel"), isOn: $model.settings.blurAdult).accessibilityIdentifier("library.blurAdult")
            }
            SetSection { SetToggle(L("prefs.formats"), isOn: $own.showsFormats).accessibilityIdentifier("library.formats") }
            if model.settings.scrapeEnabled {
                SetSection {
                    SetLink(L("prefs.sources"), (model.settings.scrapeProviders.map { MetaSources.name($0, providers) } + model.settings.scrapeSources.filter { !$0.off }.map(\.title)).joined(separator: L("common.listSep"))) { router.push(.setting(.sources)) }.accessibilityIdentifier("library.sources")
                    SetChoice(L("settings.scrape.langLabel"), Binding { model.settings.scrapeLanguage.isEmpty ? (model.settings.language == "zh-TW" ? "zh-TW" : "zh-CN") : model.settings.scrapeLanguage } set: { model.settings.scrapeLanguage = $0 }, MetaSources.languages)
                    SetChoice(L("settings.scrape.regionLabel"), $model.settings.scrapeRegion, [("", L("settings.scrape.regions.any"))] + MetaSources.regions.map { ($0, L("settings.scrape.regions.\($0)")) })
                    SetLink(L("settings.mirrors.title"), model.mirrors == API.MetaMirrors() ? "" : L("common.on")) { router.push(.setting(.mirrors)) }.accessibilityIdentifier("library.mirrors")
                    SetField(L("prefs.tmdbKey"), $key, prompt: L("settings.scrape.pasteKeyPlaceholder"), isSecret: true).side(code: "https://www.themoviedb.org/settings/api")
                    if key != model.settings.tmdbKey {
                        SetAction(L("common.save")) {
                            let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !k.isEmpty { try await Backend.shared.metaTestKey(k) }
                            withMotion(.layout) { model.settings.tmdbKey = k; key = k }
                        }
                    }
                }
            }
            SetSection(L("settings.search.group")) {
                SetToggle(L("settings.search.indexLabel"), isOn: Binding { !model.settings.searchIndexOff } set: { model.settings.searchIndexOff = !$0 })
                if !model.settings.searchIndexOff {
                    SetAction(L("settings.search.rebuild"), value: indexed.map { L("settings.search.countMeta", ["count": $0]) } ?? "") { try await Backend.shared.searchRecrawl(); await count() }
                    SetAction(L("settings.search.clear")) { try await Backend.shared.searchClearIndex(); await count() }
                }
                SetToggle(L("settings.search.onlineLabel"), isOn: Binding { !model.settings.searchOnlineOff } set: { model.settings.searchOnlineOff = !$0 })
            }
            SetSection(L("settings.scrape.matchedDataLabel")) {
                SetAction(L("settings.scrape.rescrapeAllBtn")) { _ = try await Backend.shared.metaRescrapeAll(); Toast.show(L("menus.rescrapeStarted"), icon: .sync) }
                SetAction(L("settings.scrape.clearMissesBtn")) { _ = try await Backend.shared.metaClearMisses(); Toast.show(L("tv.cleared"), icon: .check) }
                SetAction(L("settings.scrape.clearBtn"), value: Bytes.text(cache["bytes"] ?? 0), isDestructive: true, confirm: L("prefs.clearMetaAsk")) { try await Backend.shared.metaClear(); await measure() }
                    .disabled((cache["files"] ?? 0) == 0).setting("settings.scrape.matchedDataLabel")
            }
        }
        .whenOpen { key = model.settings.tmdbKey; if let p = try? await Backend.shared.metaProviders() { providers = p }; await measure(); await count() }
        // The event says when, not how many.
        .onReceive(of: API.Events.searchIndex) { _ in Task { await count() } }
    }

    private func measure() async { if let c = try? await Backend.shared.metaCacheInfo() { withMotion(.quick) { cache = c } } }
    private func count() async { if let n = try? await Backend.shared.searchIndexCount() { withMotion(.quick) { indexed = n } } }
}

/// Where a film's data comes from: the first that knows it wins.
struct SourceOrder: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var providers: [API.ProviderInfo] = []
    @State private var order: [String] = []

    var body: some View {
        SettingsFrame(L("prefs.sources"), .icon(.layers)) {
            SetSection {
                if order.isEmpty { FocusHolder() }
                ForEach(Array(order.enumerated()), id: \.element) { i, id in
                    let on = model.settings.scrapeProviders.contains(id), needsKey = providers.first { $0.id == id }.map { $0.needsKey && !$0.ready } ?? false
                    SetMoving(title: MetaSources.name(id, providers), value: L(needsKey ? "settings.scrape.needsKey" : on ? "common.on" : "common.off"), index: i, count: order.count) { d in
                        order.shift(i, by: d)
                        model.settings.scrapeProviders = order.filter { model.settings.scrapeProviders.contains($0) }
                    } extra: {
                        // The last one stays: without a source nothing is found.
                        if !needsKey, !on || model.settings.scrapeProviders.count > 1 {
                            Button { withMotion(.layout) { model.settings.scrapeProviders = order.filter { $0 == id ? !on : model.settings.scrapeProviders.contains($0) } } } label: { Label(L(on ? "common.off" : "common.enable"), icon: on ? .circleMinus : .circleCheck) }
                        }
                    }
                    .accessibilityIdentifier("source.\(id)")
                }
            }
            SetSection {
                let own = model.settings.scrapeSources
                ForEach(Array(own.enumerated()), id: \.element.id) { i, s in
                    SetMoving(title: s.title, value: L(s.off ? "common.off" : "common.on"), index: i, count: own.count) { d in
                        var ids = own.map(\.id)
                        ids.shift(i, by: d)
                        let all = ids
                        change { try await model.orderSources(all) }
                    } extra: {
                        Button { change { try await model.switchSource(s.id, on: s.off) } } label: { Label(L(s.off ? "common.enable" : "common.off"), icon: s.off ? .circleCheck : .circleMinus) }
                        Button { router.push(.setting(.ownSource(s.id))) } label: { Label(L("settings.sources.edit"), icon: .pencil) }
                    }
                    .accessibilityIdentifier("source.own.\(s.title)")
                }
                SetLink(L("settings.sources.add")) { router.push(.setting(.ownSource(""))) }.accessibilityIdentifier("source.add")
            }
        }
        .whenOpen {
            if let p = try? await Backend.shared.metaProviders() { providers = p }
            let on = model.settings.scrapeProviders, all = providers.isEmpty ? MetaSources.all : providers.map(\.id)
            withMotion(.fade) { order = on + all.filter { !on.contains($0) } }
        }
    }

    private func change(_ work: @escaping () async throws -> Void) { Task { do { try await work() } catch { Toast.error(error.localizedDescription) } } }
}

/// 自定义刮削源: the address of a server of the user's own, asked before it is kept.
struct SourceEditor: View {
    let id: String
    @State private var form = SourceForm()
    @State private var kept = SourceForm()
    @State private var hasFilled = false
    /// What the server said when it was asked.
    @State private var answer = ""
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsFrame(L(id.isEmpty ? "settings.sources.add" : "settings.sources.edit"), .icon(.layers)) {
            SetSection {
                SetField(L("settings.sources.address"), $form.address, prompt: "http://").keyboardType(.URL).startsHere().accessibilityIdentifier("source.address")
                SetField(L("settings.sources.token"), $form.token, isSecret: true).accessibilityIdentifier("source.token")
                SetField(L("settings.sources.name"), $form.name).accessibilityIdentifier("source.name")
            }
            SetSection {
                SetAction(L("settings.sources.test"), value: answer) {
                    withMotion(.quick) { answer = "" }
                    let n = try await model.testSource(form)
                    withMotion(.quick) { answer = L("settings.sources.works", ["name": n]) }
                }
                .disabled(!form.isReady).accessibilityIdentifier("source.test")
                SetAction(L("common.save")) {
                    try await model.saveSource(form)
                    Toast.show(L(id.isEmpty ? "settings.sources.added" : "settings.sources.saved"), icon: .check)
                    dismiss()
                }
                .disabled(!form.isReady || !id.isEmpty && form == kept).accessibilityIdentifier("source.save")
            }
            if !id.isEmpty {
                SetSection { SetAction(L("common.remove"), isDestructive: true, confirm: L("prefs.removeSourceAsk")) { try await model.removeSource(id); dismiss() }.accessibilityIdentifier("source.remove") }
            }
        }
        .onChange(of: form) { if !answer.isEmpty { withMotion(.quick) { answer = "" } } }
        .onAppear { guard !hasFilled else { return }; hasFilled = true; kept = model.form(ofSource: id); form = kept }
    }
}

/// 自定义数据源: other addresses for TMDB and Bangumi, tried before they are kept.
struct MirrorSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var now = API.MetaMirrors()
    @State private var wrong: [String: String] = [:]

    var body: some View {
        SettingsFrame(L("settings.mirrors.title"), .icon(.link)) {
            SetSection {
                field("tmdbApi", $now.tmdbApi, "https://api.themoviedb.org/3").startsHere()
                field("tmdbImage", $now.tmdbImage, "https://image.tmdb.org/t/p")
                field("bangumiApi", $now.bangumiApi, "https://api.bgm.tv")
                field("bangumiImage", $now.bangumiImage, "https://lain.bgm.tv")
            }
            SetSection {
                SetAction(L("settings.mirrors.save")) {
                    let bad = try await model.setMirrors(now)
                    withMotion(.layout) { wrong = bad }
                    guard bad.isEmpty else { return }
                    Toast.show(L("settings.mirrors.saved"), icon: .check)
                    dismiss()
                }
                .disabled(now == model.mirrors).accessibilityIdentifier("mirrors.save")
            }
        }
        .onAppear { now = model.mirrors }
    }

    private func field(_ id: String, _ text: Binding<String>, _ own: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SetField(L("settings.mirrors." + id), text, prompt: own).keyboardType(.URL).accessibilityIdentifier("mirrors." + id)
            if let w = wrong[id] { Text(verbatim: w).font(.tvDetail).foregroundStyle(.bad).padding(.leading, 312).transition(.opacity) }
        }
        
        .onChange(of: text.wrappedValue) { if wrong[id] != nil { withMotion(.layout) { wrong[id] = nil } } }
    }
}

struct NetworkSettings: View {
    @Environment(AppModel.self) private var model
    @State private var used: Int?
    @State private var pictures: Int?

    var body: some View {
        @Bindable var model = model
        @Bindable var own = Preferences.shared
        SettingsFrame(SettingsPage.network.title, .icon(.database)) { CacheStage(films: used, limit: own.diskCacheMb, pictures: pictures) } rows: {
            SetSection(L("prefs.diskCache")) {
                SetChoice(L("prefs.limit"), Binding { own.diskCacheMb } set: { mb in
                    own.diskCacheMb = mb
                    Task { try? await Backend.shared.hostSetDiskCache(mb); await measure() }
                }, Preferences.diskCacheSizes.map { ($0, $0 == 0 ? L("common.off") : "\($0 / 1024) GB") }).setting("prefs.diskCache").accessibilityIdentifier("network.limit")
                SetAction(L("prefs.clearCache"), value: used.map(Bytes.text) ?? "", isDestructive: true) { try await Backend.shared.hostClearCache(); await measure() }.disabled((used ?? 0) == 0)
            }
            SetSection(L("prefs.pictures")) {
                SetAction(L("prefs.clearCache"), value: pictures.map(Bytes.text) ?? "", isDestructive: true) {
                    await Task.detached { ImageStore.shared.clear() }.value
                    await measure()
                }
                .disabled((pictures ?? 0) == 0).setting("prefs.pictures").accessibilityIdentifier("network.pictures")
            }
            SetSection(L("settings.library.groupNetwork")) {
                SetStep(L("settings.library.smbPrefetchLabel"), $model.settings.prefetchThreads, Array(stride(from: 2, through: 16, by: 2))) { L("settings.library.smbPrefetchMeta", ["count": $0]) }.accessibilityIdentifier("network.prefetch")
            }
        }
        .whenOpen { await measure() }
    }

    private func measure() async {
        let n = try? await Backend.shared.hostDiskCacheSize(), p = await Task.detached { ImageStore.shared.diskSize() }.value
        withMotion(.quick) { used = n.map { Int($0) }; pictures = p }
    }
}

/// What lies on the disk.
private struct CacheStage: View {
    let films: Int?, limit: Int, pictures: Int?
    var body: some View {
        VStack(alignment: .leading, spacing: 56) {
            part(.hardDrive, L("prefs.diskCache"), films, limit > 0 ? limit << 20 : nil)
            part(.images, L("prefs.pictures"), pictures, 400 << 20)
        }
        .frame(width: 620)
    }

    private func part(_ icon: IconName, _ name: String, _ n: Int?, _ of: Int?) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 20) {
                Icon(icon, size: 44).foregroundStyle(.white.opacity(0.45))
                Text(verbatim: name).font(.tvFacts).foregroundStyle(.white.opacity(0.7))
                Spacer()
                Text(verbatim: n.map(Bytes.text) ?? " ").font(.tvRow).monospacedDigit().foregroundStyle(.white).contentTransition(.numericText())
            }
            GeometryReader { g in
                Capsule().fill(.white.opacity(0.14)).overlay(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.75)).frame(width: of.map { max(n ?? 0 > 0 ? 10 : 0, g.size.width * min(1, CGFloat(n ?? 0) / CGFloat($0))) } ?? 0)
                }
            }
            .frame(height: 10)
        }
        .accessibilityElement(children: .combine)
    }
}
