import PlayerEngine
import XCTest
@testable import MyPlayerGO

/// .strm files of a share (测试/STRM of the lab): only an address inside.
@MainActor
final class StrmTests: XCTestCase {
    private static let session = PlayerSession(engine: try! AetherPlaybackEngine())
    private var session: PlayerSession { Self.session }
    private var engine: any PlaybackEngine { session.engine }

    override func setUp() async throws {
        try await Lab.requireRunning()
        continueAfterFailure = true
        engine.volume = 0
    }
    override func tearDown() async throws { session.close() }

    private func item(_ name: String, _ proto: String = "WebDAV") async throws -> API.MediaItem {
        let server = try await Backend.shared.upsertServer(Lab.server(proto))
        await AppModel.shared.refresh()
        return try await Lab.find(name, in: "测试/STRM", on: server)
    }

    private func plays(_ item: API.MediaItem) async throws {
        show(PlayerSurface(engine: engine).ignoresSafeArea().background(.black))
        session.play(item, fromStart: true)
        try await until("the picture of \(item.path)", 30) { self.session.problem != nil || (self.engine.hasPicture && self.engine.state == .playing) }
        XCTAssertNil(session.problem, item.path)
        let t = engine.currentPosition
        try await until("time going on") { self.engine.currentPosition > t + 0.7 }
    }

    func testPlaysOverEveryProtocol() async throws {
        for proto in ["SMB", "WebDAV", "NFS", "SFTP", "FTP"] {
            try await plays(item("指路 (2019).strm", proto))
            XCTAssertGreaterThan(engine.timeline.duration, 10, proto)
            session.close()
        }
    }

    func testSubtitleBesideItSeeksAndHistory() async throws {
        let film = try await item("指路 (2019).strm")
        try await plays(film)
        try await until("the subtitle beside it", 20) { self.engine.subtitleTracks.contains { $0.external != nil } }
        let ok = await engine.seek(to: 12)
        XCTAssertTrue(ok)
        session.close()
        try await Task.sleep(for: .seconds(1))
        let kept = try await Backend.shared.getState().history.first { $0.path == film.path }
        XCTAssertEqual(kept?.positionSec ?? 0, 12, accuracy: 4, "the history keeps the .strm, not the address in it")
    }

    func testSendsWhatItSays() async throws {
        for name in ["带请求头.strm", "竖线请求头.strm"] {
            try await plays(item(name))
            session.close()
        }
    }

    func testHLS() async throws { try await plays(item("HLS.strm")) }

    /// What can't be played says so in words.
    func testSaysWhatIsWrong() async throws {
        for (name, says) in [("没有这部.strm", L("playback.error.missing")), ("连不上.strm", L("playback.error.unreachable")), ("RTSP.strm", "STRM"), ("电脑上的路径.strm", "STRM"), ("空的.strm", "STRM")] {
            session.play(try await item(name), fromStart: true)
            try await until("a word about \(name)", 45) { self.session.problem != nil }
            let words = switch session.problem {
            case .message(let m): m
            case .playback(let f, let said): PlaybackText.failure(f, server: said)
            case nil: ""
            }
            print("PROOF", name, words)
            XCTAssertTrue(words.contains(says), "\(name): \(words)")
            session.close()
        }
    }

    /// It has no size, no picture out of it and no download; a folder is
    /// taken along without it.
    func testIsOnlyAnAddress() async throws {
        let film = try await item("指路 (2019).strm", "SMB")
        XCTAssertEqual(film.sizeBytes, 0)
        XCTAssertFalse(FileDetails.canRead(film))
        XCTAssertFalse(AppModel.shared.canDownload(film))
        do {
            try await Downloads.shared.start([API.DownloadRequest(film)])
            XCTFail("a download of an address")
        } catch { print("PROOF refused", error.localizedDescription) }
        var other = film
        other.path = film.path.replacing(".strm", with: ".mp4")
        XCTAssertTrue(AppModel.shared.canDownload(other))
        // One of a media server is the film itself, asked of that server.
        other = film
        other.remoteId = "7"
        XCTAssertFalse(other.isPointer)
    }
}
