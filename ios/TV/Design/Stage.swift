import Observation
import SwiftUI

/// The suggestion a page begins with, and its picture.
@Observable
final class Stage {
    private(set) var item: HeroItem?
    @ObservationIgnored private var coming: Task<Void, Never>?

    /// With its picture there already.
    func change(to next: HeroItem) { coming?.cancel(); item = next }

    func show(_ next: HeroItem?, at once: Bool = false) {
        coming?.cancel()
        guard let next, next.id != item?.id else { return }
        if once || item == nil { item = next; return }
        coming = Task {
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            // Never a flash of nothing: the picture is there before the change.
            _ = await ImageStore.shared.load(next.image, pixels: StageArt.pixels)
            guard !Task.isCancelled else { return }
            withAnimation(Motion.isReduced ? .easeOut(duration: 0.2) : .easeInOut(duration: 0.55)) { item = next }
        }
    }
}

/// Suggestions large at the top, which turn by themselves; below them rows of
/// cards on the ground all pages share. The picture belongs to the page and
/// goes up with it.
struct StagePage<Rows: View, Bare: View>: View {
    let stage: Stage
    let heroes: [HeroItem]
    /// There are no rows: `bare` says why.
    var isBare = false
    @ViewBuilder let rows: Rows
    @ViewBuilder let bare: Bare
    @State private var index = 0
    @State private var turning: Task<Void, Never>?
    /// Where the next one comes from: 1 from the right, -1 from the left, 0 it is just there.
    @State private var way = 0
    @State private var isPast = false
    @State private var place = ScrollPosition(edge: .top)
    @FocusState private var focus: Focus?
    @Environment(\.scenePhase) private var phase
    @Environment(\.isOpenPage) private var isOpen
    @Environment(PlayerSession.self) private var session
    @Environment(Router.self) private var router

    private enum Focus { case play, page, next }
    private static var height: CGFloat { 760 }
    /// Seconds a suggestion stays.
    private static var pause: Double { 9 }
    private var turns: Bool { isOpen && !isPast && phase == .active && !session.isPresented && heroes.count > 1 && !Motion.isReduced }
    private var hero: HeroItem? { heroes.isEmpty ? nil : heroes[min(index, heroes.count - 1)] }

    var body: some View {
        ZStack(alignment: .topLeading) {
            AmbientBackground()
            if isBare { bare.transition(.opacity) } else {
                ScrollView {
                    // The top is always there: from the lowest row 返回 gives it the focus.
                    VStack(alignment: .leading, spacing: Measure.rows) {
                        if let hero { top(hero) } else { Color.clear.frame(height: 100) }
                        LazyVStack(alignment: .leading, spacing: Measure.rows) { rows }
                    }
                    .padding(.bottom, Measure.bottom)
                    .background(alignment: .top) {
                        HeroSlides(item: hero == nil ? nil : stage.item, way: way)
                            .frame(height: 1080)
                            .mask { LinearGradient(stops: [.init(color: .black, location: 0.62), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
                    }
                }
                .scrollPosition($place)
                .scrollTargetBehavior(RestAtTop())
                .scrollClipDisabled()
                .scrollIndicators(.hidden)
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 200 } action: { _, past in isPast = past }
                .ignoresSafeArea()
                .transition(.opacity)
            }
        }
        .motion(.fade, value: isBare)
        .onChange(of: heroes.map(\.id), initial: true) { if focus != nil || stage.item == nil || !isPast { index = min(index, max(0, heroes.count - 1)); if let hero, stage.item?.id != hero.id { stage.show(hero, at: stage.item == nil) } } }
        .onChange(of: focus) { _, f in
            guard f != nil, let hero else { return }
            // The focus alone would leave the film's words above the edge.
            withMotion(.layout) { place.scrollTo(y: 0) }
            stage.show(hero)
        }
        // From the rows 返回 leads to the top first; from there the system opens the sidebar.
        .onExitCommand(perform: focus == nil && hero != nil ? { focus = .play } : nil)
        .onChange(of: isPast) { _, past in if !past, let hero { stage.show(hero) } }
        .task(id: Turn(index: index, runs: turns)) {
            guard turns else { return }
            try? await Task.sleep(for: .seconds(Self.pause))
            if !Task.isCancelled { turn(1) }
        }
    }

    private struct Turn: Hashable { var index: Int; var runs: Bool }

    private func top(_ hero: HeroItem) -> some View {
        VStack(alignment: .leading, spacing: 34) {
            ZStack(alignment: .bottomLeading) { StageWords(item: hero).id(hero.id).transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.4).delay(0.42)), removal: .opacity.animation(.easeOut(duration: 0.16)))) }
            HStack(spacing: 28) {
                Button { hero.tile.play(session) } label: { HStack(spacing: 14) { Icon(.play, style: .solid, size: 32); Text(verbatim: L("common.play")) }.font(.system(size: 29, weight: .semibold)) }
                    .buttonStyle(PictureButtonStyle())
                    .focused($focus, equals: .play).accessibilityIdentifier("hero.play")
                Button { router.push(hero.tile.route) } label: { Icon(.info, size: 34).frame(width: 40, height: 40) }
                    .buttonStyle(PictureButtonStyle(isRound: true)).accessibilityLabel(L("home.detail"))
                    .focused($focus, equals: .page).accessibilityIdentifier("hero.page")
                if heroes.count > 1 {
                    Button { turn(1) } label: { Icon(.chevronRight, size: 34).frame(width: 40, height: 40) }
                        .buttonStyle(PictureButtonStyle(isRound: true)).focused($focus, equals: .next)
                        .accessibilityLabel(L("common.next")).accessibilityIdentifier("hero.next")
                }
                Spacer()
            }
            // As wide as the page: down from the tabs, which stand in the middle, leads here.
            .focusSection()
            .defaultFocus($focus, .play, priority: .userInitiated)
        }
        .padding(.horizontal, Measure.side)
        .overlay(alignment: .bottom) { if heroes.count > 1 { HeroPager(count: heroes.count, index: min(index, heroes.count - 1), seconds: turns ? Self.pause : 0, turn: turn).padding(.bottom, 4) } }
        .frame(height: Self.height, alignment: .bottomLeading).frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The next one, once its picture is there.
    private func turn(_ d: Int) {
        guard heroes.count > 1 else { return }
        let n = (index + d + heroes.count) % heroes.count, next = heroes[n]
        turning?.cancel()
        turning = Task {
            _ = await ImageStore.shared.load(next.image, pixels: StageArt.pixels)
            guard !Task.isCancelled, !isPast else { return }
            way = d
            withAnimation(Motion.isReduced ? .easeOut(duration: 0.2) : .spring(duration: 0.5, bounce: 0.12)) { index = n; stage.change(to: next) }
            ImageStore.shared.prefetch([heroes[(n + 1) % heroes.count].image], pixels: StageArt.pixels)
        }
    }
}

/// The pictures of the suggestions, as the TV app turns them: the edge between two
/// goes across the screen, and each picture moves only half as far as its edge.
private struct HeroSlides: View {
    let item: HeroItem?
    let way: Int
    @State private var now: HeroItem?
    @State private var next: HeroItem?
    @State private var part = 0.0
    @State private var from = 1.0
    private static let width: CGFloat = 1920

    var body: some View {
        ZStack {
            ForEach([now, next].compactMap(\.self)) { i in
                let at = i.id == now?.id ? -from * part : from * (1 - part)
                StageArt(image: i.image, sharp: i.sharp, isWhole: true)
                    .frame(width: Self.width, height: 1080)
                    .offset(x: -at * Self.width * 0.5)
                    .clipShape(.rect)
                    .offset(x: at * Self.width)
                    .transition(now == nil ? .opacity : .identity)
            }
        }
        .frame(width: Self.width, height: 1080)
        .onChange(of: item?.id, initial: true) { turn() }
    }

    private func turn() {
        guard let item, item.id != now?.id else { return }
        guard now != nil, way != 0, !Motion.isReduced else { withMotion(.fade) { now = item; next = nil; part = 0 }; return }
        // One that was still coming is there.
        if let n = next { now = n }
        guard item.id != now?.id else { next = nil; part = 0; return }
        (from, part, next) = (Double(way), 0, item)
        Task {
            // It has to stand beside the screen first.
            try? await Task.sleep(for: .milliseconds(20))
            guard next?.id == item.id else { return }
            withAnimation(.timingCurve(0.32, 0.04, 0.12, 1, duration: 0.82)) { part = 1 } completion: {
                guard next?.id == item.id else { return }
                (now, next, part) = (item, nil, 0)
            }
        }
    }
}

/// Never a little below its top. Further down the system decides: the row
/// before looks in at the upper edge.
struct RestAtTop: ScrollTargetBehavior {
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        if target.rect.minY < 160 { target.rect.origin.y = 0 }
    }
}

/// Artwork from edge to edge that melts into the page.
struct StageArt: View {
    static let pixels = 1920
    let image: String
    /// Under which our own matching finds a larger one.
    var sharp = ""
    /// A picture that is there already: its colours stand in meanwhile.
    var before = ""
    /// Further down on the page: it steps back.
    var isPast = false
    /// From edge to edge down to the foot, with a shade under the words only.
    var isWhole = false
    /// Else how much of the height it keeps before it melts.
    var keeps = 0.52
    @State private var shown: UIImage?
    @State private var tone = Color.canvas
    /// Its colours: what the picture melts into, and all there is further down.
    @State private var light: UIImage?
    @Environment(\.liftsVeil) private var liftsVeil

    var body: some View {
        ZStack {
            tone
            if let light = light ?? Ambience.known(image) ?? Ambience.known(before) { LightOf(image: light).transition(.opacity) }
            Color.clear.overlay(alignment: .top) {
                if let i = shown ?? ImageStore.shared.cached(image)?.image { Image(uiImage: liftsVeil ? i : Veil.over(i, image)).resizable().aspectRatio(contentMode: .fill).transition(.opacity) }
            }
            .clipped()
            .mask { if isWhole { Color.black } else { LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: keeps), .init(color: .black.opacity(0.35), location: keeps + 0.2), .init(color: .clear, location: 0.96)], startPoint: .top, endPoint: .bottom) } }
            .opacity(isPast ? 0 : 1)
            Group {
                if isWhole {
                    LinearGradient(stops: [.init(color: .black.opacity(0), location: 0.3), .init(color: .black.opacity(0.42), location: 0.62), .init(color: .black.opacity(0.86), location: 1)], startPoint: .top, endPoint: .bottom)
                    LinearGradient(stops: [.init(color: .black.opacity(0.5), location: 0), .init(color: .black.opacity(0.3), location: 0.28), .init(color: .black.opacity(0), location: 0.58)], startPoint: .leading, endPoint: .trailing)
                } else {
                    // Under the words.
                    LinearGradient(stops: [.init(color: tone.opacity(0.92), location: 0), .init(color: tone.opacity(0.55), location: 0.32), .init(color: tone.opacity(0), location: 0.66)], startPoint: .leading, endPoint: .trailing)
                }
            }
            .opacity(isPast ? 0 : 1)
        }
        .ignoresSafeArea()
        .motion(.layout, value: isPast)
        .task(id: image) {
            guard !image.isEmpty else { return }
            if !before.isEmpty, ImageStore.shared.cached(image) == nil, let l = await Ambience.light(of: before), light == nil { light = l }
            async let color = ImageStore.shared.tone(image)
            let e = await ImageStore.shared.load(image, pixels: Self.pixels)
            guard !Task.isCancelled else { return }
            withMotion(.fade) { shown = e?.image }
            if let l = await Ambience.light(of: image), !Task.isCancelled { withMotion(.fade) { light = l } }
            if let c = await color, !Task.isCancelled { withMotion(.fade) { tone = Color(uiColor: Self.page(c)) } }
            guard !sharp.isEmpty, let large = try? await Backend.shared.metaBackdrop(sharp), !large.isEmpty, let i = await ImageStore.shared.load(large, pixels: Self.pixels)?.image, !Task.isCancelled else { return }
            withMotion(.fade) { shown = i }
        }
        .accessibilityHidden(true)
    }

    /// The picture's colour, dark enough for white words.
    static func page(_ c: UIColor) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return UIColor(hue: h, saturation: min(0.5, s * 0.8), brightness: 0.09 + min(1, b) * 0.06, alpha: 1)
    }
}

/// Lettering, facts, and what it is about, over a stage.
struct StageWords: View {
    let item: HeroItem
    var lines = 3
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            StageTitle(title: item.title, logo: item.logo)
            HStack(spacing: 24) {
                if item.rating > 0 {
                    HStack(spacing: 8) {
                        Icon(.star, style: .solid, size: 26).foregroundStyle(Color(hex: "F5C518"))
                        Text(verbatim: String(format: "%.1f", item.rating)).fontWeight(.semibold)
                    }
                }
                if !item.line.isEmpty { Text(verbatim: item.line).fontWeight(.semibold) }
                ForEach(item.facts, id: \.self) { Text(verbatim: $0).lineLimit(1) }
            }
            .font(.tvFacts).monospacedDigit().foregroundStyle(.white.opacity(0.86))
            if !item.overview.isEmpty {
                Text(verbatim: item.overview).font(.tvCard).lineSpacing(4).foregroundStyle(.white.opacity(0.72)).lineLimit(lines).frame(maxWidth: 680, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .shadow(color: .black.opacity(0.25), radius: 10)
        .accessibilityElement(children: .combine)
    }
}

/// The film's own lettering, else its title large; it keeps its place meanwhile.
struct StageTitle: View {
    let title: String, logo: String
    var height: CGFloat = 190, width: CGFloat = 720
    @State private var image: UIImage?
    @State private var isMissing = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let i = image ?? (logo.isEmpty ? nil : ImageStore.shared.cached(logo)?.image) {
                let s = TitleLogo.fit(i.size, width, height)
                Image(uiImage: Lettering.shared.light(i) ?? i).resizable().interpolation(.high).frame(width: s.width, height: s.height)
                    .shadow(color: .black.opacity(0.35), radius: 14, y: 2).transition(.opacity)
            } else if logo.isEmpty || isMissing {
                Text(verbatim: title).font(.tvTitle).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.6).transition(.opacity)
            }
        }
        .frame(maxWidth: 1100, minHeight: height, maxHeight: height, alignment: .bottomLeading)
        .accessibilityElement().accessibilityLabel(title).accessibilityAddTraits(.isHeader)
        .task(id: logo) {
            isMissing = false; image = nil
            guard !logo.isEmpty else { return }
            let e = await ImageStore.shared.load(logo, pixels: 1080)
            if !Task.isCancelled { withMotion(.fade) { image = e?.image; isMissing = e == nil } }
        }
    }
}
