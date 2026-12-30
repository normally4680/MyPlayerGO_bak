import SwiftUI

/// Full-bleed artwork under the status bar; the finger turns the pages, round
/// and round.
struct HomeHero: DynamicProperty {
    @Environment(Router.self) private var router
    @Environment(PlayerSession.self) private var session
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accent) private var accent

    /// `isWide`: words at the leading edge. `side`: the safe area at the sides,
    /// each its own: the artwork goes under it, the words don't.
    func callAsFunction(_ items: [HeroItem], height: CGFloat, isWide: Bool, side: EdgeInsets, fold: CGFloat? = nil, waits: Bool = false) -> HeroStage? {
        items.isEmpty && !waits ? nil : HeroStage(items: items, height: height, look: .init(height: height, isWide: isWide, side: side, fold: isWide ? fold : nil, type: type), words: { i in
            AnyView(HeroWords(item: i, height: height, isWide: isWide, side: side, fold: isWide ? fold : nil, open: { open(i) }, play: { play(i) })
                .environment(\.accent, accent).environment(\.dynamicTypeSize, type))
        }, open: open)
    }

    private func open(_ item: HeroItem) { router.push(item.tile.route) }

    private func play(_ item: HeroItem) { item.tile.play(session) }
}

struct HeroDots: View {
    let turn: HeroTurn
    let go: (Int) -> Void
    var body: some View { if turn.count > 1 { dots(turn.count, min(turn.index, turn.count - 1)) } }

    private func dots(_ count: Int, _ index: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule().fill(.ink1.opacity(i == index ? 0.9 : 0.25)).frame(width: i == index ? 18 : 6, height: 6)
            }
        }
        .motion(.glide, value: index)
        .padding(.vertical, 14).padding(.horizontal, 20).contentShape(.rect)
        .accessibilityElement()
        .accessibilityLabel(L("home.heroSlide", ["index": index + 1]))
        // VoiceOver turns the pages with a finger up or down.
        .accessibilityAdjustableAction { d in
            go(d == .increment ? 1 : -1)
        }
    }
}

/// What lies on the picture: lettering, facts, what it is about, the buttons.
private struct HeroWords: View {
    let item: HeroItem
    let height: CGFloat
    let isWide: Bool, side: EdgeInsets
    let fold: CGFloat?
    let open: () -> Void, play: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: isWide ? .leading : .center, spacing: 10) {
            TitleLogo(title: item.title, logo: item.logo, height: isWide ? min(120, height * 0.32) : 96, width: isWide ? 420 : 290, leading: isWide)
                .padding(.bottom, 2)
            if !item.line.isEmpty { Text(verbatim: item.line).font(.system(.subheadline, weight: .semibold)).monospacedDigit() }
            if item.rating > 0 || !item.facts.isEmpty {
                HStack(spacing: 12) {
                    if item.rating > 0 {
                        HStack(spacing: 4) {
                            Icon(.star, style: .solid, size: 15).foregroundStyle(Color(hex: "F5C518"))
                            Text(verbatim: String(format: "%.1f", item.rating)).fontWeight(.semibold)
                        }
                    }
                    ForEach(item.facts, id: \.self) { Text(verbatim: $0).lineLimit(1) }
                }
                .font(.system(.footnote, weight: .medium)).monospacedDigit().foregroundStyle(.ink1.opacity(0.86))
            }
            if !item.overview.isEmpty, !type.isAccessibilitySize {
                Text(verbatim: item.overview).font(.footnote).foregroundStyle(scheme == .dark ? .white.opacity(0.68) : .ink1.opacity(0.72)).lineLimit(2).lineSpacing(2)
                    .multilineTextAlignment(isWide ? .leading : .center).frame(maxWidth: isWide ? 480 : 340)
            }
            HStack(spacing: 12) {
                PrimaryButton(L("common.play"), icon: .play, action: play)
                RoundButton(.info, L("home.detail"), look: scheme == .dark ? .onPicture : .soft, action: open)
            }
            .padding(.top, 6)
        }
        .foregroundStyle(.ink1)
        .frame(maxWidth: fold.map { max(220, $0 - 52) }, alignment: .leading)
        .padding(.leading, (isWide ? 40 : Space.xl) + side.leading).padding(.trailing, (isWide ? 40 : Space.xl) + side.trailing)
        .padding(.bottom, 44)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isWide ? .bottomLeading : .bottom)
        .contentShape(.rect)
        .onTapGesture(perform: open)
        .accessibilityElement(children: .contain)
    }
}
