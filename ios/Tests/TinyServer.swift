import Foundation
import Network

/// A server of a test's own, on this computer only: it answers what the test
/// says, and keeps what it was asked.
final class TinyServer: @unchecked Sendable {
    struct Answer { var status = 200, type = "application/json", body = Data() }
    private let listener: NWListener, queue = DispatchQueue(label: "tiny-server")
    private var paths: [String] = []
    private let answer: @Sendable (String) -> Answer?
    var port: Int { Int(listener.port?.rawValue ?? 0) }
    /// The paths asked for, with their queries.
    var asked: [String] { queue.sync { paths } }
    func forget() { queue.sync { paths = [] } }

    /// `answer` gets the path; nil: 404.
    init(_ answer: @escaping @Sendable (String) -> Answer?) async throws {
        self.answer = answer
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: p)
        listener.newConnectionHandler = { [weak self] c in guard let self else { return }; c.start(queue: queue); read(c, Data()) }
        listener.start(queue: queue)
        for _ in 0..<100 where port == 0 { try await Task.sleep(for: .milliseconds(20)) }
    }
    deinit { listener.cancel() }

    private func read(_ c: NWConnection, _ had: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] d, _, isOver, _ in
            guard let self, let d else { c.cancel(); return }
            let all = had + d
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else { if isOver { c.cancel() } else { read(c, all) }; return }
            let head = String(decoding: all[..<end.lowerBound], as: UTF8.self)
            let path = head.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            paths.append(path)
            let a = answer(path) ?? Answer(status: 404)
            let first = "HTTP/1.1 \(a.status) X\r\nContent-Type: \(a.type)\r\nContent-Length: \(a.body.count)\r\nConnection: close\r\n\r\n"
            c.send(content: Data(first.utf8) + a.body, completion: .contentProcessed { _ in c.cancel() })
        }
    }
}
