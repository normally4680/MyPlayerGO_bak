import Observation
import SwiftUI

/// Trakt and Bangumi: what is watched here is told there, and what was
/// watched elsewhere is marked here. The backend does it; this signs in.
@Observable
final class WatchAccount {
    enum Service: String, CaseIterable, Hashable {
        case trakt, bangumi
        var name: String { self == .trakt ? "Trakt" : "Bangumi" }
        var page: SettingsPage { self == .trakt ? .trakt : .bangumi }
    }
    /// Where a token for Bangumi is made.
    static let tokenPage = URL(string: "https://next.bgm.tv/demo/access-token")!
    static let all = [WatchAccount(.trakt), WatchAccount(.bangumi)]
    static func of(_ s: Service) -> WatchAccount { all[s == .trakt ? 0 : 1] }

    let service: Service
    private(set) var user = ""
    private(set) var error = ""
    private(set) var isLost = false
    private(set) var isSyncing = false
    private(set) var isStarting = false
    /// Media servers' films are told, too.
    private(set) var tellsServers = true
    private(set) var synced: Date?
    /// To be confirmed on Trakt's page.
    private(set) var code = ""
    private(set) var page: URL?

    var isSignedIn: Bool { !user.isEmpty && !isLost }
    var trouble: String { isLost ? L("settings.account.trakt.lost") : error }

    private init(_ s: Service) {
        service = s
        Task { [weak self] in
            switch s {
            case .trakt: for await n in Backend.shared.events(API.Events.trakt) { self?.take(n) }
            case .bangumi: for await n in Backend.shared.events(API.Events.bangumi) { self?.take(n) }
            }
        }
        Task { [weak self] in for await _ in Backend.shared.events(API.Events.accountSwitched) { await self?.load() } }
    }

    private func take(_ s: API.TraktState) {
        withMotion(.layout) {
            (user, error, isLost, isSyncing, tellsServers) = (s.user, s.error, s.lost, s.syncing, s.servers)
            (code, page) = (s.code, URL(string: s.url))
            synced = s.synced > 0 ? Date(ms: s.synced) : nil
        }
    }
    private func take(_ s: API.BangumiState) {
        withMotion(.layout) {
            (user, error, isLost, isSyncing, tellsServers) = (s.user, s.error, s.lost, s.syncing, s.servers)
            synced = s.synced > 0 ? Date(ms: s.synced) : nil
        }
    }

    func load() async {
        switch service {
        case .trakt: if let s = try? await Backend.shared.traktState() { take(s) }
        case .bangumi: if let s = try? await Backend.shared.bangumiState() { take(s) }
        }
    }

    /// Asks Trakt for a code. That it was confirmed comes as an event.
    func start() async throws {
        withMotion(.layout) { isStarting = true; error = "" }
        defer { withMotion(.layout) { isStarting = false } }
        take(try await Backend.shared.traktSignIn())
    }

    func signIn(token: String) async throws { take(try await Backend.shared.bangumiSignIn(token)); Haptics.success() }

    /// The page was left with a code nobody has confirmed.
    func giveUp() { if !code.isEmpty { Task { try? await Backend.shared.traktSignInCancel() } } }

    func sync() async throws {
        withMotion(.layout) { isSyncing = true }
        switch service {
        case .trakt: take(try await Backend.shared.traktSyncNow())
        case .bangumi: take(try await Backend.shared.bangumiSyncNow())
        }
    }

    func tellServers(_ on: Bool) {
        withMotion(.layout) { tellsServers = on }
        Task {
            do { service == .trakt ? try await Backend.shared.traktServers(on) : try await Backend.shared.bangumiServers(on) } catch { Toast.error(error.localizedDescription); await load() }
        }
    }

    func signOut() async throws {
        switch service {
        case .trakt: try await Backend.shared.traktSignOut()
        case .bangumi: try await Backend.shared.bangumiSignOut()
        }
        await load()
    }

    /// When it was in step last, in a few words.
    var when: String {
        guard let d = synced else { return "" }
        return Calendar.current.isDateInToday(d) ? LiveTime.day(d) + " " + LiveTime.clock(d.ms) : d.formatted(.dateTime.month().day().hour().minute().locale(Language.shared.code.locale))
    }
}
