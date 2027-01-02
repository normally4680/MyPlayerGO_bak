@testable import PlayerEngine
import XCTest
@testable import MyPlayerGO

/// 防止 HDR 字幕过亮: over an HDR film alone, for words, pictures and scripts.
@MainActor
final class SubtitleLightTests: XCTestCase {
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

    /// The brightest and the most solid point of a picture, 0 to 1.
    private func most(_ i: CGImage) throws -> (light: Double, alpha: Double) {
        var bytes = [UInt8](repeating: 0, count: i.width * i.height * 4)
        let c = try XCTUnwrap(CGContext(data: &bytes, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        func max(_ n: Int) -> Double { Double(stride(from: n, to: bytes.count, by: 4).map { bytes[$0] }.max() ?? 0) / 255 }
        return (max(1), max(3))
    }

    private func white(_ size: Int = 40) throws -> CGImage {
        let c = try XCTUnwrap(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: size / 2, height: size))
        return try XCTUnwrap(c.makeImage())
    }

    /// As they are on the screen: each kind in white, at all of its light and at 30 %.
    func testEveryKindOfSubtitle() async throws {
        let header = """
        [Script Info]
        ScriptType: v4.00+
        PlayResX: 1920
        PlayResY: 1080

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,PingFang SC,120,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,1,0,0,0,100,100,0,0,1,3,1,2,30,30,40,1
        """
        let kinds: [(String, SubtitleContent)] = [("text", .text(PlayerEngine.SubtitleText(runs: [SubtitleRun("WWW")]))), ("script", .ass(ASSEvent(raw: "0,0,Default,,0,0,0,,WWW"))),
                                                      ("picture", .picture(SubtitlePicture(image: try white(), frame: CGRect(x: 0.4, y: 0.8, width: 0.2, height: 0.1))))]
        for (name, content) in kinds {
            for light in [1, 0.3] as [CGFloat] {
                let engine = FakePlaybackEngine()
                try await engine.load(PlaybackRequest(source: .file(URL(filePath: "/dev/null")), title: "Film", startPosition: 100))
                engine.pause()
                engine.selectSubtitleTrack(nil)
                engine.subtitles.assHeader = name == "script" ? header : nil
                engine.subtitles.cues = [SubtitleCue(id: 0, start: engine.subtitleTime - 1, end: engine.subtitleTime + 60, content: content)]
                let view = SubtitleView(engine: engine)
                view.frame = CGRect(x: 0, y: 0, width: 960, height: 540)
                let window = UIWindow(frame: view.frame); window.addSubview(view); window.isHidden = false
                defer { view.stop(); window.isHidden = true }
                var style = API.SubtitleStyleSettings()
                // The setting is on for both: only `light` says what the film asks for.
                (style.fontSize, style.textColor, style.assOverrideScope, style.sdrPeak, style.sdrPeakLevel) = (60, "#FFFFFF", "text-only", true, 30)
                view.take(SubtitleInput(style: style, picture: view.frame, coded: CGSize(width: 1920, height: 1080), screen: view.frame.size, bottomInset: 0, primary: 7, secondary: nil,
                                        header: engine.subtitles.assHeader, secondHeader: nil, fonts: 0, isHidden: false, ceiling: .infinity, sample: nil, light: light))
                func drawn() -> [CGImage] { (view.layer.sublayers ?? []).flatMap { $0.sublayers ?? [] }.compactMap { $0.contents.map { $0 as! CGImage } } }
                for _ in 0..<150 where drawn().isEmpty { try await Task.sleep(for: .milliseconds(20)) }
                let all = try drawn().map(most)
                XCTAssertEqual(all.map(\.light).max() ?? 0, pow(Double(light), 1 / 2.2), accuracy: 0.03, "\(name) at \(light)")
                XCTAssertGreaterThan(all.map(\.alpha).max() ?? 0, 0.97, "\(name) at \(light) is as solid as before")
            }
        }
    }

    func testClearStaysClear() throws {
        let i = try white(), out = i.lit(0.5)
        XCTAssertEqual(try most(out).light, pow(0.5, 1 / 2.2), accuracy: 0.01)
        XCTAssertEqual(try most(try XCTUnwrap(out.cropping(to: CGRect(x: 25, y: 0, width: 10, height: 40)))).alpha, 0)
        XCTAssertTrue(i.lit(1) === i)
    }
}
