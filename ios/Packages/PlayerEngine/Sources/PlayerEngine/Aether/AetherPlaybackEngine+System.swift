import AetherEngine
import AVFoundation
import AVKit
import Foundation
import MediaPlayer
import Network
import os
import UIKit

/// What became of a film after the app came back: a phone tells it only by its log.
private let returnLog = Logger(subsystem: "io.github.whitebr1ck.myplayergo", category: "return")

extension AetherPlaybackEngine {
    // MARK: Background

    public func willBackground() {
        foregroundCheck?.cancel()
        wasBrokenBefore = isBroken
        guard request != nil, !playsInBackground, !pip.isActive, !airPlay.showsPicture, wantsToPlay else { return }
        // Going away without background sound is a pause, and it stays one.
        if !startsPictureInPictureAutomatically || !pictureInPicture.isPossible { return pause() }
        // Locking the phone opens no small window: the film must not go on by
        // itself after unlocking. Until that is known the engine must not let go of it, as
        // it does at once with what still plays; heard it isn't.
        let mine = ticket
        engine.backgroundPlaybackEnabled = true
        engine.volume = 0
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard let self else { return }
            defer { applyVolume(); allowBackground() }
            guard mine == ticket, UIApplication.shared.applicationState == .background,
                  !pip.isActive, !airPlay.showsPicture, !playsInBackground else { return }
            pause()
        }
    }

    public func didForeground() {
        // It went into the small window by leaving, so it comes back by returning.
        if pip.isActive, !pip.wasAsked { pip.stop() }
        // Back before it was known whether the small window opens.
        applyVolume()
        allowBackground()
        defer { wasBrokenBefore = false }
        // What had failed before is the user's to try again.
        guard request != nil, wasOpen, ownFailure == nil, !wasBrokenBefore else { return }
        foregroundCheck?.cancel()
        foregroundCheck = Task { @MainActor [weak self] in await self?.checkAfterReturn() }
    }

    /// The film is still there from before. iOS takes the sockets of an app it suspends,
    /// though, and AVPlayer then waits for a server that is gone (AetherEngine #1372, #1373),
    /// and a decoder may be gone with them. So: does it go on? Only if not it is opened again.
    private func checkAfterReturn() async {
        let mine = ticket
        func recover(_ why: String) async {
            guard mine == ticket, !Task.isCancelled else { return }
            returnLog.info("opened again: \(why, privacy: .public)")
            servicesWereReset = false
            let plays = wantsToPlay, isGone = engine.needsForegroundVideoRestore
            // Of a session that is there the engine knows whether it plays. Told so as well
            // it takes that for the whole of the wish, and builds nothing.
            if isBroken { try? await reload() } else { try? await rebuild { if isGone { $0.autoplay = plays } } }
        }
        if engine.needsForegroundVideoRestore { return await recover("the engine let it go") }
        // The engine binds its server again on its own; give it that moment.
        try? await Task.sleep(for: .milliseconds(500))

        var last = engine.currentTime
        var came = arrived
        var still: Duration = .zero
        var hasAsked = false
        while mine == ticket, !Task.isCancelled {
            if servicesWereReset { return await recover("the system's media services were reset") }
            if case .error = engine.state { return await recover("it failed") }
            if isBroken { return }
            if !wantsToPlay {
                // Nothing moves that could be watched, so ask the server. Whether the rest
                // is well shows once it plays.
                if engine.state == .paused, !hasAsked {
                    hasAsked = true
                    if !(await serverAnswers()) { return await recover("its server is gone") }
                    returnLog.info("still there, paused")
                }
                still = .zero
                try? await Task.sleep(for: .milliseconds(500))
                last = engine.currentTime
                continue
            }
            try? await Task.sleep(for: .milliseconds(500))
            let now = engine.currentTime
            if engine.state == .playing, abs(now - last) > 0.1 {
                // What is buffered plays on for a while without a server.
                if !(await serverAnswers()) { return await recover("its server is gone") }
                return returnLog.info("goes on")
            }
            last = now
            still += .milliseconds(500)
            // A slow net isn't a dead one. What a channel sends never ends, so it says nothing.
            if arrived != came, !timeline.isLive { came = arrived; still = min(still, .seconds(1)) }
            let dead = still >= .seconds(1) ? !(await serverAnswers()) : false
            if dead || still >= .seconds(8) { return await recover(dead ? "its server is gone" : "nothing moves") }
        }
    }

    /// Bytes from the film's source, by whoever counts them.
    private var arrived: Int64 { source?.bytesRead ?? engine.diagnostics.liveTelemetry?.demuxerBytesFetched ?? 0 }

    /// Every audio and video object of the process is dead then, whatever it says.
    func mediaServicesEnded() {
        servicesWereReset = true
        guard UIApplication.shared.applicationState == .active, request != nil, wasOpen, ownFailure == nil else { return }
        foregroundCheck?.cancel()
        foregroundCheck = Task { @MainActor [weak self] in await self?.checkAfterReturn() }
    }

    /// Whether the address AVPlayer reads from still takes connections. True where there is none.
    private func serverAnswers() async -> Bool {
        guard engine.videoRoute == .loopback, let url = (engine.currentAVPlayerItem?.asset as? AVURLAsset)?.url,
              let host = url.host, let port = url.port.flatMap({ NWEndpoint.Port(rawValue: UInt16($0)) }) else { return true }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        defer { connection.cancel() }
        let once = OneAnswer()
        return await withCheckedContinuation { continuation in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: once.give(true, to: continuation)
                case .failed, .waiting, .cancelled: once.give(false, to: continuation)
                default: break
                }
            }
            connection.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { once.give(false, to: continuation) }
        }
    }

    private final class OneAnswer: @unchecked Sendable {
        private let lock = NSLock()
        private var given = false

        func give(_ value: Bool, to continuation: CheckedContinuation<Bool, Never>) {
            let first = lock.withLock {
                defer { given = true }
                return !given
            }
            if first { continuation.resume(returning: value) }
        }
    }

    // MARK: Now Playing

    func publishNowPlaying() {
        guard request != nil else { return }
        let item = nowPlaying ?? NowPlayingItem(title: request?.title ?? "")
        var info: [String: Any] = [MPMediaItemPropertyTitle: item.title]
        if let subtitle = item.subtitle { info[MPMediaItemPropertyArtist] = subtitle }
        if let album = item.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if let image = item.artwork { info[MPMediaItemPropertyArtwork] = Self.artwork(image) }
        engine.setNowPlayingInfo(info)
    }

    /// The system asks for the picture from a queue of its own.
    private nonisolated static func artwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
    }

    func wireRemoteCommands() {
        engine.nowPlayingCommandInterceptor = { [weak self] command in self?.handle(command) ?? false }
    }

    private func handle(_ command: NowPlayingRemoteCommand) -> Bool {
        let ours: RemoteCommand = switch command {
        case .play: .play
        case .pause: .pause
        case .togglePlayPause: .togglePlayPause
        case .skip(let seconds): .skip(seconds)
        case .changePosition(let position): .seek(to: position)
        case .nextTrack: .next
        case .previousTrack: .previous
        }
        if onRemoteCommand?(ours) == true { return true }
        // The engine does all of it itself, except where its session is over.
        guard isBroken || engine.needsForegroundVideoRestore else { return false }
        switch ours {
        case .play, .togglePlayPause: play()
        case .seek(let position): Task { await seek(to: position, mode: .exact) }
        case .skip(let seconds): Task { await skip(by: seconds) }
        case .pause, .next, .previous: return false
        }
        return true
    }

    public func setRemoteQueue(next: (@MainActor @Sendable () -> Void)?, previous: (@MainActor @Sendable () -> Void)?) {
        engine.setNowPlayingTrackCommands(next: next, previous: previous)
    }

    // MARK: AirPlay

    func observeExternalPlayback() {
        let player = engine.currentAVPlayer
        guard player !== observedPlayer else { return }
        observedPlayer = player
        externalPlayback = player?.observe(\.isExternalPlaybackActive) { [weak self] _, _ in
            Task { @MainActor in self?.updateAirPlay() }
        }
    }

    func updateAirPlay() {
        let output = AVAudioSession.sharedInstance().currentRoute.outputs.first { $0.portType == .airPlay }
        let shows = engine.currentAVPlayer?.isExternalPlaybackActive == true
        let new = AirPlayState(isActive: output != nil || shows, showsPicture: shows, routeName: output?.portName,
                               canMovePicture: engine.airPlayPictureFollowsReceiver)
        if shows { engine.setAirPlayReceiverShowsVideo(true) }
        if new != airPlay { airPlay = new }
    }

    public func movePictureToAirPlay() {
        guard request != nil, engine.airPlayPictureFollowsReceiver else { return }
        engine.setAirPlayReceiverShowsVideo(true)
        // A source of the app's own changes its way only when it is opened again.
        guard engine.airPlayRouteAwaitsLoad else { return }
        Task { try? await reopen(at: timeline.position) }
    }

    // MARK: Picture in Picture

    func wirePictureInPicture() {
        pip.onChange = { [weak self] in
            guard let self else { return }
            let new = PictureInPictureState(isPossible: self.pip.isPossible, isActive: self.pip.isActive)
            if new != self.pictureInPicture { self.pictureInPicture = new }
        }
        pip.onActivity = { [weak self] active in
            guard let self else { return }
            engine.pictureInPictureActive = active
            applyVolume()
            allowBackground()
            // Our overlay can't be in the small window: the system draws them there.
            engine.setNativeSubtitleRendering(active)
            if !active { pauseIfLeft() }
        }
        pip.onRestore = { [weak self] in await self?.onRestoreInterface?() }
    }

    /// The engine's switch is for the small window too: with background sound off
    /// it took the picture away as soon as the app was left.
    func allowBackground() { engine.backgroundPlaybackEnabled = playsInBackground || pip.isActive }

    /// The small window was closed, not opened to its full size: without
    /// background sound that is a pause.
    private func pauseIfLeft() {
        let mine = ticket
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard let self, mine == ticket, UIApplication.shared.applicationState == .background,
                  !pip.isActive, !playsInBackground, !airPlay.showsPicture, wantsToPlay else { return }
            pause()
        }
    }

    public func startPictureInPicture() { pip.start() }
    public func stopPictureInPicture() { pip.stop() }
}

/// The system's controller, always for the layer the engine draws into.
@MainActor
final class PictureInPictureController: NSObject, @MainActor AVPictureInPictureControllerDelegate {
    private(set) var isPossible = false
    private(set) var isActive = false
    /// Started by its button, not by leaving the app.
    private(set) var wasAsked = false
    var onChange: (() -> Void)?
    /// Before it starts, and after it has ended.
    var onActivity: ((Bool) -> Void)?
    var onRestore: (() async -> Void)?
    var startsAutomatically = false {
        didSet { applyAutomatic() }
    }

    private let log = Logger(subsystem: "io.github.whitebr1ck.myplayergo", category: "pip")
    private var controller: AVPictureInPictureController?
    private var target: ObjectIdentifier?
    private var possible: NSKeyValueObservation?

    func follow(layer: AVPlayerLayer?, software: SoftwarePiPSource?) {
        let new = software.map { ObjectIdentifier($0) } ?? layer.map { ObjectIdentifier($0) }
        guard new != target else { return }
        target = new
        possible = nil
        if isActive, controller?.isPictureInPictureActive != true { ended() }
        controller = nil
        if AVPictureInPictureController.isPictureInPictureSupported() {
            if let software {
                controller = software.makePictureInPictureController()
            } else if let layer {
                controller = AVPictureInPictureController(playerLayer: layer)
            }
        }
        controller?.delegate = self
        applyAutomatic()
        possible = controller?.observe(\.isPictureInPicturePossible, options: [.initial]) { [weak self] _, _ in
            Task { @MainActor in self?.update() }
        }
        log.info("controller for \(software != nil ? "software" : layer != nil ? "layer" : "nothing", privacy: .public): made \(self.controller != nil), supported \(AVPictureInPictureController.isPictureInPictureSupported()), automatic \(self.startsAutomatically)")
        update()
    }

    /// Leaving the app doesn't start it on an Apple TV.
    private func applyAutomatic() {
        #if !os(tvOS)
        controller?.canStartPictureInPictureAutomaticallyFromInline = startsAutomatically
        #endif
    }

    func start() {
        log.info("asked to start, possible \(self.controller?.isPictureInPicturePossible == true)")
        wasAsked = true
        controller?.startPictureInPicture()
    }
    func stop() { controller?.stopPictureInPicture() }

    private func update() {
        let new = controller?.isPictureInPicturePossible == true
        if new != isPossible { log.info("possible \(new)") }
        isPossible = new
        onChange?()
    }

    private func began() {
        isActive = true
        onActivity?(true)
        onChange?()
    }

    private func ended() {
        wasAsked = false
        guard isActive else { return }
        isActive = false
        onActivity?(false)
        onChange?()
    }

    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) { log.info("starts"); began() }
    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) { log.info("stopped"); ended() }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: any Error) {
        log.error("didn't start: \(String(describing: error), privacy: .public)")
        ended()
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        Task { @MainActor in
            await onRestore?()
            done(true)
        }
    }
}
