import XCTest
@testable import MyPlayerGOTV

/// 防止 HDR 字幕过亮: over an HDR film alone, and pictures as well as words.
@MainActor final class SubtitleLightTests: XCTestCase {
    func testWhenItCounts() {
        var s = API.SubtitleStyleSettings()
        (s.sdrPeak, s.sdrPeakLevel) = (true, 40)
        XCTAssertEqual(s.light(overHDR: true), 0.4, accuracy: 0.001)
        XCTAssertEqual(s.light(overHDR: false), 1, "an ordinary film stays as it is")
        s.sdrPeakLevel = 0
        XCTAssertEqual(s.light(overHDR: true), 1, "nothing chosen is all of it")
        (s.sdrPeak, s.sdrPeakLevel) = (false, 40)
        XCTAssertEqual(s.light(overHDR: true), 1)
    }

    func testAPictureGetsDarkerAndStaysClearWhereItWas() throws {
        func picture() throws -> CGContext {
            try XCTUnwrap(CGContext(data: nil, width: 4, height: 2, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        }
        let c = try picture()
        c.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        let white = try XCTUnwrap(c.makeImage()), out = try picture()
        out.draw(white.lit(0.5), in: CGRect(x: 0, y: 0, width: 4, height: 2))
        let px = try XCTUnwrap(out.data).assumingMemoryBound(to: UInt8.self)
        XCTAssertEqual(Double(px[0]), 255 * pow(0.5, 1 / 2.2), accuracy: 3, "half of the light")
        XCTAssertEqual(px[3], 255, "as solid as before")
        XCTAssertEqual(px[3 * 4 + 3], 0, "clear stays clear")
        XCTAssertTrue(white.lit(1) === white); XCTAssertTrue(white.lit(nil) === white)
    }
}
