import Foundation
import Network
import TVServices

/// What the home screen shows while the app has the focus there. Without
/// anything to suggest it shows the app's own picture.
final class ShelfProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        guard let shelf = ShelfStore().read(), !shelf.items.isEmpty, let pictures = await PictureServer.shared.address() else { return nil }
        // As the TV app's own: a picture as large as the screen, one leads in and turns them.
        return TVTopShelfCarouselContent(style: .details, items: shelf.items.map { i in
            let item = TVTopShelfCarouselItem(identifier: i.id)
            item.title = i.title
            if !i.summary.isEmpty { item.summary = i.summary }
            if !i.genre.isEmpty { item.genre = i.genre }
            if i.length > 0 { item.duration = i.length }
            if i.year > 0 { item.creationDate = Calendar(identifier: .gregorian).date(from: DateComponents(year: i.year, month: 7, day: 1)) }
            item.mediaOptions = .init(rawValue: i.marks)
            item.namedAttributes = i.facts.map { TVTopShelfNamedAttribute(name: $0.name, values: $0.values) }
            item.setImageURL(pictures.appending(path: i.picture), for: [.screenScale1x, .screenScale2x])
            // No button to play: the system writes 开始游戏 on it in Chinese, whatever the app is.
            item.displayAction = TVTopShelfAction(url: i.page)
            return item
        })
    }
}

/// Hands the pictures to the home screen. That takes them by their address only, and
/// reads no file this extension or the app wrote (tried on tvOS 27: black; the
/// simulator reads them). A shared folder would do, but has to be registered by
/// whoever signs the app. So they are given out here, to this Apple TV alone and
/// under a name nobody else knows.
actor PictureServer {
    static let shared = PictureServer()
    private let secret = UUID().uuidString
    private var listener: NWListener?

    func address() async -> URL? {
        if let l = listener, l.state == .ready, let p = l.port { return url(p) }
        listener?.cancel()
        let how = NWParameters.tcp
        how.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        guard let l = try? NWListener(using: how) else { return nil }
        listener = l
        let own = "/" + secret + "/"
        l.newConnectionHandler = { Self.answer($0, own) }
        let states = AsyncStream<NWListener.State> { c in l.stateUpdateHandler = { c.yield($0) }; l.start(queue: .global(qos: .userInitiated)) }
        for await s in states {
            switch s {
            case .ready: return l.port.flatMap(url)
            case .failed, .cancelled: return nil
            default: continue
            }
        }
        return nil
    }

    private func url(_ p: NWEndpoint.Port) -> URL? { URL(string: "http://127.0.0.1:\(p.rawValue)/\(secret)") }

    private static func answer(_ c: NWConnection, _ own: String) {
        c.start(queue: .global(qos: .userInitiated))
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { asked, _, _, _ in
            // "GET /<secret>/<name>.jpg HTTP/1.1"
            let words = asked.flatMap { String(data: $0, encoding: .utf8) }?.split(separator: " ", maxSplits: 2) ?? []
            let name = words.count > 1 && words[0] == "GET" && words[1].hasPrefix(own) ? String(words[1].dropFirst(own.count)) : ""
            let picture = name.isEmpty ? nil : ShelfStore().data(name)
            var out = Data((picture.map { "HTTP/1.1 200 OK\r\nContent-Type: image/jpeg\r\nCache-Control: max-age=86400\r\nContent-Length: \($0.count)" } ?? "HTTP/1.1 404 Not Found\r\nContent-Length: 0").utf8)
            out.append(Data("\r\nConnection: close\r\n\r\n".utf8))
            if let picture { out.append(picture) }
            c.send(content: out, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
        }
    }
}
