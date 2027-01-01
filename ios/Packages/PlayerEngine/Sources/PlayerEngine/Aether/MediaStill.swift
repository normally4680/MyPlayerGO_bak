import AetherEngine
import CoreGraphics
import Foundation

extension MediaProbe {
    /// A picture of a file that isn't playing: the first of these positions, in seconds,
    /// that shows something. A black one is only given when all of them are black.
    ///
    /// Ends with its task (`CancellationError`), and after `seconds`. nil: there is no
    /// picture to be had. Not while a film opens or buffers, as with `details(of:)`.
    public static func still(of source: MediaSource, at positions: [Double], width: Int, seconds: Double = 25) async throws -> CGImage? {
        let input = try await Input(source)
        defer { input.retire() }
        let extractor: FrameExtractor
        switch input {
        case .bytes(let lease, let mayBeDisc): extractor = FrameExtractor(reader: SourceReader(lease: lease, mayBeDisc: mayBeDisc))
        case .disc(let lease): extractor = FrameExtractor(reader: DiscFolderReader(lease: lease))
        case .url(let url, let headers): extractor = FrameExtractor(url: url, httpHeaders: headers)
        }
        // A read that waits for a server ends only with its source.
        let timer = DispatchWorkItem { input.retire() }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds, execute: timer)
        defer { timer.cancel() }
        let found = await withTaskCancellationHandler {
            var dark: CGImage?
            for at in positions where !Task.isCancelled {
                guard let image = await extractor.thumbnail(at: max(0, at), maxWidth: width) else { continue }
                if !isDark(image) { return image as CGImage? }
                dark = dark ?? image
            }
            return dark
        } onCancel: { input.retire() }
        await extractor.shutdown()
        try Task.checkCancellation()
        return found
    }

    /// Nearly nothing to see: a fade, the start of the credits.
    static func isDark(_ image: CGImage) -> Bool {
        let (w, h) = (32, 18)
        var grey = [UInt8](repeating: 0, count: w * h)
        guard let c = CGContext(data: &grey, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
        c.interpolationQuality = .medium
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return grey.count { $0 > 28 } < grey.count / 20
    }
}
