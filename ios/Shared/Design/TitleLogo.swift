import CoreImage
import SwiftUI

/// The film's own lettering, else its title large.
struct TitleLogo: View {
    let title: String
    let logo: String
    var height: CGFloat = 96
    var width: CGFloat = 280
    var leading = false
    /// It is known whether there is lettering; until then the place stays empty.
    var isSettled = true
    /// The title in words: there is no lettering, or it took too long. Then the
    /// words stay: one after the other looked like a mistake.
    @State private var isMissing = false
    @State private var since = Date.now
    @State private var image: UIImage?
    @ScaledMetric(relativeTo: .title) private var scale: CGFloat = 1
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: leading ? .bottomLeading : .bottom) {
            if let image = image ?? cached {
                let s = Self.fit(image.size, width, height)
                // White lettering is dark on a light page.
                let dark = scheme == .light ? Lettering.shared.dark(image) : Lettering.shared.light(image), inks = scheme == .light && dark != nil
                Image(uiImage: dark ?? image).resizable().interpolation(.high).frame(width: s.width, height: s.height)
                    .shadow(color: inks ? .white.opacity(0.5) : .black.opacity(scheme == .light ? 0.4 : 0.3), radius: 10, y: inks ? 0 : 2)
                    .transition(.opacity)
            } else if logo.isEmpty && isSettled || isMissing {
                // The name of a file is one long word: it breaks after its dots.
                let isFile = title.split(separator: " ").contains { $0.count > 24 }
                Text(verbatim: isFile ? title.replacing(/[._\-]/) { $0.0 + "\u{200B}" } : title).font(.system(size: (isFile ? 24 : title.count > 12 ? 30 : 36) * min(scale, 1.4), weight: .bold)).foregroundStyle(scheme == .light ? .ink1 : .white)
                    .multilineTextAlignment(leading ? .leading : .center).lineLimit(3).minimumScaleFactor(0.7)
                    .shadow(color: scheme == .light ? .white.opacity(0.5) : .black.opacity(0.35), radius: 12, y: scheme == .light ? 0 : 2)
                    .transition(.opacity)
            } else { Color.clear.frame(width: 1, height: height * 0.7) }
        }
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isHeader)
        // Another match: the lettering of the one before isn't its title.
        .onChange(of: logo) { old, _ in if !old.isEmpty { image = nil; isMissing = false; since = .now } }
        .task(id: logo + (isSettled ? "" : "?")) {
            // Held here: the memory of all pictures may let it go.
            if let c = cached, !isMissing { image = c; return }
            if logo.isEmpty {
                // Remembered, so that lettering found right after doesn't push it out.
                if !isSettled { try? await Task.sleep(for: .seconds(2.5)) }
                if !Task.isCancelled { withMotion(.fade) { isMissing = true } }
                return
            }
            // A match found while the page was being read may bring its own.
            let wasMissing = isMissing
            if wasMissing, since.timeIntervalSinceNow > -6 { return }
            let late = Task {
                try? await Task.sleep(for: .seconds(2.5))
                if !Task.isCancelled, image == nil { withMotion(.fade) { isMissing = true } }
            }
            let e = await ImageStore.shared.load(logo, pixels: 840)
            late.cancel()
            guard !Task.isCancelled, !isMissing || wasMissing else { return }
            withMotion(.fade) { image = e?.image; isMissing = e == nil }
        }
    }

    private var cached: UIImage? { logo.isEmpty ? nil : ImageStore.shared.cached(logo)?.image }

    /// Every logo as heavy as the others: wide ones reach the width, square
    /// ones the height.
    static func fit(_ s: CGSize, _ w: CGFloat, _ h: CGFloat) -> CGSize {
        guard s.width > 0, s.height > 0 else { return .zero }
        let r = s.width / s.height
        let area = w * h * 0.52
        var out = CGSize(width: (area * r).squareRoot(), height: (area / r).squareRoot())
        let k = min(1, w / out.width, h / out.height)
        out.width *= k; out.height *= k
        return out
    }
}

/// Lettering made for a dark ground, for a light one.
final class Lettering {
    static let shared = Lettering()
    private final class Answer { let image: UIImage?; init(_ i: UIImage?) { image = i } }
    private let known = NSCache<UIImage, Answer>()
    private let context = CIContext(options: [.cacheIntermediates: false])

    init() { known.countLimit = 40 }

    /// White and grey lettering turned round, so that what is dark in it stays
    /// readable too; nil for one with colours, or dark already.
    func dark(_ image: UIImage) -> UIImage? { tone(image) > 0 ? turnedOnce(image) : nil }
    /// The other way round: black lettering on a dark ground.
    func light(_ image: UIImage) -> UIImage? { tone(image) < 0 ? turnedOnce(image) : nil }

    private func turnedOnce(_ image: UIImage) -> UIImage? {
        if let k = known.object(forKey: image) { return k.image }
        let out = turned(image)
        known.setObject(Answer(out), forKey: image)
        return out
    }
    private let tones = NSCache<UIImage, NSNumber>()
    /// 1: white or grey and light, -1: black or grey and dark, 0: with colours.
    private func tone(_ image: UIImage) -> Int {
        if let t = tones.object(forKey: image) { return t.intValue }
        let t = measured(image)
        tones.setObject(NSNumber(value: t), forKey: image)
        return t
    }

    private func turned(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let i = CIImage(cgImage: cg).applyingFilter("CIColorInvert").cropped(to: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        return context.createCGImage(i, from: i.extent).map { UIImage(cgImage: $0, scale: image.scale, orientation: image.imageOrientation) }
    }

    private func measured(_ image: UIImage) -> Int {
        let n = 48
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let cg = image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        var plain = 0.0, light = 0.0, all = 0.0
        for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] > 40 {
            let a = Double(px[i + 3]) / 255, r = Double(px[i]) / a / 255, g = Double(px[i + 1]) / a / 255, b = Double(px[i + 2]) / a / 255
            let hi = max(r, g, b)
            all += a; light += hi * a
            if hi - min(r, g, b) < 0.16 { plain += a }
        }
        guard all > 0, plain / all > 0.86 else { return 0 }
        return light / all > 0.5 ? 1 : light / all < 0.36 ? -1 : 0
    }
}
