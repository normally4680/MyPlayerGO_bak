import SwiftUI

/// The frame of every page about one work, laid out as the TV app's. The first
/// screen is its picture; the words keep to the left third, who plays stands at
/// the right, the next row looks in. The rest comes when one goes down: the
/// picture steps back and the name stays on top.
struct DetailPage<Head: View, Content: View>: View {
    let backdrop: String
    let poster: String
    var icon: IconName = .film
    /// A picture is still looked for: nothing stands in for it yet.
    var awaitsArt = false
    /// How high the title of the first row stands over its pictures, with the gap: only these look in.
    var firstTitle: CGFloat = 60
    /// What stays on top further down.
    var name = "", logo = ""
    /// Who plays in it.
    var cast: [String] = []
    /// 播放: it has the focus at first, and whenever one comes up from the rows.
    let play: FocusState<Bool>.Binding
    @ViewBuilder let head: Head
    @ViewBuilder let content: Content

    @State private var isPast = false
    /// The words come once the picture has grown.
    @State private var hasWords = Motion.isReduced
    @State private var hasBegun = false
    @State private var playHadFocus = false
    @State private var side = Fold.Side()
    @State private var at: CGFloat = 0
    @State private var place = ScrollPosition(edge: .top)
    @State private var headHasFocus = false
    @FocusState private var contentHasFocus: Bool
    @Environment(\.page) private var page
    private var fold: CGFloat { 1042 - firstTitle }
    /// Where the page stands once one went down: the first row's title below the edge.
    private var below: CGFloat { fold - 210 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            DetailArt(backdrop: backdrop, poster: poster, icon: icon, awaits: awaitsArt, isPast: isPast)
            ScrollView {
                // Not lazy: a row that isn't there can't take the focus on the way up.
                VStack(alignment: .leading, spacing: Measure.rows) {
                    VStack(alignment: .leading, spacing: 16) { head }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: fold - Measure.rows, alignment: .bottomLeading)
                        .overlay(alignment: .bottomTrailing) { starring }
                        .padding(.horizontal, Measure.side)
                        // Not quite nothing: the focus can't go back to what is invisible.
                        .opacity(isPast || !hasWords ? 0.015 : 1)
                        .overlay(alignment: .bottom) { NameOnTop(title: name, logo: logo).opacity(isPast ? 1 : 0).allowsHitTesting(false) }
                        .motion(.fade, value: isPast)
                        .onPreferenceChange(HeadFocus.self) { headHasFocus = $0 }.focusSection().defaultFocus(play, true, priority: .userInitiated)
                    VStack(alignment: .leading, spacing: Measure.rows) { content }.environment(\.isPastTheTop, isPast).frame(maxWidth: .infinity, alignment: .leading).focused($contentHasFocus)
                }
                .padding(.bottom, Measure.bottom)
                // A short page goes up as far as a long one.
                .frame(minHeight: below + 1080, alignment: .top)
            }
            .scrollPosition($place)
            .scrollTargetBehavior(Fold(below: below, side: side))
            .scrollClipDisabled()
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in at = y; if isPast != (y > 300) { isPast = y > 300 } }
            // Neither has it while a menu or a panel is open: then nothing moves.
            .onChange(of: headHasFocus || play.wrappedValue) { _, on in if on { go(down: false) } }
            .onChange(of: contentHasFocus) { _, on in if on { go(down: true) } }
            .ignoresSafeArea()
        }
        // From further down 返回 leads to the top first, as in the TV app.
        // From the top the page goes back into the card it came out of.
        .onExitCommand(perform: isPast ? { play.wrappedValue = true } : growsBack ? { leave() } : nil)
        .environment(\.liftsVeil, true)
        .toolbar(.hidden, for: .tabBar)
        .task {
            guard !hasWords else { return }
            // Once the picture lies still.
            for _ in 0..<60 where Growth.shared.isMoving { try? await Task.sleep(for: .milliseconds(30)) }
            withAnimation(.easeOut(duration: 0.4)) { hasWords = true }
        }
        // A page that wasn't opened by a press has the focus nowhere: the tabs had it, and are gone.
        // And the story may be there before 播放 is, and get it. Once 播放 had it, it goes where one leads it.
        .onChange(of: play.wrappedValue) { _, on in if on { playHadFocus = true } }
        .task {
            guard !hasBegun else { return }
            hasBegun = true
            for wait in [80, 250, 600, 1200] where !playHadFocus && !contentHasFocus {
                try? await Task.sleep(for: .milliseconds(wait))
                guard !Task.isCancelled else { return }
                if !playHadFocus, !contentHasFocus { play.wrappedValue = true }
            }
            // Before tvOS 27 the story takes it from 播放 again while the page comes in.
            if #unavailable(tvOS 27) {
                var held = 0
                for _ in 0..<12 where held < 4 {
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled, !contentHasFocus else { return }
                    held = play.wrappedValue ? held + 1 : 0
                    if held == 0 { play.wrappedValue = true }
                }
            }
        }
    }

    private var growsBack: Bool { !Motion.isReduced && !backdrop.isEmpty && Growth.shared.origin(of: page) != nil }

    private func leave() {
        guard let page, !Growth.shared.isMoving else { return }
        Growth.shared.shrink(page) { Router.shared.pop() }
    }

    @ViewBuilder private var starring: some View {
        if !cast.isEmpty {
            (Text(verbatim: L("tv.detail.starring") + "  ").foregroundStyle(.white.opacity(0.55)) + Text(verbatim: cast.prefix(3).joined(separator: L("common.listSep"))).foregroundStyle(.white.opacity(0.85)))
                .font(.tvCard).lineLimit(2).multilineTextAlignment(.leading)
                .shadow(color: .black.opacity(0.4), radius: 8)
                .frame(width: 430, alignment: .leading).padding(.bottom, 60)
        }
    }

    private func go(down: Bool) {
        side.isBelow = down
        guard down ? at < below - 1 : at > 1 else { return }
        withAnimation(Motion.isReduced ? .easeOut(duration: 0.2) : .smooth(duration: 0.45)) { place.scrollTo(y: down ? below : 0) }
        // Before tvOS 27 the system's own scrolling to what has the focus may end it half way.
        if !down, #unavailable(tvOS 27) {
            Task {
                for n in 0..<4 {
                    try? await Task.sleep(for: .milliseconds(n == 0 ? 520 : 250))
                    guard !side.isBelow, at > 1 else { return }
                    withAnimation(.smooth(duration: 0.3)) { if n % 2 == 0 { place.scrollTo(edge: .top) } else { place.scrollTo(y: 0) } }
                }
            }
        }
    }
}

/// The lettering in the middle of the upper edge.
private struct NameOnTop: View {
    let title: String, logo: String
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            if let i = image ?? (logo.isEmpty ? nil : ImageStore.shared.cached(logo)?.image) {
                let s = TitleLogo.fit(i.size, 420, 100)
                Image(uiImage: Lettering.shared.light(i) ?? i).resizable().interpolation(.high).frame(width: s.width, height: s.height)
            } else { Text(verbatim: title).font(.system(size: 44, weight: .bold)).foregroundStyle(.white).lineLimit(1) }
        }
        .frame(maxWidth: .infinity).frame(height: 110)
        .task(id: logo) {
            guard !logo.isEmpty else { image = nil; return }
            let e = await ImageStore.shared.load(logo, pixels: 1080)
            if !Task.isCancelled { image = e?.image }
        }
        .accessibilityHidden(true)
    }
}

/// One of the buttons or the story over the picture has the focus. They say so
/// themselves: a `FocusState` around others that have their own hears nothing.
struct HeadFocus: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// The first screen is seen whole or not at all. The focus says which of the
/// two it is: how far the system itself would scroll depends on the card.
private struct Fold: ScrollTargetBehavior {
    /// Asked while the focus moves: a copy would still say where it was.
    final class Side { var isBelow = false }
    let below: CGFloat, side: Side
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        if !side.isBelow { target.rect.origin.y = 0 } else if target.rect.minY < below + 200 { target.rect.origin.y = below }
    }
}

/// The wide picture from edge to edge. Without one the poster stands whole at
/// the side, on itself out of focus; without any the page is plain.
private struct DetailArt: View {
    let backdrop: String, poster: String, icon: IconName
    let awaits: Bool, isPast: Bool
    @State private var haze: UIImage?

    var body: some View {
        ZStack {
            AmbientBackground()
            if !backdrop.isEmpty {
                StageArt(image: backdrop, before: poster, isPast: isPast, isWhole: true).id(backdrop).transition(.opacity)
            } else if !awaits {
                ZStack {
                    if let haze {
                        Color.clear.overlay { Image(uiImage: haze).resizable().aspectRatio(contentMode: .fill) }.clipped().overlay(.black.opacity(0.55)).ignoresSafeArea().transition(.opacity)
                    }
                    Group {
                        if poster.isEmpty { Icon(icon, size: 260).foregroundStyle(.white.opacity(0.08)).frame(width: 460, height: 690) } else {
                            RemoteImage(poster, icon: icon).frame(width: 460, height: 690).clipShape(.rect(cornerRadius: 24, style: .continuous)).shadow(color: .black.opacity(0.4), radius: 40, y: 18)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing).padding(.trailing, 140).padding(.bottom, 90).ignoresSafeArea()
                    .opacity(isPast ? 0 : 1)
                }
                .transition(.opacity)
                .task(id: poster) {
                    if poster.isEmpty { withMotion(.fade) { haze = nil } }
                    guard !poster.isEmpty, let e = await ImageStore.shared.load(poster, pixels: 480), !Task.isCancelled else { return }
                    withMotion(.fade) { haze = Haze.shared.of(e.image) }
                }
            }
        }
        .motion(.fade, value: backdrop)
        .motion(.fade, value: awaits)
        .motion(.layout, value: isPast)
        .accessibilityHidden(true)
    }
}

/// What changes when another episode comes into the page: the old words go to
/// one side, the new ones come from the other. The picture fades.
struct Exchange<Content: View>: View {
    let id: String
    /// 1: the next, -1: one before.
    let way: Int
    @ViewBuilder let content: Content
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 16) { content }.frame(maxWidth: .infinity, alignment: .leading).id(id)
                .transition(Motion.isReduced ? .opacity : .asymmetric(insertion: .offset(x: 60 * CGFloat(way)).combined(with: .opacity), removal: .offset(x: -60 * CGFloat(way)).combined(with: .opacity)))
        }
    }
}
