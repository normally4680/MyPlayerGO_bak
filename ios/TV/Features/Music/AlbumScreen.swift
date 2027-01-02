import SwiftUI

/// An album: the cover and what one does with it at the leading edge, its
/// songs beside it.
struct AlbumScreen: View {
    let item: API.MSItem
    @State private var tracks: Loadable<[API.MSItem]> = .loading
    @State private var isSlow = false
    @Environment(PlayerSession.self) private var session
    @FocusState private var focus: String?

    private var all: [API.MSItem] { tracks.value ?? [] }

    var body: some View {
        let i = MediaServers.shared.live(item)
        HStack(alignment: .top, spacing: 90) {
            leading(i).frame(width: 520)
            songs.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, Measure.side).padding(.top, 52)
        .opened()
        .background { LightBackground(address: item.posterUrl) }
        .defaultFocus($focus, "play")
        .whenOpen { await load() }
        .task(id: tracks.phase) {
            isSlow = false
            guard tracks.phase == 0 else { return }
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { withMotion(.fade) { isSlow = true } }
        }
    }

    private func leading(_ i: API.MSItem) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            RemoteImage(i.posterUrl, icon: .album, adapts: true).frame(width: 520, height: 520).clipShape(.rect(cornerRadius: 24, style: .continuous)).shadow(color: .black.opacity(0.35), radius: 36, y: 14)
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: i.name).font(.system(size: 42, weight: .bold)).lineLimit(2).minimumScaleFactor(0.75).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
                let facts = [i.year > 0 ? String(i.year) : "", all.isEmpty ? "" : L("library.tracks", ["count": all.count]), Clock.runtime(all.reduce(0) { $0 + $1.runtimeSec })].filter { !$0.isEmpty }
                Text(verbatim: facts.isEmpty ? " " : facts.joined(separator: "  ")).font(.tvFacts).monospacedDigit().foregroundStyle(.white.opacity(0.68)).lineLimit(1)
            }
            HStack(spacing: 24) {
                Button { play(all.first) } label: { HStack(spacing: 14) { Icon(.play, style: .solid, size: 32); Text(verbatim: L("common.play")) } }.focused($focus, equals: "play").accessibilityIdentifier("album.play")
                Button { if let t = all.randomElement() { play(t); session.setShuffled(true) } } label: { Icon(.shuffle, size: 34) }.buttonBorderShape(.circle).accessibilityLabel(L("library.shuffle")).accessibilityIdentifier("album.shuffle")
                Button { MediaServers.shared.setFavorite(i, !i.favorite) } label: { Icon(.heart, style: i.favorite ? .solid : .line, size: 34) }.buttonBorderShape(.circle).accessibilityLabel(L(i.favorite ? "detail.unfavorite" : "detail.favorite"))
            }
        }
        .focusSection()
    }

    private var songs: some View {
        ZStack {
            switch tracks {
            case .loading: if isSlow { ProgressView().controlSize(.large).transition(.opacity) }
            case .failed(let m): Notice(.circleAlert, m, action: L("common.retry")) { tracks = .loading; Task { await load() } }.transition(.opacity)
            case .loaded(let l): if l.isEmpty { Notice(.music, L("detail.nothingPlayable")).transition(.opacity) } else { list(l).transition(.opacity) }
            }
        }
        .motion(.fade, value: tracks.phase)
    }

    private func list(_ l: [API.MSItem]) -> some View {
        let discs = Dictionary(grouping: l) { max(1, $0.parentIndex) }.sorted { $0.key < $1.key }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(discs, id: \.key) { disc, songs in
                    if discs.count > 1 { Text(verbatim: L("library.disc", ["n": disc])).font(.tvRow).foregroundStyle(.white).padding(.leading, 24).padding(.top, 20).padding(.bottom, 8) }
                    ForEach(songs) { row($0) }
                }
            }
            .padding(.top, 6).padding(.bottom, Measure.bottom)
        }
        .scrollIndicators(.hidden).scrollClipDisabled()
        .focusSection()
        // The first one, or the one that plays, not the nearest.
        .defaultFocus($focus, l.first { $0.id == session.item?.remoteId }?.id ?? l.first?.id, priority: .userInitiated)
    }

    private func row(_ t: API.MSItem) -> some View {
        let on = session.item?.remoteId == t.id && session.isActive
        return Button { if on { session.isPresented = true } else { play(t) } } label: {
            HStack(spacing: 22) {
                ZStack { if on { Icon(.audioLines, size: 30).transition(.opacity) } else { Text(verbatim: t.index > 0 ? "\(t.index)" : "").font(.tvCard).monospacedDigit().opacity(0.55).transition(.opacity) } }.frame(width: 48)
                Text(verbatim: t.name).font(.system(size: 29, weight: on ? .semibold : .medium)).lineLimit(1)
                Spacer(minLength: 24)
                if t.runtimeSec > 0 { Text(verbatim: Clock.short(t.runtimeSec)).font(.tvCard).monospacedDigit().opacity(0.6) }
            }
        }
        .buttonStyle(PanelRowStyle()).focused($focus, equals: t.id)
        .motion(.quick, value: on)
        .accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityIdentifier("track.\(t.index)")
    }

    private func play(_ t: API.MSItem?) {
        let songs = MusicLibrary.queue(all, of: item)
        guard let t, let m = songs.first(where: { $0.remoteId == t.id }) else { return }
        session.play(m, in: songs)
    }

    private func load() async {
        do {
            let l = try await MusicLibrary.tracks(of: item)
            if l != tracks.value { withMotion(.fade) { tracks = .loaded(l) } }
        } catch is CancellationError {} catch { if tracks.value == nil { withMotion(.fade) { tracks = .failed(error.localizedDescription) } } }
    }
}

extension PlayerSession {
    /// From an album's menu.
    func play(album: API.MSItem, shuffled: Bool = false) {
        Task {
            do {
                let songs = MusicLibrary.queue(try await MusicLibrary.tracks(of: album), of: album)
                guard let first = shuffled ? songs.randomElement() : songs.first else { Toast.error(L("detail.nothingPlayable")); return }
                play(first, in: songs)
                if shuffled { setShuffled(true) }
            } catch { Toast.error(error.localizedDescription) }
        }
    }
}

/// The artists of a music library, above its albums.
struct ArtistsRail: View {
    let library: API.MSItem
    @State private var artists: [API.MSItem] = []
    @Environment(Router.self) private var router
    var body: some View {
        ZStack {
            if !artists.isEmpty {
                VStack(alignment: .leading, spacing: 36) {
                    title("library.artists")
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: Measure.gap) {
                            ForEach(artists) { a in PersonCard(person: .init(id: a.id, name: a.name, role: "", image: a.posterUrl, route: .item(a))).accessibilityIdentifier("artist.\(a.name)") }
                        }
                    }
                    .contentMargins(.horizontal, Measure.side, for: .scrollContent).scrollIndicators(.hidden).scrollClipDisabled()
                    .focusSection()
                    title("library.albums").padding(.bottom, 14)
                }
                .transition(.opacity)
            }
        }
        .task {
            guard artists.isEmpty, let l = try? await MusicLibrary.artists(in: library) else { return }
            withMotion(.layout) { artists = l }
        }
    }
    private func title(_ key: String) -> some View { Text(verbatim: L(key)).font(.tvRow).foregroundStyle(.white).padding(.horizontal, Measure.side).accessibilityAddTraits(.isHeader) }
}

/// An artist: picture, name, what is written, and the albums.
struct ArtistScreen: View {
    let item: API.MSItem
    @State private var albums: Loadable<[API.MSItem]> = .loading
    @State private var isSlow = false
    @Environment(Router.self) private var router

    /// Their own picture, else a cover.
    private var picture: String { item.posterUrl.isEmpty ? albums.value?.first { !$0.posterUrl.isEmpty }?.posterUrl ?? "" : item.posterUrl }
    private let columns = Array(repeating: GridItem(.fixed(Measure.width(.square)), spacing: Measure.gap, alignment: .top), count: 6)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Measure.rows) {
                HStack(alignment: .center, spacing: 60) {
                    RemoteImage(picture, icon: .micVocal).frame(width: 340, height: 340).clipShape(.circle)
                    VStack(alignment: .leading, spacing: 18) {
                        Text(verbatim: item.name).font(.tvTitle).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                        if let n = albums.value?.count, n > 0 { Text(verbatim: "\(L("library.albums"))  \(n)").font(.tvFacts).monospacedDigit().foregroundStyle(.white.opacity(0.68)) }
                        if !item.overview.isEmpty { Text(verbatim: item.overview).font(.tvBody).lineSpacing(5).foregroundStyle(.white.opacity(0.72)).lineLimit(4).frame(maxWidth: 1200, alignment: .leading) }
                    }
                }
                switch albums {
                case .loading: if isSlow { ProgressView().controlSize(.large).frame(maxWidth: .infinity).transition(.opacity) }
                case .failed(let m): Notice(.circleAlert, m, action: L("common.retry")) { albums = .loading; Task { await load() } }.frame(minHeight: 400).transition(.opacity)
                case .loaded(let l):
                    if l.isEmpty { Notice(.album, L("detail.nothingPlayable")).frame(minHeight: 400).transition(.opacity) } else {
                        LazyVGrid(columns: columns, alignment: .leading, spacing: Measure.rows) {
                            ForEach(l) { a in
                                TVCard(title: a.name, subtitle: a.year > 0 ? String(a.year) : "", art: TVArtwork(image: a.posterUrl, shape: .square, icon: .album), action: { router.push(.item(a)) }) { ServerMenu(item: a) }
                                    .accessibilityIdentifier("album.\(a.name)")
                            }
                        }
                        .focusSection().transition(.opacity)
                    }
                }
            }
            .padding(.horizontal, Measure.side).padding(.top, 52).padding(.bottom, Measure.bottom)
        }
        .scrollIndicators(.hidden).scrollClipDisabled()
        .opened()
        .background { LightBackground(address: picture) }
        .motion(.fade, value: albums.phase)
        .whenOpen { await load() }
        .task(id: albums.phase) {
            isSlow = false
            guard albums.phase == 0 else { return }
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { withMotion(.fade) { isSlow = true } }
        }
    }

    private func load() async {
        do {
            let l = try await MusicLibrary.albums(of: item)
            if l != albums.value { withMotion(.fade) { albums = .loaded(l) } }
        } catch is CancellationError {} catch { if albums.value == nil { withMotion(.fade) { albums = .failed(error.localizedDescription) } } }
    }
}
