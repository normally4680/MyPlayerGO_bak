import PlayerEngine
import SwiftUI

@main
struct MyPlayerGOTVApp: App {
    @State private var startup = Startup()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ZStack {
                // The launch screen's colour until the first page is there.
                AmbientBackground()
                switch startup.state {
                case .starting: EmptyView()
                case .failed(let message): Notice(.database, L("shell.startFailed"), message, action: L("common.retry")) { Task { await startup.start() } }.transition(.opacity)
                case .ready(let session): RootView().environment(session).environment(AppModel.shared).transition(.opacity)
                }
            }
            .motion(.fade, value: startup.state.isReady)
            .task { await startup.start() }
            .onOpenURL { Shelf.shared.open($0) }
        }
        .onChange(of: phase) { _, now in
            switch now {
            case .background: startup.leave()
            case .active: startup.comeBack(); PhoneLink.shared.comeBack()
            default: break
            }
        }
    }
}

/// What was kept, backend, player and data, in this order.
@Observable
final class Startup {
    enum State {
        case starting, failed(String), ready(PlayerSession)
        var isReady: Bool { if case .ready = self { true } else { false } }
    }
    private(set) var state = State.starting
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var isAway = false
    @ObservationIgnored private var watching: Task<Void, Never>?
    private let keeper = Keeper()

    private var session: PlayerSession? { if case .ready(let s) = state { s } else { nil } }

    func start() async {
        guard !isRunning, session == nil else { return }
        isRunning = true
        defer { isRunning = false }
        state = .starting
        let launch = Launch()
        launch.prepare = { [keeper] in keeper.restore() }
        launch.start()
        if case .failed(let m) = launch.phase { state = .failed(m); return }
        do {
            #if DEBUG
            try await DebugSetup.servers()
            #endif
            try await AppModel.shared.load()
            Guide.shared.begin(AppModel.shared)
            SettingsIndex.missing = ["settings.appearance.modeLabel", "settings.appearance.groupAccent", "prefs.tabBar", "prefs.controlStyle", "prefs.gestures", "prefs.minimizing",
                                     "ticket.settingLabel", "prefs.background", "prefs.pip", "downloads.settings.concurrencyLabel", "downloads.settings.limitLabel", "downloads.settings.pauseWhilePlayingLabel",
                                     "downloads.settings.deleteWatchedLabel", "prefs.export", "prefs.import", "settings.about.checkUpdateLabel"]
            SettingsIndex.moved = ["prefs.formats": .library]
            SearchModel.connect()
            let session = PlayerSession(engine: try AetherPlaybackEngine())
            state = .ready(session)
            Shelf.shared.follow(session)
            NetworkWatch.shared.start()
            watching = Task.detached(priority: .utility) { [keeper] in await keeper.watch() }
        } catch { state = .failed(error.localizedDescription) }
    }

    /// The system may end the app and empty its folders from here on.
    func leave() {
        guard let session, !isAway else { return }
        isAway = true
        var hold = UIBackgroundTaskIdentifier.invalid
        let done = { UIApplication.shared.endBackgroundTask(hold); hold = .invalid }
        hold = UIApplication.shared.beginBackgroundTask(expirationHandler: done)
        let position = session.appWillLeave(), settings = Task { await AppModel.shared.saveNow() }
        let sync = Accounts.shared.leaving(after: [position, settings])
        Task {
            await position.value
            await settings.value
            await Shelf.shared.leave()
            // Before the sync too: its server may take longer than the system waits.
            await Task.detached { [keeper] in keeper.save() }.value
            if let sync {
                await sync.value
                // What the sync brought, and its ledger.
                await Task.detached { [keeper] in keeper.save() }.value
            }
            if hold != .invalid { done() }
        }
    }

    func comeBack() {
        guard let session, isAway else { return }
        isAway = false
        Accounts.shared.cameBack(after: session.appCameBack())
    }
}
