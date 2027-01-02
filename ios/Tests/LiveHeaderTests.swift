import PlayerEngine
import XCTest
@testable import MyPlayerGO

/// What a playlist says to send, also before the channel's #EXTINF, is sent
/// by the player (/needs.m3u of the lab), and isn't left for the next channel.
@MainActor
final class LiveHeaderTests: XCTestCase {
    private static let session = PlayerSession(engine: try! AetherPlaybackEngine())

    func testSentWithTheChannel() async throws {
        try await Lab.requireRunning()
        let session = Self.session, engine = session.engine
        engine.volume = 0
        defer { session.close() }
        var s = API.Source()
        (s.name, s.url) = ("Needs", "http://127.0.0.1:18800/needs.m3u")
        s = try await Backend.shared.iptvSaveSource(s)
        var channels: [API.Channel] = []
        for _ in 0..<40 {
            channels = try await Backend.shared.iptvGetData().channels.filter { $0.sourceId == s.id }.map(\.asChannel)
            if channels.count == 2 { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        let with = try XCTUnwrap(channels.first { $0.name == "要请求头" }), without = try XCTUnwrap(channels.first { $0.name == "没有请求头" })
        show(PlayerSurface(engine: engine).ignoresSafeArea().background(.black))
        session.playChannel(with, group: "")
        try await until("the channel's picture", 30) { session.problem != nil || (engine.hasPicture && engine.state == .playing) }
        XCTAssertNil(session.problem)
        session.close()
        session.playChannel(without, group: "")
        try await Task.sleep(for: .seconds(6))
        XCTAssertFalse(engine.hasPicture && engine.state == .playing, "it got what only the first channel's lines say")
        session.close()
        try await Backend.shared.iptvRemoveSource(s.id)
    }
}
