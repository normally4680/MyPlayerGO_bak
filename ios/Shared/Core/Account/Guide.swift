import SwiftUI

/// 欢迎引导: whether it shows. The backend marks an empty data folder "pending"
/// (`settings.onboarding`), finishing or skipping writes "done"; 设置 › 关于
/// opens it again.
@Observable
final class Guide {
    static let shared = Guide()

    /// The first start: it lies over the app from its first frame on.
    private(set) var isFirst = false
    /// The app's own pages exist. On a first start they are made behind the last
    /// step, so that they stand there finished when the guide goes.
    private(set) var showsApp = true
    /// Opened again from 关于.
    var isReopened = false
    @ObservationIgnored private var isLeaving = false

    private static let begun = "guideBegan"

    /// Once, with the data loaded and before the first page.
    func begin(_ model: AppModel) {
        guard model.settings.onboarding == "pending" else { return }
        #if DEBUG
        if DebugSetup.keepsGuideAway { settle(model); return }
        #endif
        // Versions without a guide left "pending" behind too: who already has
        // something here and never saw the guide doesn't need it. One that was
        // broken off comes again, whatever was added in it.
        if !UserDefaults.standard.bool(forKey: Self.begun), model.hasSomething { settle(model); return }
        UserDefaults.standard.set(true, forKey: Self.begun)
        isFirst = true
        showsApp = false
    }

    /// The last step is there: the app behind it may begin to load.
    func prepareApp() { if !showsApp { showsApp = true } }

    func finish(_ model: AppModel) {
        if isReopened { isReopened = false }
        guard isFirst, !isLeaving else { return }
        isLeaving = true
        settle(model)
        let wasReady = showsApp
        showsApp = true
        Task {
            // The home is laid out, and has asked its servers, before it is seen.
            if !wasReady { try? await Task.sleep(for: .milliseconds(120)) }
            let end = ContinuousClock.now + .milliseconds(900)
            while Self.homeWaits(model), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(50)) }
            withAnimation(Motion.isReduced ? Motion.fade.animation : .smooth(duration: 0.5)) { isFirst = false }
            isLeaving = false
        }
    }

    private func settle(_ model: AppModel) {
        UserDefaults.standard.removeObject(forKey: Self.begun)
        model.settings.onboarding = "done"
        Task { await model.saveNow() }
    }

    private static func homeWaits(_ model: AppModel) -> Bool {
        guard !model.servers.isEmpty || !model.shortcuts.isEmpty else { return false }
        return !LibraryStore.shared.hasLoaded || model.mediaServers.contains { let h = MediaServers.shared.home($0.id); return h.value == nil && h.error == nil }
    }
}

private extension AppModel {
    /// Anything of the user's own.
    var hasSomething: Bool {
        !servers.isEmpty || !shortcuts.isEmpty || !history.isEmpty || !favoriteIds.isEmpty || !pins.isEmpty || hasLiveSources || settings.accountEnabled || profiles.count > 1
    }
}
