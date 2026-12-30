import Foundation
import Network
import Observation

/// Servers that announce themselves in the local network (Bonjour).
@Observable
final class NetworkDiscovery {
    struct Found: Identifiable, Hashable {
        var name: String
        var `protocol`: String
        var scheme: String
        fileprivate var endpoint: NWEndpoint
        var id: String { "\(`protocol`)|\(name)" }
    }

    private(set) var servers: [Found] = []
    @ObservationIgnored private var browsers: [NWBrowser] = []
    @ObservationIgnored private var results: [String: [Found]] = [:]

    private static let kinds: [(type: String, proto: String, scheme: String)] = [
        ("_smb._tcp", "SMB", ""), ("_webdav._tcp", "WebDAV", "http"), ("_webdavs._tcp", "WebDAV", "https"),
        ("_nfs._tcp", "NFS", ""), ("_sftp-ssh._tcp", "SFTP", ""), ("_ftp._tcp", "FTP", "ftp"), ("_plexmediasvr._tcp", "Plex", "http"),
    ]

    func start() {
        guard browsers.isEmpty else { return }
        for k in Self.kinds {
            let b = NWBrowser(for: .bonjour(type: k.type, domain: nil), using: .tcp)
            b.browseResultsChangedHandler = { [weak self] found, _ in
                let list = found.compactMap { r -> Found? in
                    guard case .service(let name, _, _, _) = r.endpoint else { return nil }
                    return Found(name: name, protocol: k.proto, scheme: k.scheme, endpoint: r.endpoint)
                }
                MainActor.assumeIsolated {
                    self?.results[k.type] = list
                    self?.publish()
                }
            }
            b.start(queue: .main)
            browsers.append(b)
        }
    }

    #if DEBUG
    /// `-nearby "Name|SMB|127.0.0.1|18445"`, more with commas: for tests and pictures.
    func pretend() {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "-nearby"), i + 1 < a.count else { return }
        results["pretended"] = a[i + 1].split(separator: ",").compactMap { one in
            let p = one.split(separator: "|").map(String.init)
            guard p.count == 4, let port = UInt16(p[3]) else { return nil }
            return Found(name: p[0], protocol: p[1], scheme: ServerKind.of(p[1]).usesHTTP ? "http" : "", endpoint: .hostPort(host: .init(p[2]), port: .init(rawValue: port)!))
        }
        publish()
    }
    #endif

    func stop() {
        browsers.forEach { $0.cancel() }
        browsers = []
    }

    private func publish() {
        let all = Dictionary(results.values.joined().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }).values
            .sorted { ($0.name, $0.protocol) < ($1.name, $1.protocol) }
        if all != servers { withMotion(.layout) { servers = all } }
    }

    /// What it says of itself, ready to be signed in to.
    func draft(of f: Found) async -> API.MountServer {
        let kind = ServerKind.of(f.protocol)
        var s = kind.draft()
        if let at = await resolve(f) {
            s.host = at.host
            s.port = at.port == kind.defaultPort(f.scheme) ? 0 : at.port
        }
        s.name = f.name
        if !f.scheme.isEmpty { s.scheme = f.scheme }
        return s
    }

    /// The host and port behind an announcement.
    func resolve(_ f: Found) async -> (host: String, port: Int)? {
        await withCheckedContinuation { (done: CheckedContinuation<(host: String, port: Int)?, Never>) in
            let c = NWConnection(to: f.endpoint, using: .tcp)
            nonisolated(unsafe) var finished = false
            let finish: @Sendable ((host: String, port: Int)?) -> Void = { r in
                guard !finished else { return }
                finished = true
                c.cancel()
                done.resume(returning: r)
            }
            c.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard case .hostPort(let host, let port)? = c.currentPath?.remoteEndpoint else { return finish(nil) }
                    let text = switch host {
                    case .ipv4(let a): "\(a)"
                    case .ipv6(let a): "\(a)"
                    case .name(let n, _): n
                    @unknown default: ""
                    }
                    finish((text.split(separator: "%").first.map(String.init) ?? text, Int(port.rawValue)))
                case .failed, .cancelled: finish(nil)
                default: break
                }
            }
            c.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { finish(nil) }
        }
    }
}
