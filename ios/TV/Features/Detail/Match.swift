import SwiftUI

/// 修正匹配: the title at the left, what the sources know at the right.
struct MatchScreen: View {
    @State private var match: MatchModel
    @State private var isSlow = false
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    init(request: MatchRequest) { _match = State(initialValue: MatchModel(request)) }

    var body: some View {
        HStack(alignment: .top, spacing: 70) {
            VStack(alignment: .leading, spacing: 14) {
                Text(verbatim: L("match.titleFix")).font(.tvPage).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
                Text(verbatim: MetaStore.fileName(match.request.item.path)).font(.tvDetail).foregroundStyle(.white.opacity(0.55)).lineLimit(2).truncationMode(.middle)
                form
            }
            .frame(width: 660).focusSection()
            results.frame(maxWidth: .infinity, maxHeight: .infinity).focusSection()
        }
        .padding(.top, 20)
        .background(AmbientBackground())
        .toolbar(.hidden, for: .tabBar)
        .task { await match.suggest() }
        .task(id: match.isBusy) { isSlow = false; guard match.isBusy else { return }; try? await Task.sleep(for: .milliseconds(250)); if !Task.isCancelled { withMotion(.fade) { isSlow = true } } }
        .onChange(of: match.kind) { if match.hasSearched { search() } }
        .onChange(of: match.source) { if match.hasSearched { search() } }
    }

    private func search() { Task { await match.search() } }

    private var form: some View {
        Form {
            Group {
                Section {
                    TextField(L("match.titlePlaceholder"), text: $match.query).submitLabel(.search).onSubmit(search).autocorrectionDisabled().accessibilityIdentifier("match.query")
                    TextField(L("match.yearPlaceholder"), text: $match.year).keyboardType(.numberPad).onSubmit(search).accessibilityIdentifier("match.year")
                    // A menu: a form's own picker opens a page of the stack, whose path knows only ours, and stays empty.
                    SetChoice(L("match.fieldKind"), $match.kind, [("", L("common.all")), ("movie", L("common.movie")), ("tv", L("common.series"))]).accessibilityIdentifier("match.kind")
                    let sources = MatchSource.all
                    if sources.count > 1 {
                        SetChoice(L("detail.source"), $match.source, [("", L("match.allSources"))] + sources.map { ($0, MatchSource.name($0)) }).accessibilityIdentifier("match.source")
                    }
                }
                Section {
                    SetLink(L("common.search"), action: search).disabled(match.query.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("match.search")
                    SetLink(L("match.customInfo")) { router.push(.matchCustom(match.request)) }.accessibilityIdentifier("match.custom")
                }
            }
            .glassRows()
        }
        .roomForFocus()
    }

    @ViewBuilder private var results: some View {
        ZStack {
            if match.results.isEmpty {
                if match.isBusy { if isSlow { ProgressView().controlSize(.large).transition(.opacity) } }
                else if let e = match.error { Notice(.circleAlert, e, action: L("common.retry"), perform: search).transition(.opacity) }
                else if match.hasSearched { Notice(.search, L("sources.noMatch")).transition(.opacity) }
            } else {
                ScrollView {
                    LazyVStack(spacing: 24) {
                        if let e = match.error { Label { Text(verbatim: e) } icon: { Icon(.circleAlert, size: 30) }.font(.tvFacts).foregroundStyle(.bad).frame(maxWidth: .infinity, alignment: .leading) }
                        ForEach(match.results, id: \.self) { c in
                            Button { let n = match.numbers; router.push(.matchConfirm(match.request, c, season: n.season, episode: n.episode)) } label: { row(c) }
                                .buttonStyle(.card).accessibilityIdentifier("match.candidate")
                        }
                    }
                    .padding(.vertical, 40).padding(.horizontal, 30)
                    // Those of the search before, while the new one is under way.
                    .opacity(match.isBusy ? 0.4 : 1)
                }
                .scrollIndicators(.hidden).scrollClipDisabled().transition(.opacity)
            }
        }
        .motion(.fade, value: match.isBusy)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ c: API.Candidate) -> some View {
        HStack(alignment: .top, spacing: 30) {
            RemoteImage(c.posterUrl, icon: c.kind == "tv" ? .tv : .film).frame(width: 128, height: 192).clipShape(.rect(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: c.title).font(.system(size: 31, weight: .semibold)).lineLimit(1)
                HStack(spacing: 22) {
                    if c.year > 0 { Text(verbatim: String(c.year)) }
                    Text(verbatim: L(c.kind == "tv" ? "common.series" : "common.movie")); Text(verbatim: MatchSource.name(c.source))
                }
                .font(.tvFacts).monospacedDigit().opacity(0.7)
                if !c.overview.isEmpty { Text(verbatim: c.overview).font(.tvDetail).opacity(0.7).lineLimit(3).multilineTextAlignment(.leading) }
            }
            .padding(.top, 6)
            Spacer(minLength: 0)
        }
        .padding(22).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The candidate looked over; for a show the season and episode of the file.
struct MatchConfirm: View {
    let request: MatchRequest
    let candidate: API.Candidate
    @State var season: Int
    @State var episode: Int
    @State private var detail: API.MetaView?
    @State private var isBusy = false
    @State private var error: String?
    @FocusState private var useHasFocus: Bool
    @Environment(Router.self) private var router

    var body: some View {
        let c = candidate, d = detail
        HStack(alignment: .top, spacing: 90) {
            RemoteImage(d?.posterUrl.isEmpty == false ? d!.posterUrl : c.posterUrl, icon: c.kind == "tv" ? .tv : .film).frame(width: 460, height: 690).clipShape(.rect(cornerRadius: 24, style: .continuous))
            VStack(alignment: .leading, spacing: 20) {
                Text(verbatim: d?.title ?? c.title).font(.tvPage).foregroundStyle(.white).lineLimit(2).accessibilityAddTraits(.isHeader)
                let original = d?.originalTitle ?? c.originalTitle
                if !original.isEmpty, original != (d?.title ?? c.title) { Text(verbatim: original).font(.tvBody).foregroundStyle(.white.opacity(0.55)).lineLimit(1) }
                FactLine(facts: [c.year > 0 ? String(c.year) : "", L(c.kind == "tv" ? "common.series" : "common.movie"), Clock.runtime((d?.runtimeMin ?? 0) * 60)], scores: Score.all(own: d?.rating ?? 0, from: MatchSource.name(c.source)))
                if let cast = d?.cast, !cast.isEmpty { Text(verbatim: L("match.cast", ["names": cast.prefix(6).map(\.name).joined(separator: L("common.listSep"))])).font(.tvFacts).foregroundStyle(.white.opacity(0.6)).lineLimit(1) }
                Story(title: d?.title ?? c.title, text: d?.overview.isEmpty == false ? d!.overview : c.overview, lines: 5)
                if c.kind == "tv", request.others.isEmpty {
                    HStack(spacing: 60) {
                        Counter(value: $season, range: 0...99, id: "season") { $0 == 0 ? L("detail.series.specials") : L("detail.series.seasonN", ["n": $0]) }
                        Counter(value: $episode, range: 1...3000, id: "episode") { L("detail.episodeN", ["n": $0]) }
                    }
                    .padding(.top, 20).focusSection()
                }
                Button(action: apply) {
                    HStack(spacing: 14) { if isBusy { ProgressView() } else { Icon(.check, size: 34) }; Text(verbatim: L("match.useMatch")).fontWeight(.semibold) }.font(.system(size: 29)).frame(height: 40).padding(.horizontal, 10)
                }
                .buttonStyle(.glass).focused($useHasFocus).padding(.top, 20).accessibilityIdentifier("match.use")
                if let error { Label { Text(verbatim: error).lineLimit(3) } icon: { Icon(.circleAlert, size: 30) }.font(.tvFacts).foregroundStyle(.bad).transition(.opacity) }
            }
            .frame(maxWidth: 1040, maxHeight: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AmbientBackground())
        .toolbar(.hidden, for: .tabBar)
        .defaultFocus($useHasFocus, true)
        .task { if let v = try? await Backend.shared.metaPreview(c.source, kind: c.kind, id: c.id) { withMotion(.fade) { detail = v } } }
    }

    private func apply() {
        guard !isBusy else { return }
        withMotion(.quick) { isBusy = true; error = nil }
        Task {
            do { try await MatchModel(request).apply(candidate, season: season, episode: episode); router.endMatch() }
            catch { withMotion(.quick) { self.error = MatchSource.words(error) } }
            withMotion(.quick) { isBusy = false }
        }
    }
}

/// A number with less and more; tvOS has no stepper.
private struct Counter: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let id: String
    let text: (Int) -> String
    var body: some View {
        HStack(spacing: 22) {
            Button { value -= 1 } label: { Icon(.minus, size: 32).frame(width: 36, height: 36) }.disabled(value <= range.lowerBound).accessibilityLabel("−").accessibilityIdentifier("match.\(id).less")
            Text(verbatim: text(value)).font(.tvBody.weight(.medium)).foregroundStyle(.white).rolling(Double(value)).frame(minWidth: 150).accessibilityIdentifier("match.\(id)")
            Button { value += 1 } label: { Icon(.plus, size: 32).frame(width: 36, height: 36) }.disabled(value >= range.upperBound).accessibilityLabel("+").accessibilityIdentifier("match.\(id).more")
        }
        .buttonStyle(.glass).buttonBorderShape(.circle).buttonRepeatBehavior(.enabled)
    }
}

/// 自定义信息: the file's data written by hand.
struct CustomInfoScreen: View {
    let request: MatchRequest
    @State private var form = API.Custom()
    @State private var hasFilled = false
    @State private var error: String?
    @State private var isSaving = false
    @Environment(Router.self) private var router

    var body: some View {
        HStack(alignment: .top, spacing: 90) {
            VStack(alignment: .leading, spacing: 20) {
                Text(verbatim: L("match.titleCustom")).font(.tvPage).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
                Text(verbatim: MetaStore.fileName(request.item.path)).font(.tvDetail).foregroundStyle(.white.opacity(0.55)).lineLimit(3)
                let m = MetaStore.shared.slot(for: request.item).meta
                RemoteImage(m?.posterUrl ?? request.item.posterUrl, icon: form.kind == "tv" ? .tv : .film).frame(width: 340, height: 510).clipShape(.rect(cornerRadius: 20, style: .continuous)).padding(.top, 10)
                if let error { Label { Text(verbatim: error).lineLimit(4) } icon: { Icon(.circleAlert, size: 30) }.font(.tvFacts).foregroundStyle(.bad).transition(.opacity) }
            }
            .frame(width: 520, alignment: .leading)
            Form {
                Group {
                    Section(L("match.fieldTitle")) { TextField(L("match.fieldTitle"), text: $form.title).accessibilityIdentifier("custom.title") }
                    Section(L("match.fieldOriginalTitle")) { TextField(L("match.fieldOriginalTitle"), text: $form.originalTitle) }
                    Section {
                        SetChoice(L("match.fieldKind"), $form.kind, [("movie", L("common.movie")), ("tv", L("common.series"))]).accessibilityIdentifier("custom.kind")
                    }
                    Section(L("match.fieldYear")) { number(L("match.fieldYear"), $form.year) }
                    if form.kind == "tv" {
                        Section(L("match.fieldSeason")) { number(L("match.fieldSeason"), $form.season) }
                        Section(L("match.fieldEpisode")) { number(L("match.fieldEpisode"), $form.episode) }
                    }
                    Section(L("match.fieldOverview")) { TextField(L("match.fieldOverview"), text: $form.overview) }
                    Section { SetLink(L("common.save"), action: save).disabled(isSaving || form.title.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("custom.save") }
                }
                .glassRows()
            }
            .roomForFocus()
        }
        .padding(.top, 20)
        .background(AmbientBackground())
        .toolbar(.hidden, for: .tabBar)
        .motion(.layout, value: form.kind)
        .task { guard !hasFilled else { return }; hasFilled = true; form = await MatchModel(request).custom() }
    }

    private func number(_ label: String, _ v: Binding<Int>) -> some View {
        TextField(label, text: Binding { v.wrappedValue == 0 ? "" : String(v.wrappedValue) } set: { v.wrappedValue = min(9999, Int($0.filter(\.isNumber)) ?? 0) }).keyboardType(.numberPad)
    }

    private func save() {
        isSaving = true
        Task {
            do { try await MatchModel(request).save(form); router.endMatch() } catch { withMotion(.layout) { self.error = MatchSource.words(error) } }
            isSaving = false
        }
    }
}
