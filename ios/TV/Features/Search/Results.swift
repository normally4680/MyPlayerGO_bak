import SwiftUI

/// Results of one kind: a row, or a wall when they are all there is.
struct ResultGroup: View {
    let group: SearchResults.Group
    let isAlone: Bool
    let query: SearchQuery
    let open: (SearchHit) -> Void

    private var title: String { group.id == .online ? "TMDB" : L("search.group.\(group.id.rawValue)") }

    var body: some View {
        switch group.id {
        case .films, .series, .servers, .online: row(.poster) { poster($0) }
        case .episodes: row(.thumb) { wide($0) }
        case .channels: row(.thumb) { FoundChannel(hit: $0, open: press($0)) }
        case .people: row(.square) { FoundPerson(hit: $0, open: press($0)) }
        case .files, .folders, .settings: lines
        }
    }

    private func press(_ h: SearchHit) -> () -> Void { { open(h) } }

    @ViewBuilder private func row(_ shape: CardShape, @ViewBuilder _ card: @escaping (SearchHit) -> some View) -> some View {
        if isAlone, group.hits.count > 4 {
            VStack(alignment: .leading, spacing: 22) {
                name
                TVGrid(shape: shape) { ForEach(group.hits) { card($0).accessibilityIdentifier("hit." + $0.title) } }
            }
            .focusSection()
        } else { Rail(title, shape, items: group.hits) { card($0).accessibilityIdentifier("hit." + $0.title) } }
    }

    private var name: some View { Text(verbatim: title).font(.tvRow).foregroundStyle(.white).padding(.horizontal, Measure.side).accessibilityAddTraits(.isHeader) }

    // MARK: Cards

    @ViewBuilder private func poster(_ h: SearchHit) -> some View {
        switch h.target {
        case .work(let w): TVCard(title: h.title, subtitle: h.side.isEmpty ? h.sub : h.side, art: TVArtwork(image: h.image, icon: w.isShow ? .tv : .film), action: press(h)) { WorkMenu(work: w) }
        case .server(let raw):
            let i = MediaServers.shared.live(raw)
            TVCard(title: h.title, subtitle: h.sub, art: TVArtwork(image: h.image, icon: i.icon, progress: i.progress, watched: i.played), action: press(h)) { if i.type != "Person" { ServerMenu(item: i) } }
        default: TVCard(title: h.title, subtitle: h.sub, art: TVArtwork(image: h.image), action: press(h)) {}
        }
    }

    private func wide(_ h: SearchHit) -> some View {
        TVCard(title: h.title, subtitle: h.sub, art: TVArtwork(image: h.image, shape: .thumb, icon: .tv), action: press(h)) {}
    }

    /// Names are long here: three to a line, with where they lie.
    @ViewBuilder private var lines: some View {
        if isAlone {
            VStack(alignment: .leading, spacing: 22) {
                name
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Measure.gap), count: 3), spacing: 32) { ForEach(group.hits) { line($0) } }.padding(.horizontal, Measure.side)
            }
            .buttonStyle(.card).focusSection()
        } else {
            VStack(alignment: .leading, spacing: 22) {
                name
                ScrollView(.horizontal) { LazyHStack(spacing: Measure.gap) { ForEach(group.hits) { line($0).frame(width: 560) } } }
                    .contentMargins(.horizontal, Measure.side, for: .scrollContent).scrollIndicators(.hidden).scrollClipDisabled()
            }
            .buttonStyle(.card).focusSection()
        }
    }

    private func line(_ h: SearchHit) -> some View {
        Button { open(h) } label: { LineCard(title: h.title, detail: h.sub, icon: icon(h), query: query) }.accessibilityIdentifier("hit." + h.title)
    }

    private func icon(_ h: SearchHit) -> IconName {
        if case .setting(let p, let k) = h.target { return k == Router.languageRow ? .languages : p.icon }
        if h.group == .folders { return .folder }
        return PlayerSession.isSong(h.title) ? .music : .fileVideo
    }
}

extension PlayerSession {
    static func isSong(_ name: String) -> Bool { var i = API.MediaItem(); i.path = name; return i.isAudio }
}

/// A file, a folder, a setting: what matched stands out.
private struct LineCard: View {
    let title: String, detail: String, icon: IconName
    let query: SearchQuery
    var body: some View {
        HStack(spacing: 24) {
            Icon(icon, size: 48).foregroundStyle(.white.opacity(0.9))
            VStack(alignment: .leading, spacing: 4) {
                Text(marked).font(.tvCard).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
                if !detail.isEmpty { Text(verbatim: detail).font(.tvDetail).foregroundStyle(.white.opacity(0.55)).lineLimit(1).truncationMode(.head) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: 148)
        .background(Color.cardPlate)
        .accessibilityElement(children: .combine)
    }

    private var marked: AttributedString {
        var s = AttributedString(title)
        for r in SearchMatch.highlight(title, query) {
            let a = title.utf16.index(title.startIndex, offsetBy: r.lowerBound), b = title.utf16.index(title.startIndex, offsetBy: r.upperBound)
            if let x = AttributedString.Index(a, within: s), let y = AttributedString.Index(b, within: s) { s[x..<y].font = .tvCard.weight(.bold); s[x..<y].foregroundColor = .white }
        }
        return s
    }
}

/// A channel: its mark, its name and what is on.
private struct FoundChannel: View {
    let hit: SearchHit
    let open: () -> Void
    @FocusState private var isFocused: Bool
    var body: some View {
        Button(action: open) {
            Color.clear.aspectRatio(16 / 9, contentMode: .fit).overlay { LogoTile(address: hit.image, radius: Measure.radius, pad: 0.24) }.hoverEffect(.highlight)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: hit.title).font(.tvCard).foregroundStyle(isFocused ? .white : .white.opacity(0.82))
                Text(verbatim: hit.sub.isEmpty ? " " : hit.sub).font(.tvDetail).foregroundStyle(.white.opacity(0.55))
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.borderless).focused($isFocused)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

/// Somebody of the cast; opening it is kept among the recent searches.
private struct FoundPerson: View {
    let hit: SearchHit
    let open: () -> Void
    @FocusState private var isFocused: Bool
    var body: some View {
        Button(action: open) {
            Portrait(image: hit.image, name: hit.title, side: 200).hoverEffect(.highlight)
            VStack(spacing: 2) {
                Text(verbatim: hit.title).font(.tvCard).foregroundStyle(isFocused ? .white : .white.opacity(0.82))
                Text(verbatim: hit.sub.isEmpty ? " " : hit.sub).font(.tvDetail).foregroundStyle(.white.opacity(0.55))
            }
            .lineLimit(1).frame(width: 220)
        }
        .buttonStyle(.borderless).buttonBorderShape(.circle).focused($isFocused)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

/// A film or show that nobody here has, as TMDB knows it.
struct OnlineScreen: View {
    let candidate: API.Candidate
    @State private var detail: API.MetaView?
    @Environment(Router.self) private var router

    var body: some View {
        let c = candidate, d = detail
        ZStack(alignment: .topLeading) {
            if let b = d?.backdropUrl, !b.isEmpty {
                // The words go across all of it: it steps back.
                StageArt(image: b).overlay { Color.black.opacity(0.5).ignoresSafeArea() }.transition(.opacity)
            }
            HStack(alignment: .top, spacing: 70) {
                RemoteImage(d?.posterUrl.isEmpty == false ? d!.posterUrl : c.posterUrl, icon: c.kind == "tv" ? .tv : .film).frame(width: 420, height: 630).clipShape(.rect(cornerRadius: Measure.radius, style: .continuous))
                VStack(alignment: .leading, spacing: 26) {
                    Text(verbatim: d?.title ?? c.title).font(.tvPage).foregroundStyle(.white).lineLimit(2)
                    let original = d?.originalTitle ?? c.originalTitle
                    if !original.isEmpty, original != c.title { Text(verbatim: original).font(.tvFacts).foregroundStyle(.white.opacity(0.6)).lineLimit(1) }
                    HStack(spacing: 24) { ForEach(facts, id: \.self) { Text(verbatim: $0) } }.font(.tvFacts).monospacedDigit().foregroundStyle(.white.opacity(0.86))
                    let story = (d?.overview.isEmpty == false ? d!.overview : c.overview).split(whereSeparator: \.isNewline).joined(separator: "\n")
                    if !story.isEmpty { Text(verbatim: story).font(.tvBody).lineSpacing(6).foregroundStyle(.white.opacity(0.8)).lineLimit(8).frame(maxWidth: 1080, alignment: .leading) }
                    if let cast = d?.cast, !cast.isEmpty { Text(verbatim: L("match.cast", ["names": cast.prefix(6).map(\.name).joined(separator: L("common.listSep"))])).font(.tvDetail).foregroundStyle(.white.opacity(0.6)).lineLimit(2) }
                    if SearchModel.shared.scopes.contains(.files) {
                        Button { SearchModel.shared.scope = .files; SearchModel.shared.query = c.originalTitle.isEmpty ? c.title : c.originalTitle; router.pop() } label: { Label(L("search.findInFiles"), icon: .folderSearch) }.padding(.top, 14)
                    } else {
                        // Something has to have the focus.
                        Button(L("common.close")) { router.pop() }.padding(.top, 14)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Measure.side).padding(.top, 60)
            .ignoresSafeArea(edges: .horizontal)
        }
        .opened()
        .task { if let v = try? await Backend.shared.metaPreview(c.source, kind: c.kind, id: c.id) { withMotion(.fade) { detail = v } } }
    }

    private var facts: [String] {
        let c = candidate, d = detail
        return [c.year > 0 ? String(c.year) : "", L(c.kind == "tv" ? "common.series" : "common.movie"), (d?.runtimeMin ?? 0) > 0 ? Clock.runtime(d!.runtimeMin * 60) : "", (d?.rating ?? 0) > 0 ? String(format: "TMDB %.1f", d!.rating) : "", L("search.notInLibrary")].filter { !$0.isEmpty }
    }
}
