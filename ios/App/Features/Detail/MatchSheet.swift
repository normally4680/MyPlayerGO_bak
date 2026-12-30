import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The entries about a file's match, in 更多.
struct MatchMenu: View {
    let files: [API.MediaItem]
    @Binding var request: MatchRequest?
    var body: some View {
        if let f = files.first, f.isScrapable {
            let slot = MetaStore.shared.slot(for: f), m = slot.meta
            Section {
                Button { request = .init(item: f, others: Array(files.dropFirst())) } label: { Label(L("match.titleFix"), icon: .search) }
                Button { request = .init(item: f, others: Array(files.dropFirst()), start: .custom) } label: { Label(L("match.customInfo"), icon: .pencil) }
                // What the user wrote isn't matched again.
                if m?.custom != true { Button { Matching.rescrape(files) } label: { Label(L("menus.rescrape"), icon: .sync) } }
                if let m, !m.isRemoved { Button { Matching.remove(files) } label: { Label(L("detail.removeMatch"), icon: .circleMinus) } }
                if m?.locked == true || m?.custom == true || slot.isRemoved { Button { Matching.reset(files) } label: { Label(L("match.restoreAuto"), icon: .rotateCcw) } }
            }
        }
    }
}

struct MatchSheet: View {
    @State private var match: MatchModel
    @State private var path: [Step] = []
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    enum Step: Hashable { case confirm(API.Candidate), custom }

    init(request: MatchRequest) { _match = State(initialValue: MatchModel(request)) }

    var body: some View {
        NavigationStack(path: $path) {
            Group { if match.request.start == .custom { CustomInfoForm(match: match) { dismiss() } } else { search } }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
                .navigationDestination(for: Step.self) { s in
                    switch s {
                    case .confirm(let c): MatchConfirm(match: match, candidate: c) { dismiss() }
                    case .custom: CustomInfoForm(match: match) { dismiss() }
                    }
                }
        }
        .task { await match.suggest() }
    }

    private var search: some View {
        List {
            Section {
                TextField(L("match.titlePlaceholder"), text: $match.query).submitLabel(.search).onSubmit { Task { await match.search() } }.accessibilityIdentifier("match.query")
                TextField(L("match.yearPlaceholder"), text: $match.year).keyboardType(.digits)
                Picker(L("match.fieldKind"), selection: $match.kind) {
                    Text(verbatim: L("common.all")).tag("")
                    Text(verbatim: L("common.movie")).tag("movie")
                    Text(verbatim: L("common.series")).tag("tv")
                }
                .pickerStyle(.segmented)
                let sources = MatchSource.all
                if sources.count > 1 {
                    SettingsPicker(L("detail.source"), selection: $match.source, [("", L("match.allSources"))] + sources.map { ($0, MatchSource.name($0)) })
                }
            } header: { Text(verbatim: MetaStore.fileName(match.request.item.path)).textCase(nil).lineLimit(2) }
            Section {
                if let e = match.error { ErrorLine(e) }
                if match.isBusy, match.results.isEmpty { HStack { Spacer(); Spinner(size: 24).foregroundStyle(.ink3); Spacer() }.padding(.vertical, 20).listRowBackground(Color.clear) }
                ForEach(match.results, id: \.self) { c in
                    Button { path.append(.confirm(c)) } label: { CandidateRow(candidate: c) }.accessibilityIdentifier("match.candidate")
                }
                // Those of the search before, while the new one is under way.
                .opacity(match.isBusy ? 0.35 : 1).disabled(match.isBusy)
                if match.hasSearched, !match.isBusy, match.results.isEmpty, match.error == nil {
                    VStack(spacing: 14) {
                        Text(verbatim: L("sources.noMatch")).foregroundStyle(.ink2)
                        SoftButton(L("match.customInfo"), icon: .pencil) { path.append(.custom) }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 16).listRowBackground(Color.clear)
                }
            }
        }
        .kitForm()
        .navigationTitle(L("match.titleFix")).navigationBarTitleDisplayMode(.inline)
        .toolbar { SteadyItem(placement: .primaryAction) { Button { Task { await match.search() } } label: {
            ZStack { if match.isBusy { Spinner(size: 22).blurFade() } else { Label(L("common.search"), icon: .search).labelStyle(.iconOnly).blurFade() } }.motion(.quick, value: match.isBusy)
        }.disabled(match.isBusy) } }
        .onChange(of: match.kind) { if match.hasSearched { Task { await match.search() } } }
        .onChange(of: match.source) { Task { await match.search() } }
        .scrollDismissesKeyboard(.immediately)
    }
}

private struct CandidateRow: View {
    let candidate: API.Candidate
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            RemoteImage(candidate.posterUrl, icon: candidate.kind == "tv" ? .tv : .film).frame(width: 60, height: 90).clipShape(.rect(cornerRadius: Radius.thumb))
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: candidate.title).font(.system(.body, weight: .semibold)).foregroundStyle(.ink1).lineLimit(2)
                HStack(spacing: 10) {
                    if candidate.year > 0 { Text(verbatim: String(candidate.year)) }
                    Text(verbatim: L(candidate.kind == "tv" ? "common.series" : "common.movie"))
                    Text(verbatim: MatchSource.name(candidate.source))
                }
                .font(.footnote).foregroundStyle(.ink3).monospacedDigit()
                if !candidate.overview.isEmpty { Text(verbatim: candidate.overview).font(.footnote).foregroundStyle(.ink2).lineLimit(2) }
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// The candidate looked over; for a show the season and episode of the file.
private struct MatchConfirm: View {
    let match: MatchModel
    let candidate: API.Candidate
    let done: () -> Void
    @State private var detail: API.MetaView?
    @State private var season = 1
    @State private var episode = 1

    var body: some View {
        let c = candidate, d = detail
        ScrollView {
            VStack(spacing: 18) {
                RemoteImage(d?.posterUrl.isEmpty == false ? d!.posterUrl : c.posterUrl, icon: c.kind == "tv" ? .tv : .film).frame(width: 150, height: 225).clipShape(.rect(cornerRadius: Radius.card))
                VStack(spacing: 6) {
                    Text(verbatim: d?.title ?? c.title).font(.pageTitle).foregroundStyle(.ink1).multilineTextAlignment(.center)
                    let original = d?.originalTitle ?? c.originalTitle
                    if !original.isEmpty, original != (d?.title ?? c.title) { Text(verbatim: original).font(.subheadline).foregroundStyle(.ink3).multilineTextAlignment(.center) }
                    Lines(spacing: 12, centered: true) {
                        ForEach([c.year > 0 ? String(c.year) : "", L(c.kind == "tv" ? "common.series" : "common.movie"), (d?.rating ?? 0) > 0 ? L("match.rating", ["rating": String(format: "%.1f", d!.rating)]) : "", (d?.runtimeMin ?? 0) > 0 ? L("time.minOnly", ["m": d!.runtimeMin]) : "", MatchSource.name(c.source)].filter { !$0.isEmpty }, id: \.self) { Text(verbatim: $0) }
                    }
                    .font(.subheadline).foregroundStyle(.ink2)
                }
                if c.kind == "tv", match.request.others.isEmpty {
                    VStack(spacing: 0) {
                        Stepper(value: $season, in: 0...99) { Text(verbatim: season == 0 ? L("detail.series.specials") : L("detail.series.seasonN", ["n": season])).monospacedDigit() }.padding(.vertical, 10)
                        Divider()
                        Stepper(value: $episode, in: 1...3000) { Text(verbatim: L("detail.episodeN", ["n": episode])).monospacedDigit() }.padding(.vertical, 10)
                    }
                    .padding(.horizontal, 16).background(.raised, in: .rect(cornerRadius: 16))
                }
                let story = d?.overview.isEmpty == false ? d!.overview : c.overview
                if !story.isEmpty { ExpandableText(story, lines: 6).font(.callout).foregroundStyle(.ink2) }
                if let cast = d?.cast, !cast.isEmpty { Text(verbatim: L("match.cast", ["names": cast.prefix(6).map(\.name).joined(separator: L("common.listSep"))])).font(.footnote).foregroundStyle(.ink3).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .background(.canvas)
        .safeAreaInset(edge: .bottom) { AsyncButton(L("match.useMatch"), icon: .check, wide: true) { do { try await apply() } catch is CancellationError { throw CancellationError() } catch { throw Backend.Failure(message: MatchSource.words(error)) } }.padding(.horizontal, 20).padding(.vertical, 10).accessibilityIdentifier("match.use") }
        .navigationTitle(L("match.titleConfirm")).navigationBarTitleDisplayMode(.inline)
        .onAppear { (season, episode) = match.numbers }
        .task { if let v = try? await Backend.shared.metaPreview(c.source, kind: c.kind, id: c.id) { withMotion(.fade) { detail = v } } }
    }

    private func apply() async throws {
        try await match.apply(candidate, season: season, episode: episode)
        done()
    }
}

/// 自定义信息: the file's data written by hand, with pictures of one's own.
private struct CustomInfoForm: View {
    let match: MatchModel
    let done: () -> Void
    @State private var form = API.Custom()
    @State private var hasFilled = false
    @State private var error: String?
    @State private var isSaving = false

    var body: some View {
        let now = MetaStore.shared.slot(for: match.request.item).meta
        Form {
            Section(L("match.fieldTitle")) { TextField(L("match.fieldTitle"), text: $form.title).accessibilityIdentifier("custom.title") }
            Section(L("match.fieldOriginalTitle")) { TextField(L("match.fieldOriginalTitle"), text: $form.originalTitle) }
            Section {
                Picker(L("match.fieldKind"), selection: $form.kind) { Text(verbatim: L("common.movie")).tag("movie"); Text(verbatim: L("common.series")).tag("tv") }.pickerStyle(.segmented)
                number(L("match.fieldYear"), $form.year)
                if form.kind == "tv" { number(L("match.fieldSeason"), $form.season); number(L("match.fieldEpisode"), $form.episode) }
            }
            Section(L("match.fieldOverview")) { TextField(L("match.fieldOverview"), text: $form.overview, axis: .vertical).lineLimit(3...10) }
            PictureField(title: L("match.fieldPoster"), current: now?.posterUrl ?? "", shape: .poster, value: $form.poster)
            PictureField(title: L("match.fieldBackdrop"), current: now?.backdropUrl ?? "", shape: .thumb, value: $form.backdrop)
            if let error { Section { ErrorLine(error) } }
            if now?.custom == true || now?.locked == true {
                Section { SettingsAction(L("match.restoreAuto"), icon: .rotateCcw) { for f in [match.request.item] + match.request.others { try await MetaStore.shared.reset(f) }; Toast.show(L("match.restoredAutoToast"), icon: .check); done() } }
            }
        }
        .kitForm()
        .navigationTitle(L("match.titleCustom")).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(role: .confirm) { save() } label: { Text(verbatim: L("common.save")) }.disabled(isSaving || form.title.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("custom.save")
            }
        }
        .motion(.layout, value: form.kind)
        .scrollDismissesKeyboard(.immediately)
        .task { await fill() }
    }

    private func number(_ label: String, _ v: Binding<Int>) -> some View {
        LabeledContent(label) {
            TextField("", value: v, format: .number.grouping(.never)).keyboardType(.digits).multilineTextAlignment(.trailing).frame(maxWidth: 100).accessibilityLabel(label)
        }
    }

    private func fill() async {
        guard !hasFilled else { return }
        hasFilled = true
        form = await match.custom()
    }

    private func save() {
        isSaving = true
        Task {
            do { try await match.save(form); done() } catch { withMotion(.layout) { self.error = MatchSource.words(error) } }
            isSaving = false
        }
    }
}

/// A picture from Photos or Files; "" keeps the one there is, "none" takes it away.
private struct PictureField: View {
    let title: String
    let current: String
    let shape: CardShape
    @Binding var value: String
    @State private var photo: PhotosPickerItem?
    @State private var picksFile = false
    @State private var picksPhoto = false

    var body: some View {
        Section(title) {
            let shown = value.isEmpty ? current : value == "none" ? "" : value
            HStack(spacing: 16) {
                // A picker for each view: hung on the section they never open.
                RemoteImage(shown, icon: .image).frame(width: shape == .poster ? 60 : 128, height: shape == .poster ? 90 : 72).clipShape(.rect(cornerRadius: Radius.thumb))
                    .fileImporter(isPresented: $picksFile, allowedContentTypes: [.image]) { r in
                        guard case .success(let u) = r else { return }
                        let access = u.startAccessingSecurityScopedResource()
                        defer { if access { u.stopAccessingSecurityScopedResource() } }
                        if let d = try? Data(contentsOf: u) { take(d) } else { Toast.error(L("sources.folderDenied")) }
                    }
                Menu {
                    Button { picksPhoto = true } label: { Label(L("detail.fromPhotos"), icon: .images) }
                    Button { picksFile = true } label: { Label(L("detail.fromFiles"), icon: .folder) }
                    if !shown.isEmpty { Button(role: .destructive) { withMotion(.quick) { value = "none" } } label: { Label(L("common.remove"), icon: .trash) } }
                    if !value.isEmpty { Button { withMotion(.quick) { value = "" } } label: { Label(L("match.restore"), icon: .rotateCcw) } }
                } label: { CapsuleLabel(title: L("match.pickImage"), icon: .image) }
                .buttonStyle(CapsuleStyle(look: .soft))
                .accessibilityIdentifier(shape == .poster ? "custom.poster" : "custom.backdrop")
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .photosPicker(isPresented: $picksPhoto, selection: $photo, matching: .images)
            .onChange(of: photo) { _, p in
                guard let p else { return }
                Task {
                    // From iCloud it may take a while, or fail.
                    if let d = try? await p.loadTransferable(type: Data.self) { take(d) } else { Toast.error(L("common.operationFailed")) }
                    photo = nil
                }
            }
        }
    }

    /// The backend reads the picture from a file of ours, in a format it knows.
    private func take(_ d: Data) {
        guard let image = UIImage(data: d), let jpeg = image.jpegData(compressionQuality: 0.92) else { Toast.error(L("common.operationFailed")); return }
        let f = URL.temporaryDirectory.appending(path: "picture-\(UUID().uuidString.prefix(8)).jpg")
        Task {
            do {
                try jpeg.write(to: f)
                try await Backend.shared.hostPick([f.path])
                let p = try await Backend.shared.metaPickImage()
                if !p.isEmpty { withMotion(.quick) { value = p } }
            } catch { Toast.error(error.localizedDescription) }
        }
    }
}
