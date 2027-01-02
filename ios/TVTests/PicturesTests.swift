import AVFoundation
import XCTest
@testable import MyPlayerGOTV

@MainActor
final class PicturesTests: XCTestCase {
    /// Needs the lab. A tile that goes, or gets its size, gives up its picture;
    /// whoever asks next still has to get it. (The backend refuses a picture for
    /// ten minutes whose reading was broken off.)
    func testAPictureThatWasGivenUpComesLater() async throws {
        guard (try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:18700/status")!)) != nil else { throw XCTSkip("no lab") }
        for _ in 0..<100 where !AppModel.shared.isLoaded { try await Task.sleep(for: .milliseconds(100)) }
        var missing: [String] = []
        for wait in [2, 5, 9, 14, 20, 30] {
            var s = API.MountServer()
            // Another server each time: nothing of it is kept anywhere.
            (s.id, s.name, s.protocol, s.host, s.port, s.path, s.username, s.password) = ("lab-\(UUID().uuidString.prefix(8))", "Lab", "SMB", "127.0.0.1", 18445, "/media", "test", "test123")
            s = try await Backend.shared.upsertServer(s)
            AppModel.shared.receive(try await Backend.shared.getState())
            let all = try await Backend.shared.listDirectory(s.id, path: "/照片/2024 夏天").images.compactMap(Picture.init).map(\.thumb)
            XCTAssertEqual(all.count, 6)
            let first = all.map { a in Task { await ImageStore.shared.load(a, pixels: 200) } }
            try await Task.sleep(for: .milliseconds(wait))
            first.forEach { $0.cancel() }
            let again = all.map { a in Task { await ImageStore.shared.load(a, pixels: 480) != nil } }
            for (a, t) in zip(all, again) where await !t.value { missing.append("\(wait) ms \(a.suffix(40))") }
            try await Backend.shared.deleteServer(s.id)
        }
        XCTAssertEqual(missing, [])
    }

    /// The short film of a Live Photo: over its picture for a moment, then gone.
    func testALivePhotoHasItsMoment() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let size = CGSize(width: 640, height: 480), photo = folder.appending(path: "IMG_1.jpg"), film = folder.appending(path: "IMG_1.mov")
        try UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.8) { c in UIColor.red.setFill(); c.fill(CGRect(origin: .zero, size: size)) }.write(to: photo)
        try await Self.write(film, size, seconds: 1)
        var e = API.Entry(), m = API.MediaItem()
        (m.kind, m.path, m.container) = ("image", photo.path, "JPG")
        (e.name, e.path, e.media) = ("IMG_1.jpg", photo.path, m)
        let c = keep(PictureCanvas(try XCTUnwrap(Picture(e)), index: 0, clip: film))
        c.frame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
        window.addSubview(c)
        defer { c.removeFromSuperview() }
        for _ in 0..<100 where !c.isReady { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(c.isReady && c.isLive)
        func layer() -> AVPlayerLayer? { c.subviews.compactMap { $0.layer.sublayers?.compactMap { $0 as? AVPlayerLayer }.first }.first }
        c.playFilm()
        var wasSeen = false
        for _ in 0..<60 where !wasSeen { try await Task.sleep(for: .milliseconds(50)); wasSeen = layer().map { $0.opacity == 1 && $0.isReadyForDisplay } ?? false }
        XCTAssertTrue(wasSeen, "the film is shown")
        for _ in 0..<80 where layer() != nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(layer(), "and gone after its end")
    }

    private static func write(_ to: URL, _ size: CGSize, seconds: Int) async throws {
        let w = try AVAssetWriter(outputURL: to, fileType: .mov)
        let i = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height])
        let a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: nil)
        w.add(i)
        w.startWriting()
        w.startSession(atSourceTime: .zero)
        for n in 0...seconds * 10 {
            while !i.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var b: CVPixelBuffer?
            CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, nil, &b)
            a.append(try XCTUnwrap(b), withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 10))
        }
        i.markAsFinished()
        await w.finishWriting()
        if let e = w.error { throw e }
    }
}
