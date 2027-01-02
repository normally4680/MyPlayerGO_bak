import SwiftUI

/// A channel's logo on its tile. White marks get a dark plate and black ones
/// a light plate where they would vanish; a logo with a background of its own
/// fills the tile. Without one: a flat colour and an icon.
struct LogoTile: View {
    let address: String
    var radius: CGFloat = Radius.thumb
    /// How much of the tile stays free around the marks.
    var pad: CGFloat = 0.15
    @State private var shown: (address: String, image: UIImage, tone: String)?
    @Environment(\.displayScale) private var scale
    @State private var size = CGSize.zero

    private struct Request: Hashable { var address: String; var pixels: Int }

    private var current: (image: UIImage, tone: String)? {
        if let shown, shown.address == address { return (shown.image, shown.tone) }
        // Seen before: at once, without a blink.
        guard !address.isEmpty, let t = LogoTones.shared[address], let e = ImageStore.shared.cached(address) else { return nil }
        return (e.image, t)
    }

    private func plate(_ tone: String?) -> Color {
        #if os(tvOS)
        // The light behind the page comes through, but not under dark marks.
        if tone != "dark" { return .white.opacity(0.1) }
        #endif
        return switch tone {
        case "light": .dynamic("2c2e33", "26282c")
        case "dark": .dynamic("f1f1f3", "e4e5e8")
        default: .dynamic("f1f1f3", "26282c")
        }
    }

    /// A picture nearly as wide as the tile fills it.
    private func fills(_ i: UIImage) -> Bool {
        guard size.height > 0, i.size.height > 0 else { return false }
        let r = (i.size.width / i.size.height) / (size.width / size.height)
        return 0.7...1.45 ~= r
    }

    var body: some View {
        let c = current, clip = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            Rectangle().fill(plate(c?.tone))
            if let c {
                let opaque = c.tone == "opaque", full = opaque && fills(c.image)
                Color.clear.overlay {
                    Image(uiImage: c.image).resizable().aspectRatio(contentMode: full ? .fill : .fit)
                        .clipShape(.rect(cornerRadius: opaque && !full ? radius * 0.6 : 0, style: .continuous))
                }
                .padding(.horizontal, full ? 0 : opaque ? 5 : size.width * pad).padding(.vertical, full ? 0 : opaque ? 5 : size.height * pad)
                .transition(.opacity)
            } else {
                Icon(.tv).font(.system(size: max(13, size.height * 0.36))).foregroundStyle(.ink4).transition(.opacity)
            }
        }
        .dynamicTypeSize(.large)
        .clipShape(clip)
        .overlay { clip.strokeBorder(.hairline, lineWidth: 0.5) }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .task(id: Request(address: address, pixels: Int(max(size.width, size.height) * scale))) { await load() }
        .accessibilityHidden(true)
    }

    private func load() async {
        guard !address.isEmpty, size.width > 0, shown?.address != address, !LogoTones.shared.isMissing(address) else { return }
        let had = current != nil
        guard let e = await ImageStore.shared.load(address, pixels: Int(max(size.width, size.height) * scale)) else {
            if !Task.isCancelled { LogoTones.shared.markMissing(address) }
            return
        }
        let tone = await LogoTones.shared.tone(of: address)
        guard !Task.isCancelled else { return }
        if had { shown = (address, e.image, tone) } else { withMotion(.fade) { shown = (address, e.image, tone) } }
    }
}
