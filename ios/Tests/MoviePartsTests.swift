import PlayerEngine
import XCTest
@testable import MyPlayerGO

/// Emby's films in several parts (`lab.sh start parts`): iOS has no page for
/// the parts, and its film opens and plays as any other.
@MainActor
final class MoviePartsTests: XCTestCase {
    private static let session = PlayerSession(engine: try! AetherPlaybackEngine())
    private struct Report: Decodable { var what: String, item: String?, ticks: Double? }

    private func lab(_ q: String) async throws -> Data { try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:18198" + q)!).0 }
    override func setUp() async throws {
        do { _ = try await lab("/control?mode=ok") } catch { throw XCTSkip("lab.sh start parts") }
        _ = try await lab("/stats")
    }
    override func tearDown() async throws { Self.session.close(); _ = try? await lab("/control?mode=ok") }

    private func film(_ name: String = "千与千寻", as id: String = "lab-parts") async throws -> API.MSItem {
        var s = Lab.server("Parts")
        s.id = id
        s = try await Backend.shared.upsertServer(s)
        await AppModel.shared.refresh()
        var q = API.MSQuery()
        (q.search, q.recursive, q.types) = (name, true, ["Movie"])
        let found = try await Backend.shared.msItems(s.id, q: q).items
        return try XCTUnwrap(found.first { $0.name == name })
    }

    private func plays(_ item: API.MSItem) async throws {
        let session = Self.session, engine = session.engine
        engine.volume = 0
        show(PlayerSurface(engine: engine).ignoresSafeArea().background(.black))
        session.play(try XCTUnwrap(item.playItem), fromStart: true)
        try await until("the picture of \(item.name)", 30) { session.problem != nil || (engine.hasPicture && engine.state == .playing) }
        XCTAssertNil(session.problem)
        let t = engine.currentPosition
        try await until("time going on") { engine.currentPosition > t + 0.7 }
    }

    func testOpensAndPlays() async throws {
        let card = try await film()
        XCTAssertTrue(card.parts.isEmpty, "lists don't ask")
        let page = ServerFilmModel(card)
        await page.load()
        XCTAssertNil(page.error)
        XCTAssertEqual(page.item.parts.count, 2)
        XCTAssertEqual(page.item.resumePart, 1)
        XCTAssertNotNil(page.detail)
        func file(_ i: API.MSItem?) -> String { i?.media.flatMap { URL(string: $0.streamUrl)?.path } ?? "" }
        XCTAssertEqual(file(page.item), file(card), "the same file as from the card")
        XCTAssertNotEqual(file(page.item.parts.last), file(card))
        try await plays(page.item)
        await Self.session.engine.seek(to: 40)
        try await Task.sleep(for: .seconds(2)) // the place is read twice a second
        Self.session.close()
        try await Task.sleep(for: .seconds(2))
        let told = try JSONDecoder().decode([Report].self, from: await lab("/stats"))
        print("PROOF reports", told.map { "\($0.what) \($0.item == card.id)" })
        let end = try XCTUnwrap(told.last { $0.what == "Stopped" }, "its end isn't told")
        XCTAssertEqual((end.ticks ?? 0) / 10_000_000, 42, accuracy: 4)
        XCTAssertTrue(told.allSatisfy { $0.item == card.id }, "its own place is told")
        // The second part, as what goes on or the history may name it.
        let second = try await Backend.shared.msItem(card.serverId, id: try XCTUnwrap(page.item.parts.last).id)
        XCTAssertEqual(second.parts.count, 2)
        try await plays(second)
        XCTAssertEqual(Self.session.request?.reportItemId, second.id)
    }

    func testWithoutAnAnswerAboutTheParts() async throws {
        _ = try await lab("/control?mode=broken")
        let page = ServerFilmModel(try await film())
        await page.load()
        XCTAssertNil(page.error)
        XCTAssertTrue(page.item.partsUnavailable)
        XCTAssertNotNil(page.detail)
        try await plays(page.item)
    }

    /// The page has what the card knew, and plays, while the server thinks.
    func testSlowAnswer() async throws {
        let card = try await film(as: "lab-parts-slow") // nothing kept of it
        _ = try await lab("/control?mode=slow")
        let begun = Date.now, page = ServerFilmModel(card)
        let load = Task { await page.load() }
        XCTAssertNotNil(page.item.playItem)
        try await plays(page.item)
        print("PROOF plays after", Date.now.timeIntervalSince(begun))
        XCTAssertLessThan(Date.now.timeIntervalSince(begun), 8)
        await load.value
        XCTAssertEqual(page.item.parts.count, 2)
        print("PROOF page whole after", Date.now.timeIntervalSince(begun))
    }
}
