import CoreImage.CIFilterBuiltins
import SwiftUI

/// The light a page about one work stands in: its picture so far out of focus that
/// only the colours are left. All other pages share one quiet, dark ground.
enum Ambience {
    // MARK: Making it

    private static let made: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 40; return c }()
    nonisolated private static let context = CIContext(options: [.cacheIntermediates: false])

    static func known(_ address: String) -> UIImage? { made.object(forKey: address as NSString) }

    static func light(of address: String) async -> UIImage? {
        if let i = known(address) { return i }
        guard let cg = await ImageStore.shared.load(address, pixels: 240)?.image.cgImage else { return nil }
        guard let i = await Task.detached(priority: .userInitiated, operation: { make(cg) }).value else { return nil }
        made.setObject(i, forKey: address as NSString)
        return i
    }

    /// Small, blurred, its colours stronger, and never brighter than white
    /// words can stand on.
    nonisolated private static func make(_ cg: CGImage) -> UIImage? {
        let k = 160 / CGFloat(max(cg.width, cg.height))
        let small = CIImage(cgImage: cg).transformed(by: .init(scaleX: k, y: k)), all = small.extent.integral
        let soft = small.clampedToExtent().applyingGaussianBlur(sigma: 15).cropped(to: all)
        let mean = CIFilter.areaAverage()
        mean.inputImage = soft; mean.extent = all
        var px = [UInt8](repeating: 0, count: 4)
        guard let one = mean.outputImage else { return nil }
        context.render(one, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        let bright = (0.3 * Double(px[0]) + 0.59 * Double(px[1]) + 0.11 * Double(px[2])) / 255
        // One bright corner is as much in the way as a bright picture.
        let peak = CIFilter.areaMaximum()
        peak.inputImage = soft; peak.extent = all
        if let one = peak.outputImage { context.render(one, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) }
        let most = Double(max(px[0], px[1], px[2])) / 255
        let color = CIFilter.colorControls()
        color.inputImage = soft; color.saturation = 1.22; color.contrast = 1; color.brightness = 0
        guard let strong = color.outputImage else { return nil }
        let f = CGFloat(min(0.6, 0.125 / max(0.02, bright), 0.34 / max(0.02, most)))
        let dim = CIFilter.colorMatrix()
        dim.inputImage = strong
        dim.rVector = CIVector(x: f, y: 0, z: 0, w: 0); dim.gVector = CIVector(x: 0, y: f, z: 0, w: 0); dim.bVector = CIVector(x: 0, y: 0, z: f, w: 0)
        guard let last = dim.outputImage?.cropped(to: all), let out = context.createCGImage(last, from: all) else { return nil }
        return UIImage(cgImage: out)
    }

    /// Dark shades far apart show their steps on a large screen; grain hides them.
    static let grain: UIImage? = {
        let n = 256
        var px = [UInt8](repeating: 0, count: n * n)
        for i in px.indices { px[i] = .random(in: 0...255) }
        guard let p = CGDataProvider(data: Data(px) as CFData),
              let i = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: p, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: i)
    }()
}

/// Such a light from edge to edge.
struct LightOf: View {
    let image: UIImage
    var body: some View {
        Color.clear.overlay { Image(uiImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill).scaleEffect(1.15) }
            .overlay { if let g = Ambience.grain { Image(uiImage: g).resizable(resizingMode: .tile).opacity(0.022) } }
            .clipped()
    }
}

/// In the light of one picture that belongs to the page: a cover, a portrait.
/// Until it is there, and without one, the ground.
struct LightBackground: View {
    let address: String
    @State private var shown: (address: String, image: UIImage)?
    var body: some View {
        ZStack {
            AmbientBackground()
            if let i = shown?.address == address ? shown?.image : Ambience.known(address) {
                LightOf(image: i).overlay { LinearGradient(colors: [.black.opacity(0), .black.opacity(0.3)], startPoint: .top, endPoint: .bottom) }.id(address).transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .task(id: address) {
            guard !address.isEmpty, let i = await Ambience.light(of: address), !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.6)) { shown = (address, i) }
        }
        .accessibilityHidden(true)
    }
}

extension Color {
    /// What a card stands on when it has no picture: the page's light comes through.
    static let plate = Color.white.opacity(0.09)
    /// The same on the system's card, which is a pale glass of its own.
    static let cardPlate = Color.black.opacity(0.26)
}

/// Behind every page that has no picture of its own: nearly black, without a
/// colour, a little lighter where the light would come from. The pictures on it
/// are what has colours.
struct AmbientBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.128), Color(white: 0.082)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(white: 1, opacity: 0.045), .clear], center: .init(x: 0.8, y: 0), startRadius: 0, endRadius: 1300)
            if let g = Ambience.grain { Image(uiImage: g).resizable(resizingMode: .tile).opacity(0.018) }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
