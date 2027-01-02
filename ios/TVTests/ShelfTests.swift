import TVServices
import XCTest
@testable import MyPlayerGOTV

/// What goes above the home screen's apps, and the way back from there.
@MainActor final class ShelfTests: XCTestCase {
    func testWritesAndReads() throws {
        let store = ShelfStore(service: "shelf-test")
        store.clear()
        defer { store.clear() }
        func item(_ n: Int) -> ShelfFile.Item { .init(id: "i\(n)", title: "Film \(n)", picture: "p\(n).jpg", page: URL(string: "myplayergo://page?n=\(n)")!) }
        let first = ShelfFile(heading: "继续观看", items: [item(1), item(2)])
        XCTAssertTrue(store.write(first, pictures: ["p1.jpg": Data([1]), "p2.jpg": Data(repeating: 2, count: 200_000)]))
        XCTAssertEqual(store.read(), first)
        let then = ShelfFile(heading: "继续观看", items: [item(2)])
        XCTAssertTrue(store.write(then, pictures: [:]))
        XCTAssertEqual(store.read(), then)
        XCTAssertEqual(store.names, ["p2.jpg"], "the picture of the one that went is gone")
        XCTAssertEqual(store.data("p2.jpg")?.count, 200_000)
    }

    func testAnEntry() throws {
        var i = API.MSItem(); (i.id, i.serverId, i.type, i.name, i.overview, i.runtimeSec, i.genres) = ("m 1&2", "nas", "Movie", "A & B", "Story", 7260, ["剧情", "战争", "喜剧"])
        (i.backdropUrl, i.year, i.rating) = ("http://127.0.0.1:50001/art/1.jpg", 2016, 7.9)
        let item = try XCTUnwrap(Shelf.item(XCTUnwrap(HeroItem(.server(i)))))
        XCTAssertEqual(item.summary, "Story"); XCTAssertEqual(item.genre, "剧情 · 战争"); XCTAssertEqual(item.length, 7260); XCTAssertEqual(item.year, 2016)
        XCTAssertEqual(item.facts.map(\.values), [["7.9"]])
        var told = item
        Shelf.tell(&told, cast: ["A", "B", "C", "D"], directors: ["E"], marks: [.init(.resolution, "4K"), .dolbyVision, .atmos])
        XCTAssertEqual(told.facts.map(\.values), [["7.9"], ["A", "B", "C"], ["E"]])
        XCTAssertEqual(told.marks, TVTopShelfCarouselItem.MediaOptions([.videoResolution4K, .videoColorSpaceDolbyVision, .audioDolbyAtmos]).rawValue)
        let q = try XCTUnwrap(URLComponents(url: item.page, resolvingAgainstBaseURL: false))
        XCTAssertEqual(q.host, "page"); XCTAssertEqual(q.queryItems?.first { $0.name == "item" }?.value, i.id, "whatever is in the id")
        XCTAssertEqual(Shelf.name("http://127.0.0.1:50001/art/1.jpg"), Shelf.name("http://127.0.0.1:61234/art/1.jpg"), "the same picture at the next start")

        // One that is shown out of focus in the app isn't shown to who walks by.
        let was = AppModel.shared.settings.blurAdult
        defer { AppModel.shared.settings.blurAdult = was }
        AppModel.shared.settings.blurAdult = true
        i.backdropUrl += "?adult=1"
        XCTAssertNil(Shelf.item(try XCTUnwrap(HeroItem(.server(i)))))
    }
}
