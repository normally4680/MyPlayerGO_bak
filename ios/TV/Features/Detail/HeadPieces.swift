import SwiftUI

/// What kind of film it is, and for whom.
struct KindLine: View {
    let kinds: [String]
    var certificate = ""
    var body: some View {
        let kinds = kinds.filter { !$0.isEmpty }
        if !kinds.isEmpty || !certificate.isEmpty {
            HStack(spacing: 14) {
                if !kinds.isEmpty { Text(verbatim: kinds.joined(separator: " · ")) }
                if !certificate.isEmpty { CertificateMark(text: certificate) }
            }
            .lineLimit(1).font(.tvCard).foregroundStyle(.white.opacity(0.92)).shadow(color: .black.opacity(0.3), radius: 8)
            .accessibilityElement(children: .combine)
        }
    }
}

private struct CertificateMark: View {
    let text: String
    var body: some View {
        Text(verbatim: text).font(.system(size: 19, weight: .semibold)).padding(.horizontal, 8).padding(.vertical, 1)
            .overlay { RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.white.opacity(0.6), lineWidth: 1.5) }
    }
}

/// Year, length, the ratings behind their sources' marks, 4K, Dolby Vision,
/// Atmos: all in one line.
struct FactLine: View {
    var facts: [String] = []
    var certificate = ""
    var scores: [Score] = []
    var features: [Feature] = []

    var body: some View {
        HStack(spacing: 18) {
            let known = facts.filter { !$0.isEmpty }
            if !known.isEmpty { Text(verbatim: known.joined(separator: " · ")) }
            if !certificate.isEmpty { CertificateMark(text: certificate) }
            ForEach(scores) { s in
                HStack(spacing: 9) { ScoreMark(source: s.source, height: 22); Text(verbatim: s.value).fontWeight(.semibold) }
                    .transition(.opacity)
                    .accessibilityElement(children: .ignore).accessibilityLabel(s.source + " " + s.value)
            }
            if !features.isEmpty { HStack(spacing: 14) { ForEach(features) { FormatMark(feature: $0).transition(.opacity) } } }
        }
        .motion(.fade, value: features)
        .lineLimit(1).font(.tvCard).monospacedDigit().foregroundStyle(.white.opacity(0.88))
        .shadow(color: .black.opacity(0.3), radius: 8)
        .frame(height: 36)
        .accessibilityElement(children: .combine).accessibilityIdentifier("detail.facts")
    }
}

/// The story in a few narrow lines. One that is cut off takes the focus, and a
/// press shows it whole, with the tagline.
struct Story: View {
    let title: String
    var tagline = ""
    let text: String
    var lines = 3
    var width: CGFloat = 680
    @State private var full: CGFloat = 0
    @State private var cut: CGFloat = 0
    @State private var isOpen = false

    var body: some View {
        if !text.isEmpty {
            Button { isOpen = true } label: {
                words(lines)
                    .background { words(nil).hidden().onGeometryChange(for: CGFloat.self) { $0.size.height } action: { full = $0 } }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cut = $0 }
                    .frame(maxWidth: width, alignment: .leading)
            }
            .buttonStyle(ReadStyle())
            .disabled(full <= cut + 2)
            .accessibilityIdentifier("detail.story")
            .fullScreenCover(isPresented: $isOpen) {
                Reader(title: title) {
                    if !tagline.isEmpty { Text(verbatim: tagline).font(.system(size: 34, weight: .semibold)).foregroundStyle(.white) }
                    Text(verbatim: text).font(.system(size: 33)).lineSpacing(12).foregroundStyle(.white.opacity(0.85))
                }
            }
        }
    }

    private func words(_ limit: Int?) -> some View {
        Text(verbatim: text).font(.tvCard).lineSpacing(4).foregroundStyle(.white.opacity(0.64)).lineLimit(limit).multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).shadow(color: .black.opacity(0.3), radius: 8)
    }
}

/// Words that can be opened: a bed under them while they have the focus. The
/// system has none that leaves a paragraph on a picture alone otherwise.
struct ReadStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Bed(configuration: configuration) }
    private struct Bed: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused
        var body: some View {
            configuration.label
                .background { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.white.opacity(isFocused ? 0.16 : 0)).padding(.horizontal, -22).padding(.vertical, -14) }
                .scaleEffect(isFocused && !configuration.isPressed && !Motion.isReduced ? 1.015 : 1, anchor: .leading)
                .preference(key: HeadFocus.self, value: isFocused)
                .motion(.quick, value: isFocused).motion(.press, value: configuration.isPressed)
        }
    }
}

/// Something to read over the whole screen; the ring moves it up and down.
struct Reader<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @State private var place = ScrollPosition(edge: .top)
    @State private var at: CGFloat = 0
    @State private var most: CGFloat = 0
    @FocusState private var isFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                Text(verbatim: title).font(.tvPage).foregroundStyle(.white).lineLimit(2).accessibilityAddTraits(.isHeader)
                content
            }
            .frame(maxWidth: 1240, alignment: .leading).frame(maxWidth: .infinity).padding(.vertical, 120)
        }
        .scrollPosition($place)
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: [CGFloat].self) { [$0.contentOffset.y + $0.contentInsets.top, max(0, $0.contentSize.height + $0.contentInsets.top + $0.contentInsets.bottom - $0.containerSize.height)] } action: { _, v in (at, most) = (v[0], v[1]) }
        .mask { LinearGradient(stops: [.init(color: .black.opacity(at > 8 ? 0 : 1), location: 0), .init(color: .black, location: 0.1), .init(color: .black, location: 0.88), .init(color: .black.opacity(at < most - 8 ? 0 : 1), location: 1)], startPoint: .top, endPoint: .bottom) }
        .ignoresSafeArea()
        .focusable().focused($isFocused).focusEffectDisabled()
        .onMoveCommand { d in
            guard d == .up || d == .down else { return }
            withAnimation(Motion.isReduced ? .easeOut(duration: 0.15) : .smooth(duration: 0.4)) { place.scrollTo(y: min(most, max(0, at + (d == .down ? 420 : -420)))) }
        }
        .onAppear { isFocused = true }
        .presentationBackground { Rectangle().fill(.ultraThickMaterial).overlay(.black.opacity(0.3)).ignoresSafeArea() }
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("detail.reader")
    }
}

// MARK: Buttons

/// 播放, or 继续播放 with how far it was seen and the time left.
struct PlayButton: View {
    let title: String
    var detail = ""
    var progress = 0.0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Icon(.play, style: .solid, size: 34)
                Text(verbatim: title).fontWeight(.semibold).contentTransition(.opacity)
                if progress > 0 {
                    // In the button's own colours: they turn round with the focus.
                    Capsule().fill(.primary.opacity(0.28)).overlay(alignment: .leading) { Capsule().fill(.primary).frame(width: max(6, 80 * min(1, progress))) }.frame(width: 80, height: 6)
                }
                if !detail.isEmpty { Text(verbatim: detail).fontWeight(.medium).opacity(0.75).monospacedDigit().contentTransition(.opacity) }
            }
            .font(.system(size: 29)).lineLimit(1)
        }
        .buttonStyle(PictureButtonStyle())
        .motion(.quick, value: title + detail)
        .accessibilityLabel(detail.isEmpty ? title : title + ", " + detail)
        .accessibilityIdentifier("detail.play")
    }
}

/// An icon in a round button; what it does stands below while it has the focus.
struct Disc: View {
    let icon: IconName, label: String
    var isOn = false
    let action: () -> Void
    @FocusState private var isFocused: Bool
    init(_ icon: IconName, _ label: String, isOn: Bool = false, action: @escaping () -> Void) { (self.icon, self.label, self.isOn, self.action) = (icon, label, isOn, action) }

    var body: some View {
        Button(action: action) { DiscIcon(icon: icon, isOn: isOn) }
            .buttonStyle(PictureButtonStyle(isRound: true)).focused($isFocused)
            .modifier(Caption(text: label, isShown: isFocused)).preference(key: HeadFocus.self, value: isFocused)
            .accessibilityLabel(label).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The same with a menu behind it: a choice, and its value.
struct DiscMenu<M: View>: View {
    let icon: IconName, label: String
    var value = ""
    var isSet = false
    @ViewBuilder let menu: M
    @FocusState private var isFocused: Bool

    var body: some View {
        Menu { menu } label: { DiscIcon(icon: icon, isOn: isSet) }
            .menuStyle(.button).buttonStyle(PictureButtonStyle(isRound: true)).focused($isFocused)
            .modifier(Caption(text: value.isEmpty ? label : label + "  " + value, isShown: isFocused)).preference(key: HeadFocus.self, value: isFocused)
            .accessibilityLabel(label).accessibilityValue(value)
    }
}

private struct DiscIcon: View {
    let icon: IconName, isOn: Bool
    var body: some View { Icon(icon, style: isOn ? .solid : .line, size: 34).frame(width: 40, height: 40).motion(.quick, value: isOn) }
}

private struct Caption: ViewModifier {
    let text: String, isShown: Bool
    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            Text(verbatim: text).font(.tvDetail).foregroundStyle(.white.opacity(0.85)).shadow(color: .black.opacity(0.5), radius: 6).lineLimit(1).fixedSize()
                .frame(height: 30).offset(y: 48).opacity(isShown ? 1 : 0).motion(.quick, value: isShown).accessibilityHidden(true)
        }
    }
}

/// A choice inside 更多, with what is chosen now below its name.
struct SubMenu<M: View>: View {
    let icon: IconName, label: String, value: String
    @ViewBuilder let menu: M
    var body: some View {
        Menu { menu } label: { Label(label, icon: icon); Text(verbatim: value) }
    }
}

/// The buttons in one line, with room below for their names.
struct ActionRow<C: View>: View {
    @ViewBuilder let content: C
    var body: some View { HStack(spacing: 22) { content }.padding(.top, 14).padding(.bottom, 46) }
}

/// Something went wrong, in its own words, and once more.
struct Trouble: View {
    let text: String
    let retry: () -> Void
    var body: some View {
        HStack(spacing: 24) {
            Label { Text(verbatim: text).lineLimit(2) } icon: { Icon(.circleAlert, size: 32) }.font(.tvBody).foregroundStyle(.bad)
            Button(L("common.retry"), action: retry).buttonStyle(.glass).accessibilityIdentifier("detail.retry")
        }
        .frame(maxWidth: 1300, alignment: .leading)
    }
}
