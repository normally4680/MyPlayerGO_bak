import Foundation
import Observation

/// Jellyfin's Quick Connect: a code to type in where one is signed in already;
/// the token that comes for it stands where an API key does.
@Observable
final class QuickConnect {
    enum Phase: Equatable { case idle, asking, waiting(String), done, failed(String) }
    private(set) var phase = Phase.idle
    var code: String? { if case .waiting(let c) = phase { c } else { nil } }
    var isBusy: Bool { phase == .asking || code != nil }
    @ObservationIgnored private var work: Task<Void, Never>?

    /// The backend; tests put answers of their own there.
    struct Service {
        var start: (API.MountServer) async throws -> API.QuickConnect = { try await Backend.shared.hostQuickConnect($0) }
        var check: (API.MountServer, String) async throws -> API.HostQuickConnectState = { try await Backend.shared.hostQuickConnectCheck($0, secret: $1) }
        var pause = Duration.seconds(2)
    }
    @ObservationIgnored var service = Service()

    /// `allowed` once the draft has its token.
    func begin(_ draft: ServerDraft, allowed: @escaping () -> Void) {
        work?.cancel()
        withMotion(.quick) { phase = .asking }
        work = Task {
            await draft.split()
            let server = draft.server
            do {
                var q = try await service.start(server)
                guard !q.code.isEmpty else { return withMotion(.fade) { phase = .failed(L("sources.quickOff")) } }
                withMotion(.fade) { phase = .waiting(q.code) }
                while true {
                    try await Task.sleep(for: service.pause)
                    // One failed question doesn't end it.
                    guard let s = try? await service.check(server, q.secret) else { continue }
                    if !s.token.isEmpty {
                        (draft.server.username, draft.server.password) = ("", s.token)
                        withMotion(.fade) { phase = .done }
                        return allowed()
                    }
                    if s.gone {
                        q = try await service.start(server)
                        withMotion(.fade) { phase = q.code.isEmpty ? .failed(L("sources.quickOff")) : .waiting(q.code) }
                        if q.code.isEmpty { return }
                    }
                }
            } catch is CancellationError {} catch { withMotion(.fade) { phase = .failed(error.localizedDescription) } }
        }
    }

    func stop() { work?.cancel(); work = nil; if isBusy { withMotion(.fade) { phase = .idle } } }
}
