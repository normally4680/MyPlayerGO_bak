import SwiftUI

/// A folder of a server: rows with the one that has the focus beside them, or
/// a wall of posters. Pictures are a wall of their own.
struct FolderScreen: View {
    let server: String
    @State private var browser: BrowserModel
    @State private var isSlow = false
    /// What the panel shows: it follows the focus after a moment.
    @State private var shown: API.Entry?
    /// The first entry had the focus: from then on it is the system's.
    @State private var hasBegun = false
    /// The picture the viewer was left at.
    @State private var seen: String?
    @FocusState private var focus: String?
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(PlayerSession.self) private var session

    init(server: String, path: String) {
        self.server = server
        _browser = State(initialValue: BrowserModel(.server(server), path: path))
    }

    private var folders: [API.Entry] { browser.shown(browser.folders) }
    private var files: [API.Entry] { browser.shown(browser.files) }
    private var images: [API.Entry] { browser.shown(browser.pictures) }
    /// A folder of photographs is looked at, not read.
    private var isAlbum: Bool { !browser.pictures.isEmpty && browser.files.isEmpty }
    private var actions: FolderActions { FolderActions(browser: browser, server: server, model: model, router: router, session: session, left: { e, isGone in if isGone { focus = e.id } else { seen = e.id } }) }

    var body: some View {
        let all = folders + files + images
        let stops = FolderStop.of(all, order: browser.order)
        ZStack {
            switch browser.state {
            case .loading: if isSlow { ProgressView().controlSize(.large).transition(.opacity) }
            case .failed(let m): FolderTrouble(server: model.server(server), message: m) { Task { await browser.load() } }.transition(.opacity)
            case .loaded:
                if all.isEmpty, browser.filter.isEmpty { empty.transition(.opacity) } else {
                    ScrollViewReader { reader in
                        HStack(alignment: .top, spacing: 0) {
                            if browser.look == .poster || isAlbum { wall(all).transition(.opacity) } else { list(all).transition(.opacity) }
                            if !stops.isEmpty { StopRail(stops: stops) { id in reader.scrollTo(id, anchor: .top); if let e = all.first(where: { $0.id == id }) { shown = e } } }
                        }
                        // It has to be there before the focus can go to it.
                        .onChange(of: seen) { _, id in if let id { reader.scrollTo(id); seen = nil } }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(edges: [.horizontal, .bottom])
        .opened()
        .motion(.fade, value: browser.state.phase)
        .motion(.fade, value: browser.look)
        .whenOpen { await browser.load() }
        .task(id: browser.state.phase) {
            isSlow = false
            guard browser.state.phase == 0 else { return }
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { withMotion(.fade) { isSlow = true } }
        }
        // What came in place of a form or after a wait doesn't get it by itself.
        .task(id: browser.state.phase) {
            guard !hasBegun, browser.state.phase == 1, let first = all.first?.id else { return }
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            if focus == nil { focus = first }
            hasBegun = true
        }
        .task(id: focus) {
            guard let f = focus, let e = all.first(where: { $0.id == f }) else { return }
            if shown != nil { try? await Task.sleep(for: .milliseconds(140)) }
            if !Task.isCancelled { withMotion(.quick) { shown = e } }
        }
        // Whatever has the focus plays at once.
        .onPlayPauseCommand { if let f = focus, let m = files.first(where: { $0.id == f })?.media { actions.play(m) } }
        .defaultFocus($focus, all.first?.id, priority: .userInitiated)
    }

    private var header: some View { FolderHeader(browser: browser, actions: actions, offersLook: !isAlbum) }

    private var empty: some View {
        VStack(spacing: 0) {
            header
            Notice(.folder, L("sources.emptyFolder"), action: L("home.pull.refresh")) { Task { await browser.load() } }
        }
    }

    private func nothing(_ all: [API.Entry]) -> some View {
        Notice(.search, L("sources.noMatch"), action: L("sources.filterClear")) { withMotion(.fade) { browser.filter = "" } }.opacity(all.isEmpty ? 1 : 0).allowsHitTesting(all.isEmpty)
    }

    // MARK: Rows

    private func list(_ all: [API.Entry]) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            HStack(alignment: .top, spacing: 60) {
                ZStack {
                    if all.isEmpty { nothing(all) } else {
                        List {
                            ForEach(all) { e in
                                Button { actions.open(e, images) } label: { EntryRow(entry: e, place: browser.place) }
                                    .contextMenu { EntryMenu(entry: e, actions: actions) }
                                    .focused($focus, equals: e.id)
                                    .accessibilityIdentifier((e.media == nil ? "folder." : "film.") + e.name)
                            }
                        }
                        .listStyle(.plain).buttonStyle(.automatic)
                        .roomForFocus()
                        .focusSection()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                EntryPanel(entry: shown.flatMap { s in all.contains { $0.id == s.id } ? s : nil } ?? all.first, place: browser.place).frame(width: 540).padding(.top, 24)
            }
            .padding(.leading, Measure.side - 30).padding(.trailing, Measure.side)
        }
    }

    // MARK: Wall

    private func wall(_ all: [API.Entry]) -> some View {
        let folders = folders, files = files, images = images
        let several = [folders, files, images].filter { !$0.isEmpty }.count > 1
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: Measure.rows) {
                header
                if all.isEmpty { nothing(all).frame(height: 600) }
                if !folders.isEmpty {
                    part(several ? L("browser.foldersHeading") : "") {
                        TVGrid(shape: .poster) { ForEach(folders) { e in DirectoryCard(entry: e, place: browser.place) { actions.open(e, images) } menu: { EntryMenu(entry: e, actions: actions) }.focused($focus, equals: e.id).id(e.id).accessibilityIdentifier("folder." + e.name) } }
                    }
                }
                if !files.isEmpty {
                    part(several ? L(files.allSatisfy { $0.media?.isAudio == true } ? "browser.musicHeading" : "browser.videosHeading") : "") {
                        TVGrid(shape: .poster) { ForEach(files) { e in if let m = e.media { FileCard(entry: e, item: m) { actions.open(e, images) } menu: { EntryMenu(entry: e, actions: actions) }.focused($focus, equals: e.id).id(e.id).accessibilityIdentifier("film." + e.name) } } }
                    }
                }
                if !images.isEmpty {
                    part(several ? L("browser.picturesHeading") : "") { PictureWall(all: images, focus: $focus, actions: actions) }
                }
            }
            .padding(.bottom, Measure.bottom)
        }
        .pageScroll()
    }

    private func part(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            if !title.isEmpty { Text(verbatim: title).font(.tvRow).foregroundStyle(.white).padding(.horizontal, Measure.side).accessibilityAddTraits(.isHeader) }
            content()
        }
        .focusSection()
    }
}

// MARK: - Head

/// Where one stands, and how the folder is shown.
private struct FolderHeader: View {
    @Bindable var browser: BrowserModel
    let actions: FolderActions
    let offersLook: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        // The path is lower than the controls, so up from the rows leads there first,
        // and they are beside it: right goes on to them.
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: actions.title).font(.tvPage).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.62).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                Trail(actions: actions)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 24) {
                TextField(L("sources.filter"), text: $browser.filter).autocorrectionDisabled().textInputAutocapitalization(.never).frame(width: 420).accessibilityIdentifier("folder.filter")
                if offersLook {
                    let isWall = browser.look == .poster
                    Button { withMotion(.fade) { browser.look = isWall ? .list : .poster } } label: { Icon(isWall ? .list : .layoutGrid, size: 36) }
                        .accessibilityLabel(L(isWall ? "browser.view.list" : "browser.view.poster")).accessibilityIdentifier("folder.look")
                }
                Menu {
                    Picker(L("browser.sortMode"), selection: $browser.order.animation(Motion.layout.animation)) { ForEach(BrowserModel.Order.allCases, id: \.self) { Text(verbatim: L("browser.sort.\($0.rawValue)")).tag($0) } }.pickerStyle(.inline)
                    Picker(L("browser.sortMode"), selection: $browser.descending.animation(Motion.layout.animation)) { Text(verbatim: L("browser.sortAsc")).tag(false); Text(verbatim: L("browser.sortDesc")).tag(true) }.pickerStyle(.inline).labelsHidden()
                } label: { Icon(.sort, size: 36) }
                    .accessibilityLabel(L("browser.sortMode")).accessibilityIdentifier("folder.sort")
                Menu { FolderMenu(actions: actions, name: actions.title, path: browser.path, isRoot: actions.isRoot) } label: { Icon(.moreHorizontal, size: 36) }
                    .accessibilityLabel(L("common.more")).accessibilityIdentifier("folder.more")
            }
            .buttonBorderShape(.circle)
            // A field with words in it is higher: the page doesn't follow.
            .frame(height: 96)
        }
        .padding(.horizontal, Measure.side).padding(.top, 12)
        .focusSection()
    }
}

/// The folders above this one: a press goes straight to one of them. Of a long
/// way those in the middle are behind a button.
private struct Trail: View {
    let actions: FolderActions
    var body: some View {
        let all = actions.above, isLong = all.count > 4
        ZStack(alignment: .leading) {
            if all.isEmpty {
                Text(verbatim: actions.model.server(actions.server)?.kindName ?? "").foregroundStyle(.white.opacity(0.6))
            } else {
                HStack(spacing: 10) {
                    ForEach(Array((isLong ? Array(all.prefix(1)) : all).enumerated()), id: \.element.path) { n, c in if n > 0 { arrow }; step(c) }
                    if isLong {
                        arrow
                        Menu { ForEach(all.dropFirst().dropLast(2), id: \.path) { c in Button { actions.climb(c) } label: { Label(c.name, icon: .folder) } } } label: { Icon(.moreHorizontal, size: 26).frame(height: 28) }
                            .accessibilityLabel(L("browser.backTo")).accessibilityIdentifier("trail.more")
                        ForEach(all.suffix(2), id: \.path) { c in arrow; step(c) }
                    }
                }
                // The first word stands where the title does.
                .padding(.leading, -6)
            }
        }
        .font(.tvDetail.weight(.medium)).lineLimit(1)
        .frame(height: 58)
        .buttonBorderShape(.capsule).controlSize(.small)
        .accessibilityElement(children: .contain).accessibilityIdentifier("folder.trail")
    }

    private var arrow: some View { Icon(.chevronRight, size: 20).foregroundStyle(.white.opacity(0.4)) }
    private func step(_ c: API.Crumb) -> some View {
        Button { actions.climb(c) } label: { Text(verbatim: c.name).truncationMode(.middle).frame(maxWidth: 300).fixedSize() }.accessibilityIdentifier("trail." + c.name)
    }
}

/// Letters, months or numbers at the side of a long folder: up and down on it
/// goes through all of it.
private struct StopRail: View {
    let stops: [FolderStop]
    let go: (String) -> Void
    @FocusState private var at: String?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(stops) { s in
                Button { go(s.id) } label: { Text(verbatim: s.label) }.buttonStyle(StopStyle()).focused($at, equals: s.id).accessibilityIdentifier("stop." + s.label)
            }
        }
        .frame(maxHeight: .infinity)
        .frame(width: 104).padding(.trailing, 16)
        .focusSection()
        .onChange(of: at) { _, id in if let id { go(id) } }
    }
}

private struct StopStyle: ButtonStyle {
    @Environment(\.isFocused) private var isFocused
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 23, weight: isFocused ? .bold : .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(isFocused ? .black : .white.opacity(0.55))
            .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 40)
            .background(.white.opacity(isFocused ? 1 : 0), in: .capsule)
            .motion(.quick, value: isFocused)
    }
}

/// It doesn't open: why, again, and to its settings.
private struct FolderTrouble: View {
    let server: API.MountServer?
    let message: String
    let retry: () -> Void
    @Environment(Router.self) private var router
    var body: some View {
        VStack(spacing: 28) {
            Icon(.circleAlert, size: 88).foregroundStyle(.ink3)
            Text(verbatim: server?.displayName ?? L("browser.openError")).font(.title3.weight(.semibold)).foregroundStyle(.ink1).lineLimit(1)
            Text(verbatim: message.withoutTrace).font(.callout).foregroundStyle(.ink2).lineLimit(5).accessibilityIdentifier("folder.trouble")
            HStack(spacing: 32) {
                Button(L("common.retry"), action: retry).accessibilityIdentifier("folder.retry")
                if let server { Button(L(server.driveKind != nil ? "drives.signInAgain" : "browser.editConnection")) { router.push(.editServer(server, isNew: false)) }.accessibilityIdentifier("folder.edit") }
            }
            .padding(.top, 12)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 1100)
    }
}
