import CoreImage
import UIKit

/// Pictures out of focus: made once, very small, and drawn large.
final class Haze {
    static let shared = Haze()
    /// So far out of focus that nothing is to be made out; there may be a wall of them.
    static let thick = Haze(sigma: 9, keeps: 160)
    private let sigma: Double
    private let made = NSCache<UIImage, UIImage>()
    private let context = CIContext(options: [.cacheIntermediates: false])

    init(sigma: Double = 3.2, keeps: Int = 24) { self.sigma = sigma; made.countLimit = keeps }

    func of(_ i: UIImage) -> UIImage? {
        if let h = made.object(forKey: i) { return h }
        guard let cg = i.cgImage else { return nil }
        let k = 120 / CGFloat(max(cg.width, cg.height)), small = CIImage(cgImage: cg).transformed(by: .init(scaleX: k, y: k)), all = small.extent.integral
        guard let out = context.createCGImage(small.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: all), from: all) else { return nil }
        let h = UIImage(cgImage: out)
        made.setObject(h, forKey: i)
        return h
    }
}
