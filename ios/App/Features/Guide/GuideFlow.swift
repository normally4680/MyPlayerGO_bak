import SwiftUI

/// Where the guide is, and what its steps show.
@Observable
final class GuideFlow {
    enum Step: Int, CaseIterable, Identifiable { case welcome, appearance, account, servers, done; var id: Int { rawValue } }
    enum Sheet: Identifiable, Hashable { case signIn, create, addServer, server(String); var id: Self { self } }

    private(set) var step = Step.welcome
    /// Where the pages stand between the steps, for the dots.
    var progress: Double = 0
    var sheet: Sheet?
    /// From the sheet's coming until it is wholly gone.
    @ObservationIgnored private var isCovered = false
    /// What is there already. It changes when no sheet covers it, so that one sees it come.
    private(set) var account: API.LocalProfile?
    private(set) var servers: [API.MountServer] = []

    @ObservationIgnored private var advancing: Task<Void, Never>?

    func start(_ model: AppModel) { (account, servers) = (model.account, model.servers) }

    // MARK: Going

    /// Moves the pages; the pager's.
    @ObservationIgnored var slide: ((Step) -> Void)?

    func go(_ to: Step) {
        stay()
        guard to != step else { return }
        withMotion(.quick) { step = to }
        slide?(to)
    }
    func next() { if let s = Step(rawValue: step.rawValue + 1) { go(s) } }
    func back() { if let s = Step(rawValue: step.rawValue - 1) { go(s) } }
    /// Nothing goes on by itself any more.
    func stay() { advancing?.cancel(); advancing = nil }

    /// A finger moves the pages: more than half of the next one is there.
    func passed() { if let s = Step(rawValue: Int(progress.rounded())), s != step { withMotion(.quick) { step = s } } }
    /// Making the app takes a moment: not while the pages move.
    func settled() { if step == .done { Guide.shared.prepareApp() } }

    // MARK: What was done

    func show(_ s: Sheet) { stay(); isCovered = true; sheet = s }

    func update(_ model: AppModel) {
        guard !isCovered else { return }
        let account = model.account, servers = model.servers
        if account != self.account || servers != self.servers { withMotion(.layout) { (self.account, self.servers) = (account, servers) } }
    }

    /// The screen stands still for some tenths of a second as a sheet is taken
    /// away (seen on film, simulator, iOS 27.2): a movement begun at once is lost.
    func sheetClosed(_ model: AppModel) {
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            if sheet == nil { uncovered(model) }
        }
    }

    private func uncovered(_ model: AppModel) {
        guard isCovered else { return }
        let hadAccount = account != nil
        isCovered = false
        update(model)
        guard !hadAccount, let account, step == .account else { return }
        UIAccessibility.post(notification: .announcement, argument: account.shownName)
        // Seen for a moment, then on; who listens goes on by themselves.
        guard !UIAccessibility.isVoiceOverRunning else { return }
        advancing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self, step == .account, sheet == nil else { return }
            next()
        }
    }
}
