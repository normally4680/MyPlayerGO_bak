import Foundation
import Observation

/// Signing in with a Plex account on plex.tv's page, then one of its servers,
/// which fills in the address and the server's token.
@Observable
final class PlexLogin {
    enum Phase: Equatable { case idle, waiting, finding, done, failed(String) }
    struct Page: Identifiable { let url: URL; var id: URL { url } }

    private(set) var phase = Phase.idle
    /// Where the user says yes; gone once they did.
    var page: Page?
    private(set) var servers: [API.PlexServer] = []
    @ObservationIgnored private var work: Task<Void, Never>?

    /// plex.tv; tests put answers of their own there.
    struct Service {
        var start: () async throws -> API.PlexPin = { try await Backend.shared.plexSignInStart() }
        var check: (Int) async throws -> API.PlexAccount = { try await Backend.shared.plexSignInCheck($0) }
        var servers: (String) async throws -> [API.PlexServer] = { try await Backend.shared.plexServers($0) }
        var pause = Duration.seconds(2)
    }
    @ObservationIgnored var service = Service()

    func signIn(_ draft: ServerDraft) {
        work?.cancel()
        servers = []
        phase = .waiting
        work = Task {
            do {
                let pin = try await service.start()
                page = URL(string: pin.authUrl).map { Page(url: $0) }
                let end = Date.now.addingTimeInterval(600)
                while Date.now < end {
                    try await Task.sleep(for: service.pause)
                    // One failed question (the app was away) doesn't end the sign-in.
                    guard let account = try? await service.check(pin.id), !account.token.isEmpty else { continue }
                    page = nil
                    draft.server.username = account.username
                    phase = .finding
                    let found = try await service.servers(account.token)
                    withMotion(.layout) { servers = found; phase = .done }
                    let online = found.filter(\.online)
                    if online.count == 1, draft.server.host.isEmpty { pick(online[0], draft) }
                    return
                }
                page = nil
                phase = .idle
            } catch is CancellationError {} catch { withMotion(.layout) { page = nil; phase = .failed(error.localizedDescription) } }
        }
    }

    func stop() { work?.cancel() }

    func pick(_ s: API.PlexServer, _ draft: ServerDraft) {
        withMotion(.layout) {
            (draft.server.scheme, draft.server.host, draft.server.password) = (s.scheme, s.host, s.token)
            draft.server.port = s.port == 32400 ? 0 : s.port
            if draft.server.name.isEmpty { draft.server.name = s.name }
            draft.server.skipTlsVerify = false
        }
        Haptics.select()
    }

    static func note(_ s: API.PlexServer) -> String {
        if !s.online { return L("servers.editor.plexOffline") }
        if s.relay { return L("servers.editor.plexRelay") }
        return s.owned ? "" : L("servers.editor.plexShared")
    }
}
