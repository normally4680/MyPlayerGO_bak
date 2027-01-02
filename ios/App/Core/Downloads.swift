import BackgroundTasks
import Foundation
import Observation
import UIKit

/// The download queue: its state from the backend, and what keeps it going
/// when the app leaves the screen.
@Observable
final class Downloads {
    static let shared = {
        let d = Downloads()
        d.listen()
        return d
    }()

    /// What is asked of the backend and of iOS; the tests have their own.
    struct Calls {
        var get: () async throws -> API.DownloadsState = { try await Backend.shared.downloadsGet() }
        var pause: (String) async throws -> Void = { try await Backend.shared.downloadPause($0) }
        var resume: (String) async throws -> Void = { try await Backend.shared.downloadResume($0) }
        var pauseAll: () async throws -> Void = { try await Backend.shared.downloadsPauseAll() }
        var resumeAll: () async throws -> Void = { try await Backend.shared.downloadsResumeAll() }
        /// Asks iOS for time, for the title that is said with it.
        var askForTime: (String) -> Void = { Downloads.askForTime($0) }
    }

    private(set) var state = API.DownloadsState()
    private(set) var isLoaded = false
    @ObservationIgnored private let calls: Calls
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var keeper: (any DownloadKeeper)?
    @ObservationIgnored private var round = DownloadRound()
    @ObservationIgnored private var stopping: Task<Void, Never>?
    private static var isRegistered = false
    private static var taskID: String { (Bundle.main.bundleIdentifier ?? "") + ".downloads" }

    init(calls: Calls = Calls(), defaults: UserDefaults = .standard) { (self.calls, self.defaults) = (calls, defaults) }

    private func listen() {
        Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.willEnterForegroundNotification) { await self?.goOn() }
        }
        Task { [weak self] in
            for await s in Backend.shared.events(API.Events.downloads) { self?.take(s) }
        }
    }

    func load() async { if let s = try? await calls.get() { take(s) } }

    /// Once, as the app starts.
    func start() async {
        await load()
        await goOn()
    }

    var active: [API.DownloadItem] { state.items.filter { $0.state != "done" } }
    var done: [API.DownloadItem] { state.items.filter { $0.state == "done" } }

    /// The download of a film, by its server's item or its address. With a
    /// `version` only that one, or one from before versions were told apart.
    func item(for m: API.MediaItem, version: String = "") -> API.DownloadItem? {
        let all = state.items.filter { $0.serverId == m.serverId && (!m.remoteId.isEmpty ? $0.remoteId == m.remoteId : $0.path == m.path) }
        return version.isEmpty ? all.first : all.first { $0.version == version } ?? all.first { $0.version.isEmpty }
    }

    func start(_ requests: [API.DownloadRequest]) async throws {
        take(try await Backend.shared.downloadsStart(requests))
        keepGoing()
    }

    /// What the user stops stays so, whatever iOS did to it before.
    func pause(_ id: String) async throws {
        pausedBySystem.removeAll { $0 == id }
        try await calls.pause(id)
    }

    func pauseAll() async throws {
        pausedBySystem = []
        try await calls.pauseAll()
    }

    /// Also one that failed.
    func resume(_ id: String) async throws {
        try await calls.resume(id)
        await load()
        keepGoing()
    }

    func resumeAll() async throws {
        try await calls.resumeAll()
        await load()
        keepGoing()
    }

    func take(_ s: API.DownloadsState) {
        let same = s.items.map { $0.id + $0.state } == state.items.map { $0.id + $0.state }
        if same { state = s } else { withMotion(.layout) { state = s } }
        isLoaded = true
        round.take(s.items)
        report()
    }

    // MARK: In the background

    /// Those iOS stopped, not the user: they go on once the app is back.
    @ObservationIgnored private(set) var pausedBySystem: [String] {
        get { defaults.stringArray(forKey: "downloads.pausedBySystem") ?? [] }
        set { defaults.set(newValue, forKey: "downloads.pausedBySystem") }
    }

    func goOn() async {
        await stopping?.value
        // Without an answer nothing is known of them: the next time, then.
        guard let s = try? await calls.get() else { return }
        take(s)
        for id in pausedBySystem {
            // One that can't go on now is tried again when the app is back the next time.
            if state.items.contains(where: { $0.id == id && $0.state == "paused" }) { do { try await calls.resume(id) } catch { continue } }
            pausedBySystem.removeAll { $0 == id }
        }
        if let s = try? await calls.get() { take(s) }
        keepGoing()
    }

    /// Asks iOS to let the queue go on when the app leaves the screen; it
    /// shows the progress itself. Refused: they go on when the app is back.
    func keepGoing() {
        guard keeper == nil, active.contains(where: \.isGoing) else { return }
        calls.askForTime(active.first?.title ?? "")
    }

    private static func askForTime(_ first: String) {
        if !isRegistered {
            isRegistered = BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: .main) { task in
                MainActor.assumeIsolated {
                    guard let task = task as? BGContinuedProcessingTask else { return }
                    task.expirationHandler = { Task { @MainActor in await shared.expire() } }
                    shared.adopt(task)
                }
            }
        }
        guard isRegistered else { return }
        let r = BGContinuedProcessingTaskRequest(identifier: taskID, title: L("downloads.sectionActive"), subtitle: first)
        r.strategy = .queue
        try? BGTaskScheduler.shared.submit(r)
    }

    /// iOS gives its time.
    func adopt(_ k: any DownloadKeeper) {
        keeper = k
        report()
    }

    /// iOS takes it back.
    func expire() async {
        let task = keeper
        keeper = nil
        // Beside those that couldn't go on the last time.
        pausedBySystem += active.filter { $0.isGoing && !pausedBySystem.contains($0.id) }.map(\.id)
        let work = Task { do { try await calls.pauseAll() } catch {} }
        stopping = work
        await work.value
        task?.setTaskCompleted(success: false)
    }

    private func report() {
        guard let keeper else { return }
        let (bytes, total) = round.progress
        keeper.progress.totalUnitCount = total
        keeper.progress.completedUnitCount = bytes
        let going = active.filter(\.isGoing)
        if let first = going.first { keeper.updateTitle(L("downloads.summaryActive", ["count": going.count]), subtitle: first.title); return }
        // Nothing goes on: all of it is here, or the rest failed or was paused.
        if let left = round.left { keeper.updateTitle(L(left.hasFailed ? "downloads.failed" : "downloads.paused"), subtitle: left.title) }
        keeper.setTaskCompleted(success: round.isDone)
        self.keeper = nil
    }
}

/// iOS's task the downloads go on in; the tests have a stand-in.
nonisolated protocol DownloadKeeper: AnyObject {
    var progress: Progress { get }
    func updateTitle(_ title: String, subtitle: String)
    func setTaskCompleted(success: Bool)
}
nonisolated extension BGContinuedProcessingTask: DownloadKeeper {}

/// The downloads iOS shows as one: from the first that goes on until none
/// does. What is finished meanwhile stays in the sum.
struct DownloadRound {
    private var items: [API.DownloadItem] = []
    private var isOver = true

    mutating func take(_ all: [API.DownloadItem]) {
        let goes = all.contains(where: \.isGoing)
        if isOver, goes { items = [] }
        // One that was cancelled leaves it, one that comes meanwhile joins.
        let mine = Set(items.map(\.id))
        items = all.filter { $0.isGoing || mine.contains($0.id) }
        isOver = !goes
    }

    /// What isn't here at its end: one that failed before one that was paused.
    var left: API.DownloadItem? { items.first(where: \.hasFailed) ?? items.first { $0.state != "done" } }
    var isDone: Bool { !items.isEmpty && items.allSatisfy { $0.state == "done" } }

    /// In bytes: of a large film every one is a step iOS sees.
    var progress: (bytes: Int64, total: Int64) {
        let sizes = items.map { max($0.total, $0.bytes) }, known = sizes.filter { $0 > 0 }
        // One whose size isn't known yet counts as much as the others do.
        let usual = known.isEmpty ? 1 : known.reduce(0, +) / known.count
        let total = sizes.reduce(0) { $0 + ($1 > 0 ? $1 : usual) }
        let bytes = items.reduce(0) { $0 + ($1.state == "done" ? max($1.total, $1.bytes) : $1.bytes) }
        // Whole only when all of it is here.
        return isDone ? (Int64(max(1, total)), Int64(max(1, total))) : (Int64(min(bytes, max(0, total - 1))), Int64(max(1, total)))
    }
}

extension AppModel {
    func download(_ items: [API.MediaItem]) {
        Task {
            do {
                try await Downloads.shared.start(items.map(API.DownloadRequest.init))
                Haptics.success()
                Toast.show(L("downloads.toastAdded"), icon: .download)
            } catch { Toast.error(error.localizedDescription) }
        }
    }

    /// What lies on a server the backend downloads from. Every way in asks here.
    func canDownload(_ i: API.MediaItem) -> Bool { i.serverId != "local" && i.shortcutId.isEmpty && !i.isPointer && server(i.serverId).map { ServerKind.downloads.contains($0.protocol) } == true }
    func downloadable(_ items: [API.MediaItem]) -> [API.MediaItem] { items.filter(canDownload) }
}
