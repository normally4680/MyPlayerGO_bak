import SwiftUI

/// What lies on a card's picture.
struct TVArtwork: View {
    let image: String
    var shape: CardShape = .poster
    var icon: IconName = .film
    /// 0 to 1; nothing at 0.
    var progress = 0.0
    var watched = false
    /// Episodes still to be seen.
    var count = 0
    /// The film's lettering, for a wide picture that has none in it.
    var logo = ""
    /// Words on the picture itself: what it is, and where one is in it.
    var title = "", line = ""
    /// The picture has the name in it already.
    var namesItself = false
    /// Where else the picture may lie, and who knows of more places.
    var others: [String] = []
    var more: (@MainActor @Sendable () async -> [String])?

    var body: some View {
        Color.clear.aspectRatio(shape.aspect, contentMode: .fit)
            // Behind the picture: the name shows until it is there, and stays where there is none.
            .background(alignment: .bottom) {
                if shape != .thumb, !title.isEmpty { Text(verbatim: title).font(.tvCard).foregroundStyle(.white.opacity(0.85)).lineLimit(3).multilineTextAlignment(.center).padding(18).frame(maxWidth: .infinity) }
            }
            .overlay { RemoteImage(image, icon: icon, adapts: true, others: others, more: more) }
            .overlay { if shape == .thumb, !title.isEmpty { CardWords(title: namesItself ? "" : title, line: line, logo: image.isEmpty ? "" : logo, progress: progress) } else if shape == .thumb, !logo.isEmpty, !image.isEmpty { WideLogo(address: logo, lift: progress > 0 ? 16 : 0) } }
            .overlay(alignment: .bottom) {
                if progress > 0, shape != .thumb || title.isEmpty {
                    LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom).frame(height: 70)
                        .overlay(alignment: .bottom) { SeenLine(value: progress).padding(.horizontal, 18).padding(.bottom, 18) }
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .topTrailing) {
                Group {
                    if watched {
                        Icon(.check, size: 24).foregroundStyle(.black).frame(width: 36, height: 36).background(.white, in: .circle)
                            .accessibilityElement().accessibilityLabel(L("kit.watched"))
                    } else if count > 0 {
                        Text(verbatim: count > 999 ? "999+" : "\(count)").font(.system(size: 22, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                            .padding(.horizontal, 11).frame(minWidth: 36, minHeight: 36).background(.black.opacity(0.6), in: .capsule)
                    }
                }
                .padding(12).transition(.opacity)
            }
            .clipShape(.rect(cornerRadius: Measure.radius, style: .continuous))
            .motion(.quick, value: watched)
            .motion(.quick, value: progress)
    }
}

/// How far a film was watched.
struct SeenLine: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            Capsule().fill(.white.opacity(0.35)).overlay(alignment: .leading) { Capsule().fill(.white).frame(width: max(g.size.height, g.size.width * min(1, max(0, value)))) }
        }
        .frame(height: 6)
        .accessibilityElement().accessibilityValue(Text(verbatim: "\(Int(value * 100)) %"))
    }
}

/// At the foot of a wide picture, as the TV app has it: the lettering or the
/// name, and in one line how far it was seen and what is left.
private struct CardWords: View {
    let title: String, line: String, logo: String
    let progress: Double
    @State private var image: UIImage?
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.72), location: 1)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 8) {
                if let i = image ?? (logo.isEmpty ? nil : ImageStore.shared.cached(logo)?.image) {
                    let s = TitleLogo.fit(i.size, 180, 56)
                    Image(uiImage: Lettering.shared.light(i) ?? i).resizable().interpolation(.high).frame(width: s.width, height: s.height).transition(.opacity)
                } else if !title.isEmpty { Text(verbatim: title).font(.tvCard.weight(.semibold)).lineLimit(1) }
                if progress > 0 || !line.isEmpty {
                    HStack(spacing: 10) {
                        if progress > 0 {
                            Icon(.play, style: .solid, size: 18)
                            SeenLine(value: progress).frame(width: 44)
                        }
                        Text(verbatim: line).font(.system(size: 21, weight: .medium)).monospacedDigit().lineLimit(1)
                    }
                    .foregroundStyle(.white.opacity(0.78))
                }
            }
            .foregroundStyle(.white).padding(16)
        }
        .task(id: logo) {
            guard !logo.isEmpty else { image = nil; return }
            let e = await ImageStore.shared.load(logo, pixels: 480)
            if !Task.isCancelled { withMotion(.fade) { image = e?.image } }
        }
    }
}

/// Lettering at the foot of a wide picture.
private struct WideLogo: View {
    let address: String
    let lift: CGFloat
    @State private var image: UIImage?
    var body: some View {
        GeometryReader { g in
            if let image = image ?? ImageStore.shared.cached(address)?.image {
                let s = TitleLogo.fit(image.size, g.size.width * 0.5, g.size.height * 0.34)
                ZStack(alignment: .bottomLeading) {
                    LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                    Image(uiImage: Lettering.shared.light(image) ?? image).resizable().interpolation(.high).frame(width: s.width, height: s.height)
                        .padding(20).padding(.bottom, lift).shadow(color: .black.opacity(0.45), radius: 8, y: 1)
                }
                .transition(.opacity)
            }
        }
        .task(id: address) { let e = await ImageStore.shared.load(address, pixels: 480); if !Task.isCancelled { withMotion(.fade) { image = e?.image } } }
    }
}

/// Where a card's words stand. A film's poster says its name itself.
enum CardPlace { case below, inside }

/// A picture and its words, below it or on it. The picture rises under the focus,
/// as the system does it; a long press opens `menu`.
struct TVCard<Menu: View>: View {
    let title: String
    var subtitle = ""
    let art: TVArtwork
    var words = CardPlace.below
    /// The large picture of the page it opens.
    var ahead = ""
    let action: () -> Void
    @ViewBuilder let menu: Menu
    @FocusState private var isFocused: Bool
    /// Kept beside the view: it changes with every step of a scroll.
    private final class Place { var frame = CGRect.zero }
    @State private var place = Place()

    var body: some View {
        Button {
            // On its way already.
            guard !Growth.shared.isMoving else { return }
            if !ahead.isEmpty, !Motion.isReduced, place.frame.width > 0 { Growth.shared.pressed = .init(frame: place.frame, poster: art.image, wide: ahead) }
            action()
            Growth.shared.pressed = nil
        } label: {
            picture
                // Its own size around its middle: on the screen it is lifted, and by how much changes on the way.
                .onGeometryChange(for: CGRect.self) { g in let f = g.frame(in: .global), s = g.size; return CGRect(x: f.midX - s.width / 2, y: f.midY - s.height / 2, width: s.width, height: s.height) } action: { place.frame = $0 }
                .hoverEffect(.highlight)
            if words == .below {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.tvCard).foregroundStyle(isFocused ? .white : .white.opacity(0.82)).lineLimit(1)
                    // Keeps its height when it is empty: rows stay level.
                    Text(verbatim: subtitle.isEmpty ? " " : subtitle).font(.tvDetail).foregroundStyle(.white.opacity(0.55)).lineLimit(1).monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.borderless)
        .focused($isFocused)
        .contextMenu { menu }
        // Its page is there at once when it is opened.
        .task(id: isFocused) {
            guard isFocused, !ahead.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(200))
            if !Task.isCancelled { _ = await ImageStore.shared.load(ahead, pixels: StageArt.pixels) }
        }
        // Said also where it isn't written.
        .accessibilityElement(children: .ignore).accessibilityLabel([title, subtitle].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: ", ")).accessibilityAddTraits(.isButton)
    }

    private var picture: TVArtwork {
        guard words == .inside else { return art }
        var a = art
        (a.title, a.line) = (title, subtitle)
        return a
    }
}

/// A row that goes sideways. Its title stands over the first card.
struct Rail<Items: RandomAccessCollection, Card: View>: View where Items.Element: Identifiable {
    let title: String
    let shape: CardShape
    let items: Items
    /// Opens all of it, from a last card.
    var more: (() -> Void)?
    /// The first card, for a page that begins with it.
    var first: FocusState<Bool>.Binding?
    @ViewBuilder let card: (Items.Element) -> Card
    @FocusState private var at: Items.Element.ID?
    /// The card that has the focus, also when it has just gone from the row.
    @State private var held: Items.Element.ID?

    init(_ title: String, _ shape: CardShape = .poster, items: Items, more: (() -> Void)? = nil, first: FocusState<Bool>.Binding? = nil, @ViewBuilder card: @escaping (Items.Element) -> Card) {
        self.title = title; self.shape = shape; self.items = items; self.more = more; self.first = first; self.card = card
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            RowTitle(title)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Measure.gap) {
                    ForEach(items) { i in
                        Group { if let first, i.id == items.first?.id { card(i).frame(width: Measure.width(shape)).focused(first) } else { card(i).frame(width: Measure.width(shape)) } }
                            .focused($at, equals: i.id)
                    }
                    if let more { MoreCard(shape: shape, action: more).frame(width: Measure.width(shape)).accessibilityIdentifier("more." + title) }
                }
            }
            .contentMargins(.horizontal, Measure.side, for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
        // Down from any card goes to the next row, wherever its first card stands.
        .focusSection()
        .onChange(of: at) { _, now in if now != nil || items.contains(where: { $0.id == held }) { held = now } }
        .onChange(of: items.map(\.id)) { old, new in
            // A card becomes another one when its film is found, two become one when they are
            // the same show: the one in its place has the focus then, not nobody.
            guard let gone = held, !new.contains(gone), !new.isEmpty, let n = old.firstIndex(of: gone) else { return }
            held = nil
            let next = new[min(n, new.count - 1)]
            Task {
                // The old card has it a moment longer, and the new one may not be there yet.
                var kept = 0
                for _ in 0..<8 where kept < 2 {
                    if at == nil || at == gone { at = next; kept = 0 } else if at == next { kept += 1 } else { break }
                    try? await Task.sleep(for: .milliseconds(60))
                }
            }
        }
    }
}

/// The last card of a row: all of it.
struct MoreCard: View {
    let shape: CardShape
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Color.clear.aspectRatio(shape.aspect, contentMode: .fit)
                // Readable on any picture behind the page.
                .background(.white.opacity(0.07))
                .background(.ultraThinMaterial)
                .overlay {
                    VStack(spacing: 14) {
                        Icon(.chevronRight, size: 52)
                        Text(verbatim: L("search.showAll")).font(.tvCard)
                    }
                    .foregroundStyle(.white.opacity(0.85))
                }
                .clipShape(.rect(cornerRadius: Measure.radius, style: .continuous))
                .hoverEffect(.highlight)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(L("search.showAll"))
    }
}

/// A wall of cards in the columns of the rows: six posters or covers, five wide ones.
struct TVGrid<Content: View>: View {
    let shape: CardShape
    @ViewBuilder let content: Content
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Measure.gap, alignment: .top), count: shape == .thumb ? 5 : 6), alignment: .leading, spacing: 48) { content }
            .padding(.horizontal, Measure.side)
    }
}
