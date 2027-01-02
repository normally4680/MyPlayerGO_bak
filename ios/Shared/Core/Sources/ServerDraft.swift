import Foundation
import Observation
import SwiftUI

/// A server as it is written down: a new one, or changes to one that exists.
@Observable
final class ServerDraft {
    var server: API.MountServer {
        didSet {
            // What the test said holds until something else than the name changes.
            if result != nil, !isTesting, oldValue != server, oldValue.name == server.name { withMotion(.layout) { result = nil } }
        }
    }
    let isNew: Bool
    /// As it was opened: which of several addresses the one in use is.
    private let before: API.MountServer
    private(set) var result: API.TestResult?
    private(set) var isTesting = false
    /// Who tests; tests put an answer of their own there.
    @ObservationIgnored var ask: (API.MountServer) async throws -> API.TestResult = { try await Backend.shared.testServer($0) }

    init(_ s: API.MountServer, isNew: Bool) { (server, before) = (s, s); self.isNew = isNew }

    var kind: ServerKind { .of(server) }
    var host: String { server.host.trimmingCharacters(in: .whitespaces) }

    // MARK: Fields

    static func digits(_ v: Binding<Int>) -> Binding<String> {
        Binding { v.wrappedValue == 0 ? "" : String(v.wrappedValue) } set: { v.wrappedValue = min(Int($0.filter(\.isNumber)) ?? 0, 65535) }
    }

    func scheme(_ on: String, _ off: String) -> Binding<Bool> {
        Binding { self.server.scheme == on } set: {
            // The usual port of the one isn't that of the other.
            if self.server.port == self.kind.defaultPort(self.server.scheme) { self.server.port = 0 }
            self.server.scheme = $0 ? on : off
        }
    }

    /// The private key of SFTP as it is pasted into a field of one line.
    var key: Binding<String> { Binding { self.server.privateKey } set: { self.server.privateKey = Self.inLines($0) } }

    /// A key that lost its line breaks gets those back it can't be read without.
    nonisolated static func inLines(_ s: String) -> String {
        guard !s.contains("\n"), let m = s.wholeMatch(of: /\s*(-----BEGIN [A-Z0-9 ]+-----)(.*?)(-----END [A-Z0-9 ]+-----)\s*/) else { return s }
        // One that says in words how it is encrypted has more lines than can be told from here.
        guard !m.2.contains(":") else { return s }
        return "\(m.1)\n\(m.2.filter { !$0.isWhitespace })\n\(m.3)\n"
    }

    /// A whole address in the host field is split into its parts.
    func split() async {
        guard server.host.contains("/") || server.host.contains(":") || server.host.contains("\\") else { return }
        let says = server.host.contains("://")
        guard let p = try? await Backend.shared.parseServerAddress(server.protocol, address: server.host), !p.host.isEmpty else { return }
        server.host = p.host
        if p.port > 0 { server.port = p.port }
        if !p.path.isEmpty { server.path = p.path }
        // Without http:// or https:// in it the switch in the form holds.
        if says, !p.scheme.isEmpty { server.scheme = p.scheme }
    }

    // MARK: Doing

    /// Whether the server answers and lets us in. A share that can't be chosen
    /// yet is in `result.shares`.
    @discardableResult
    func test() async -> API.TestResult? {
        guard !host.isEmpty, !isTesting else { return nil }
        withMotion(.quick) { isTesting = true }
        var r = API.TestResult()
        do { r = try await ask(server) } catch { r.message = error.localizedDescription }
        if r.ok, !r.hostKey.isEmpty, server.hostKey.isEmpty { server.hostKey = r.hostKey }
        r.ok ? Haptics.success() : Haptics.error()
        withMotion(.layout) { isTesting = false; result = r }
        return r
    }

    func save() async throws -> API.MountServer {
        var s = server
        s.host = host
        if s.name.trimmingCharacters(in: .whitespaces).isEmpty { s.name = s.host }
        s.changeLine(from: before)
        let saved = try await Backend.shared.upsertServer(s)
        await AppModel.shared.refresh()
        return saved
    }
}

extension ServerKind {
    /// A server written down from its whole address; nil when nobody knows what it is.
    static func draft(address: String) async -> API.MountServer? {
        guard let kind = detect(address) else { return nil }
        var s = of(kind).draft()
        if let p = try? await Backend.shared.parseServerAddress(kind, address: address) {
            (s.host, s.port, s.path) = (p.host, p.port, p.path)
            if !p.scheme.isEmpty { s.scheme = p.scheme }
        }
        return s
    }
}

extension API.MountServer {
    /// A server with several addresses keeps them all in `lines`; the one in
    /// use, changed here, is changed there too. The backend would go back to the
    /// first address otherwise.
    nonisolated mutating func changeLine(from old: API.MountServer) {
        func same(_ l: API.ServerLine) -> Bool {
            func path(_ p: String) -> String { p.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
            return l.scheme == old.scheme && l.host.lowercased() == old.host.lowercased() && l.port == old.port && path(l.path) == path(old.path)
        }
        guard let i = lines.firstIndex(where: same) else { return }
        (lines[i].scheme, lines[i].host, lines[i].port, lines[i].path) = (scheme, host, port, path)
    }
}
