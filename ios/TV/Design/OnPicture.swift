import SwiftUI

/// A button on a picture, as the TV app has them: dark glass, white with the
/// focus. The system's own glass turns grey there.
struct PictureButtonStyle: ButtonStyle {
    var isRound = false
    /// What it opened is still there.
    var isOpen = false
    /// How dark the glass is: over a film hardly, the picture is dimmed there already.
    var tint = 0.5
    var height: CGFloat = 66
    static let overFilm = 0.15

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, isRound: isRound, isOpen: isOpen, tint: tint, height: height) }

    private struct Face: View {
        let configuration: Configuration
        let isRound: Bool, isOpen: Bool, tint: Double, height: CGFloat
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled
        @State private var width: CGFloat = 0
        /// A wide one grows by as many points as a round one, not into its neighbour.
        private var growth: CGFloat { width > 0 ? 1 + min(0.12, 14 / width) : 1 }
        var body: some View {
            configuration.label
                .foregroundStyle(isFocused ? .black : .white)
                .padding(.horizontal, isRound ? 0 : 30)
                .frame(minWidth: isRound ? height : nil).frame(height: height)
                .background { Capsule().fill(.white).opacity(isFocused ? 1 : 0) }
                .background { Capsule().fill(.white.opacity(isOpen && !isFocused ? 0.36 : 0)) }
                .glassEffect(.regular.tint(.black.opacity(tint)), in: .capsule)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 18, y: 10)
                .scaleEffect(configuration.isPressed ? 1 : isFocused ? growth : 1)
                .opacity(isEnabled || isOpen ? 1 : 0.5)
                .motion(.quick, value: isFocused).motion(.press, value: configuration.isPressed)
        }
    }
}

/// What a film is made in, small, in one line with its year: the resolution cut
/// out of a plate, Dolby's name over the format's, all else in a thin frame.
struct FormatMark: View {
    let feature: Feature
    private static let height: CGFloat = 22

    var body: some View {
        mark.fixedSize().foregroundStyle(.white.opacity(0.82)).accessibilityElement().accessibilityLabel(feature.title)
    }

    private var plate: RoundedRectangle { RoundedRectangle(cornerRadius: 5, style: .continuous) }

    @ViewBuilder private var mark: some View {
        switch feature.kind {
        case .dolbyVision, .atmos, .truehd, .digitalPlus, .digital:
            VStack(spacing: 0) {
                HStack(spacing: 3) {
                    DoubleD().frame(width: 15, height: 10.5)
                    Text(verbatim: "Dolby").font(.system(size: 16, weight: .medium))
                }
                .frame(height: 15)
                Text(verbatim: feature.label.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.7).frame(height: 11)
            }
        case .resolution:
            Text(verbatim: feature.label).font(.system(size: 17, weight: .heavy)).padding(.horizontal, 7).frame(height: Self.height)
                .blendMode(.destinationOut).background { plate }.compositingGroup()
        default:
            Text(verbatim: feature.label).font(.system(size: 16, weight: .semibold)).monospacedDigit().padding(.horizontal, 6).frame(height: Self.height)
                .overlay { plate.strokeBorder(lineWidth: 1.6) }
        }
    }
}

extension EnvironmentValues {
    /// False on the first screen of a page about one work: of the first row only the
    /// pictures look in, its title comes when one goes down.
    @Entry var isPastTheTop = true
}

/// The title of a row.
struct RowTitle: View {
    let text: String
    @Environment(\.isPastTheTop) private var isPast
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(verbatim: text).font(.tvRow).foregroundStyle(.white.opacity(0.66)).lineLimit(1).padding(.horizontal, Measure.side)
            .opacity(isPast ? 1 : 0).motion(.fade, value: isPast).accessibilityAddTraits(.isHeader)
    }
}
