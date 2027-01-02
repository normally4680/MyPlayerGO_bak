// The Apple TV icon and the picture of the top shelf out of the brand's own
// dark picture (assets/brand/logo-dark.png):
//   xcrun swift ios/tools/appicon/gen-tv.swift   (from the repository's root)
// tvOS moves two layers against each other under the focus: the plate, and the
// mark cut out of it.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let out = URL(filePath: "ios/TV/Resources/Assets.xcassets/App Icon & Top Shelf Image.brandassets")
let logo = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(URL(filePath: "assets/brand/logo-dark.png") as CFURL, nil)!, 0, nil)!
let n = 1024

func canvas(_ w: Int, _ h: Int) -> CGContext {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    return c
}

/// The white wedge by its brightness, the glass by its outline (1024 wide, from the top).
let mark: CGImage = {
    let c = canvas(n, n)
    c.draw(logo, in: CGRect(x: 0, y: 0, width: n, height: n))
    let glass = canvas(n, n)
    let g = CGRect(x: 513.5, y: 161.5, width: 351.5, height: 700), cut = 34.0, p = CGMutablePath()
    p.addLines(between: [.init(x: g.minX + cut, y: g.minY), .init(x: g.maxX - cut, y: g.minY), .init(x: g.maxX, y: g.minY + cut), .init(x: g.maxX, y: g.maxY - cut),
                         .init(x: g.maxX - cut, y: g.maxY), .init(x: g.minX + cut, y: g.maxY), .init(x: g.minX, y: g.maxY - cut), .init(x: g.minX, y: g.minY + cut)])
    p.closeSubpath()
    glass.translateBy(x: 0, y: Double(n)); glass.scaleBy(x: 1, y: -1)
    glass.setFillColor(CGColor(gray: 1, alpha: 1)); glass.addPath(p); glass.fillPath()
    let px = c.data!.assumingMemoryBound(to: UInt8.self), m = glass.data!.assumingMemoryBound(to: UInt8.self)
    for y in 0..<n { for x in 0..<n {
        let i = (y * n + x) * 4
        var a = Double(m[i + 3]) / 255
        if x < 530, x > 240, y > 215, y < 800 {
            let light = Double(max(px[i], px[i + 1], px[i + 2])) / 255, t = min(1, max(0, (light - 0.3) / 0.3))
            a = max(a, t * t * (3 - 2 * t))
        }
        for k in 0..<3 { px[i + k] = UInt8(Double(px[i + k]) * a) }
        px[i + 3] = UInt8(255 * a)
    } }
    return c.makeImage()!
}()

/// The middle of the mark in the picture.
let middle = CGPoint(x: 565, y: 512)

func plate(_ c: CGContext, _ w: Double, _ h: Double) {
    let shades = CGGradient(colorsSpace: rgb, colors: [CGColor(srgbRed: 0.34, green: 0.345, blue: 0.36, alpha: 1), CGColor(srgbRed: 0.17, green: 0.172, blue: 0.18, alpha: 1)] as CFArray, locations: [0, 1])!
    c.drawRadialGradient(shades, startCenter: .init(x: w * 0.42, y: h * 0.78), startRadius: 0, endCenter: .init(x: w / 2, y: h / 2), endRadius: w * 0.62, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}
func place(_ c: CGContext, at p: CGPoint, height: Double, shadow: Bool) {
    let k = height / 700
    c.saveGState()
    if shadow { c.setShadow(offset: .init(width: 0, height: -height * 0.05), blur: height * 0.14, color: CGColor(gray: 0, alpha: 0.65)) }
    c.draw(mark, in: CGRect(x: p.x - middle.x * k, y: p.y - (Double(n) - middle.y) * k, width: Double(n) * k, height: Double(n) * k))
    c.restoreGState()
}

func write(_ image: CGImage, _ url: URL) {
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, image, nil); precondition(CGImageDestinationFinalize(d))
}
func json(_ s: String, _ url: URL) { try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try! s.write(to: url, atomically: true, encoding: .utf8) }
let info = "\"info\":{\"author\":\"xcode\",\"version\":1}"

func pictures(_ folder: URL, _ w: Int, _ h: Int, scales: [Int], opaque: Bool, draw: (CGContext, Double, Double) -> Void) {
    var list: [String] = []
    for s in scales {
        let c = opaque ? CGContext(data: nil, width: w * s, height: h * s, bitsPerComponent: 8, bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)! : canvas(w * s, h * s)
        c.interpolationQuality = .high
        draw(c, Double(w * s), Double(h * s))
        write(c.makeImage()!, folder.appending(path: "\(s)x.png"))
        list.append("{\"filename\":\"\(s)x.png\",\"idiom\":\"tv\",\"scale\":\"\(s)x\"}")
    }
    json("{\"images\":[\(list.joined(separator: ","))],\(info)}\n", folder.appending(path: "Contents.json"))
}
func icon(_ name: String, _ w: Int, _ h: Int, scales: [Int]) {
    let stack = out.appending(path: name + ".imagestack")
    pictures(stack.appending(path: "Back.imagestacklayer/Content.imageset"), w, h, scales: scales, opaque: true) { c, w, h in plate(c, w, h) }
    pictures(stack.appending(path: "Front.imagestacklayer/Content.imageset"), w, h, scales: scales, opaque: false) { c, w, h in place(c, at: .init(x: w / 2, y: h / 2), height: h * 0.64, shadow: true) }
    for l in ["Back", "Front"] { json("{\(info)}\n", stack.appending(path: l + ".imagestacklayer/Contents.json")) }
    json("{\(info),\"layers\":[{\"filename\":\"Front.imagestacklayer\"},{\"filename\":\"Back.imagestacklayer\"}]}\n", stack.appending(path: "Contents.json"))
}
icon("App Icon", 400, 240, scales: [1, 2])
icon("App Icon - App Store", 1280, 768, scales: [1])
for (name, w) in [("Top Shelf Image", 1920), ("Top Shelf Image Wide", 2320)] {
    pictures(out.appending(path: name + ".imageset"), w, 720, scales: [1, 2], opaque: true) { c, w, h in plate(c, w, h); place(c, at: .init(x: w / 2, y: h / 2), height: h * 0.5, shadow: true) }
}
json("""
{"assets":[
{"filename":"App Icon - App Store.imagestack","idiom":"tv","role":"primary-app-icon","size":"1280x768"},
{"filename":"App Icon.imagestack","idiom":"tv","role":"primary-app-icon","size":"400x240"},
{"filename":"Top Shelf Image Wide.imageset","idiom":"tv","role":"top-shelf-image-wide","size":"2320x720"},
{"filename":"Top Shelf Image.imageset","idiom":"tv","role":"top-shelf-image","size":"1920x720"}
],\(info)}

""", out.appending(path: "Contents.json"))
json("{\(info)}\n", out.deletingLastPathComponent().appending(path: "Contents.json"))
