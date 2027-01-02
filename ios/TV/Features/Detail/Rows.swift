import SwiftUI

/// The faces of the cast and crew.
struct PeopleRail: View {
    let people: [PersonTile]
    var body: some View {
        if !people.isEmpty {
            VStack(alignment: .leading, spacing: 22) {
                RowTitle(L("detail.castAndCrew"))
                ScrollView(.horizontal) { LazyHStack(alignment: .top, spacing: Measure.gap) { ForEach(people) { PersonCard(person: $0) } } }
                    .contentMargins(.horizontal, Measure.side, for: .scrollContent).scrollIndicators(.hidden).scrollClipDisabled()
            }
            .focusSection()
        }
    }
}

struct PersonCard: View {
    let person: PersonTile
    @Environment(Router.self) private var router
    @FocusState private var isFocused: Bool
    var body: some View {
        Button { if let r = person.route { router.push(r) } } label: {
            Portrait(image: person.image, name: person.name, side: 200).hoverEffect(.highlight)
            VStack(spacing: 2) {
                Text(verbatim: person.name).font(.tvCard).foregroundStyle(isFocused ? .white : .white.opacity(0.82))
                Text(verbatim: person.role.isEmpty ? " " : person.role).font(.tvDetail).foregroundStyle(.white.opacity(0.55))
            }
            .lineLimit(1).frame(width: 220)
        }
        .buttonStyle(.borderless).buttonBorderShape(.circle).focused($isFocused)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

/// Round, the face at the top of it; without a picture the first letter.
struct Portrait: View {
    let image: String, name: String
    let side: CGFloat
    var body: some View {
        ZStack {
            Circle().fill(Color.plate)
            if image.isEmpty { Text(verbatim: String(name.prefix(1))).font(.system(size: side * 0.36, weight: .semibold)).foregroundStyle(.ink3) } else { RemoteImage(image, icon: .user, alignment: .top) }
        }
        .frame(width: side, height: side).clipShape(.circle)
    }
}

/// An episode: its picture, number and title, how long, what happens.
struct EpisodeCard<M: View>: View {
    let number: Int
    let title: String
    let image: String
    var detail: [String] = []
    var overview = ""
    var progress = 0.0
    var watched = false
    /// The one whose page it is.
    var isCurrent = false
    /// It can't be played.
    var isAway = false
    /// None of the row has a story: no room is kept for it.
    var hasStories = true
    let open: () -> Void
    @ViewBuilder let menu: M

    var body: some View {
        Button(action: open) {
            TVArtwork(image: image, shape: .thumb, icon: .tv, progress: progress, watched: watched)
                .opacity(isCurrent || isAway ? 0.45 : 1)
                .hoverEffect(.highlight)
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: number > 0 ? "\(number). \(title)" : title).font(.tvCard).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                let line = detail.filter { !$0.isEmpty }.joined(separator: "  ")
                Text(verbatim: line.isEmpty ? " " : line).font(.tvDetail).foregroundStyle(.white.opacity(0.55)).monospacedDigit().lineLimit(1)
                if hasStories { Text(verbatim: overview).font(.tvDetail).foregroundStyle(.white.opacity(0.62)).lineLimit(3, reservesSpace: true).multilineTextAlignment(.leading) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.borderless)
        .contextMenu { menu }
        .frame(width: Measure.wide)
        .accessibilityElement(children: .combine).accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }
}

/// The episodes of a season. Coming from another row the focus is where it was
/// in this one, at first at the episode to go on with.
struct EpisodeRail<Item: Identifiable, Card: View>: View {
    let items: [Item]
    let start: Item.ID?
    @ViewBuilder let card: (Item) -> Card
    @FocusState private var focus: Item.ID?
    @State private var last: Item.ID?
    @State private var isPlaced = false

    var body: some View {
        ScrollViewReader { r in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Measure.gap) { ForEach(items) { i in card(i).focused($focus, equals: i.id).id(i.id) } }
            }
            .contentMargins(.horizontal, Measure.side, for: .scrollContent).scrollIndicators(.hidden).scrollClipDisabled()
            // Once: afterwards it stays as it was left. The first ones stand where the row begins.
            .task { if !isPlaced { isPlaced = true; try? await Task.sleep(for: .milliseconds(60)); place(r) } }
            .onChange(of: start) { if last == nil { place(r) } }
        }
        .focusSection()
        .defaultFocus($focus, last ?? start, priority: .userInitiated)
        .onChange(of: focus) { _, id in if let id { last = id } }
    }

    private func place(_ r: ScrollViewProxy) {
        guard let start, let n = items.firstIndex(where: { $0.id == start }), n > 1 else { return }
        r.scrollTo(start, anchor: .center)
    }
}

struct SeasonTab: Identifiable, Hashable { var id: String; var name: String; var left: Int }

/// The seasons: the one with the focus is the one shown, a moment later.
struct SeasonRow: View {
    let seasons: [SeasonTab]
    @Binding var selection: String
    @FocusState private var focus: String?

    var body: some View {
        ScrollViewReader { r in
            ScrollView(.horizontal) {
                HStack(spacing: 18) {
                    ForEach(seasons) { s in
                        let on = s.id == selection
                        Button { pick(s.id) } label: {
                            HStack(spacing: 12) {
                                Text(verbatim: s.name).fontWeight(on ? .bold : .medium)
                                if s.left > 0 { Text(verbatim: "\(s.left)").font(.system(size: 23, weight: .medium)).monospacedDigit().opacity(0.6) }
                            }
                            .font(.system(size: 28)).lineLimit(1).opacity(on || focus == s.id ? 1 : 0.6)
                        }
                        .buttonStyle(.glass(on ? .regular.tint(.white.opacity(0.22)) : .clear)).buttonBorderShape(.capsule)
                        .focused($focus, equals: s.id).id(s.id)
                        .accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("season.\(s.name)")
                    }
                }
            }
            .contentMargins(.horizontal, Measure.side, for: .scrollContent).scrollIndicators(.hidden).scrollClipDisabled()
            .task { try? await Task.sleep(for: .milliseconds(60)); if focus == nil, seasons.first?.id != selection { r.scrollTo(selection, anchor: .center) } }
            .onChange(of: selection) { _, id in if focus == nil { r.scrollTo(id, anchor: .center) } }
        }
        .focusSection()
        .defaultFocus($focus, selection, priority: .userInitiated)
        // Not every season one only passes.
        .task(id: focus) {
            guard let id = focus, id != selection else { return }
            try? await Task.sleep(for: .milliseconds(180))
            if !Task.isCancelled { pick(id) }
        }
    }

    private func pick(_ id: String) { if id != selection { withMotion(.fade) { selection = id } } }
}

/// Facts and media information at the foot of the page. The information opens
/// with every track and its full names.
struct AboutRow: View {
    let facts: [Fact]
    var info: MediaInfo?
    @State private var isOpen = false

    var body: some View {
        if !facts.isEmpty || info != nil {
            HStack(alignment: .top, spacing: Measure.gap) {
                if let info { file(info).frame(maxWidth: .infinity) }
                if !facts.isEmpty { list.frame(maxWidth: .infinity, alignment: .leading) }
            }
            .padding(.horizontal, Measure.side)
            .focusSection()
        }
    }

    private func file(_ info: MediaInfo) -> some View {
        Button { isOpen = true } label: {
            VStack(alignment: .leading, spacing: 24) {
                Text(verbatim: L("detail.mediaInfo")).font(.tvRow)
                if !info.name.isEmpty { Text(verbatim: info.name).font(.tvDetail).opacity(0.65).lineLimit(1).truncationMode(.middle) }
                ForEach(info.lines.filter { l in !l.main.isEmpty || l.more.contains { !$0.isEmpty } }) { l in
                    HStack(alignment: .top, spacing: 22) {
                        Icon(l.icon, size: 34).opacity(0.75)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: l.main.isEmpty ? l.label : l.main).font(.system(size: 27, weight: .semibold))
                            let more = l.more.filter { !$0.isEmpty }.joined(separator: "   ")
                            if !more.isEmpty { Text(verbatim: more).font(.tvDetail).opacity(0.65) }
                        }
                        Spacer(minLength: 0)
                        if l.count > 1 { Text(verbatim: "\(l.count)").font(.tvFacts).opacity(0.65) }
                    }
                    .lineLimit(1)
                }
            }
            .monospacedDigit().multilineTextAlignment(.leading).foregroundStyle(.white).padding(34).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.plate, in: .rect(cornerRadius: 28, style: .continuous)).clipShape(.rect(cornerRadius: 28, style: .continuous))
                // It rises as a picture does: so large a plate turned white would blind.
                .hoverEffect(.highlight)
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("detail.mediainfo")
        .fullScreenCover(isPresented: $isOpen) { MediaInfoPanel(info: info) }
    }

    private var list: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 34, verticalSpacing: 20) {
            ForEach(facts) { f in
                GridRow {
                    Text(verbatim: f.label).foregroundStyle(.white.opacity(0.5)).lineLimit(1).fixedSize()
                    Text(verbatim: f.values.map(\.0).joined(separator: L("common.listSep"))).foregroundStyle(.white.opacity(0.9)).lineLimit(3)
                }
            }
        }
        .font(.tvFacts).padding(34)
        .accessibilityElement(children: .combine)
    }
}

/// 媒体信息 whole: the file, its picture, every sound and subtitle.
struct MediaInfoPanel: View {
    let info: MediaInfo
    var body: some View {
        Reader(title: L("detail.mediaInfo")) {
            if !info.name.isEmpty { Text(verbatim: info.name).font(.tvBody).foregroundStyle(.white.opacity(0.7)) }
            ForEach(info.cards) { c in
                let rows = c.rows.filter { !$0.0.isEmpty && !$0.1.isEmpty }
                if !rows.isEmpty {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(spacing: 18) {
                            Text(verbatim: c.title).font(.tvRow)
                            if !c.tag.isEmpty { Text(verbatim: c.tag).font(.tvDetail).foregroundStyle(.white.opacity(0.6)) }
                        }
                        Grid(alignment: .topLeading, horizontalSpacing: 40, verticalSpacing: 14) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                                GridRow {
                                    Text(verbatim: r.0).foregroundStyle(.white.opacity(0.55)).frame(width: 330, alignment: .leading)
                                    Text(verbatim: r.1).foregroundStyle(.white.opacity(0.95)).frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        .font(.tvBody).monospacedDigit()
                    }
                    .padding(.top, 14)
                }
            }
        }
    }
}

/// Genres, studios, tags: those that lead to a list the app has.
struct LinkRow: View {
    let links: [(String, Route)]
    @Environment(Router.self) private var router
    init(genres: [(String, Route)], facts: [Fact]) {
        var seen = Set<String>()
        links = (genres + facts.flatMap { f in f.values.compactMap { v in v.1.map { (v.0, $0) } } }).filter { l in
            // People have faces in a row of their own.
            if case .person = l.1 { return false }
            return Screens.has(l.1) && seen.insert(l.0).inserted
        }
    }
    var body: some View {
        if !links.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 18) { ForEach(Array(links.enumerated()), id: \.offset) { _, l in Button(l.0) { router.push(l.1) }.buttonStyle(.glass).font(.system(size: 27, weight: .medium)) } }
            }
            .contentMargins(.horizontal, Measure.side, for: .scrollContent).scrollIndicators(.hidden).scrollClipDisabled().focusSection()
        }
    }
}
