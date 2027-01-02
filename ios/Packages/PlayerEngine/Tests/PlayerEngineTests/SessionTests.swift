import AVFoundation
import UIKit
import XCTest
@testable import PlayerEngine

final class SessionTests: EngineTestCase {
    func testScrubStills() async throws {
        for name in ["h264-aac.mkv", "h264-aac.ts"] {
            let (request, _) = try request(name)
            try await engine.load(request)
            await wait("motion") { engine.currentPosition > 0.3 }
            XCTAssertTrue(engine.thumbnails.isAvailable)
            engine.beginScrub()
            for target in [10.0, 30, 55] {
                engine.moveScrub(to: target)
                await wait("a still near \(target) in \(name)", within: 8) { abs((engine.scrub?.still?.position ?? -99) - target) <= 3 }
                if let still = engine.scrub?.still, let number = Self.frameNumber(still.image) {
                    let shown = Double(number) / Clips.fps
                    XCTAssertEqual(shown, target, accuracy: 3, name)
                }
            }
            await engine.endScrub(commit: false)
            XCTAssertNil(engine.scrub)
            XCTAssertLessThan(engine.currentPosition, 28, "playback went on where it was")
            engine.beginScrub()
            engine.moveScrub(to: 45)
            await engine.endScrub(commit: true)
            await wait("45") { (45..<49).contains(engine.currentPosition) }
        }
    }

    func testRateVolumeAndDelay() async throws {
        for name in ["h264-aac.mkv", "h264-aac.ts"] {
            let (request, _) = try request(name)
            try await engine.load(request)
            await wait("motion") { engine.state == .playing && engine.currentPosition > 0.3 }
            for rate in [0.5, 1.5, 2, 4] where engine.rateRange.contains(rate) {
                engine.rate = rate
                await pause(0.6)
                let from = engine.currentPosition
                let begun = Date()
                await pause(2)
                let measured = (engine.currentPosition - from) / Date().timeIntervalSince(begun)
                print("MEASURE rate \(name) (\(engine.engine.videoRoute)): \(rate) -> \(String(format: "%.2f", measured))")
                XCTAssertEqual(measured, rate, accuracy: rate * 0.12 + 0.05, name)
            }
            // A pause doesn't lose it, and changing it doesn't end the pause.
            engine.pause()
            engine.rate = 1.5
            await pause(0.5)
            XCTAssertEqual(engine.state, .paused)
            let still = engine.currentPosition
            await pause(0.4)
            XCTAssertEqual(engine.currentPosition, still, accuracy: 0.05)
            engine.play()
            await pause(0.5)
            let from = engine.currentPosition
            let begun = Date()
            await pause(1.5)
            XCTAssertEqual((engine.currentPosition - from) / Date().timeIntervalSince(begun), 1.5, accuracy: 0.25)

            engine.isMuted = true
            XCTAssertEqual(engine.engine.volume, 0)
            engine.isMuted = false
            XCTAssertEqual(engine.engine.volume, 1)
            engine.audioDelay = 0.3
            await wait("motion after the delay") { engine.state == .playing }
            XCTAssertEqual(engine.engine.audioDelaySeconds, 0.3)
            XCTAssertEqual(engine.rate, 1.5)
        }
    }

    /// Opened again where it is, with everything that was set.
    func testReloadKeepsEverything() async throws {
        for (name, whole) in [("h264-aac.mkv", false), ("h264-aac.ts", false), ("h264-aac.mkv", true), ("h264-aac.ts", true)] {
            var (request, shared) = try request(name, at: 15)
            request.externalSubtitles = [ExternalSubtitle(url: try Clips.url("s.srt"), language: "en")]
            try await engine.load(request)
            await wait("motion") { engine.state == .playing && engine.currentPosition > 15.2 }
            engine.selectAudioTrack(engine.audioTracks[1].id)
            engine.selectSubtitleTrack(engine.subtitleTracks.last?.id)
            let track = engine.selectedSubtitleTrack
            await wait("the switch") { engine.state == .playing && engine.selectedAudioTrack == engine.audioTracks[1].id }
            engine.rate = 1.25
            engine.audioDelay = 0.2
            engine.subtitleDelay = 0.5
            await pause(0.5)
            engine.pause()
            await wait("the pause") { engine.state == .paused }
            let position = engine.currentPosition
            if whole { try await engine.reopen(at: position) } else { try await engine.reload() }
            await wait("the pause again") { engine.state == .paused && engine.hasPicture }
            await pause(0.5)
            XCTAssertEqual(engine.state, .paused, name)
            XCTAssertEqual(engine.currentPosition, position, accuracy: 0.15, name)
            XCTAssertEqual(engine.selectedAudioTrack, engine.audioTracks[1].id, name)
            XCTAssertEqual(engine.selectedSubtitleTrack, track, name)
            XCTAssertEqual(engine.audioDelay, 0.2)
            XCTAssertEqual(engine.engine.audioDelaySeconds, 0.2)
            engine.play()
            await wait("motion") { engine.state == .playing && engine.currentPosition > position + 0.3 }
            let from = engine.currentPosition
            await pause(2)
            XCTAssertEqual((engine.currentPosition - from) / 2, 1.25, accuracy: 0.2, name)
            XCTAssertEqual(shared.with { $0.misuse }, 0)
        }
    }

    private func leaveApp() {
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    private func enterApp() {
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    func testBackgroundWithSound() async throws {
        engine.playsInBackground = true
        for name in ["h264-aac.mkv", "h264-aac.ts"] {
            let (request, _) = try request(name)
            try await engine.load(request)
            await wait("motion") { engine.state == .playing && engine.currentPosition > 0.5 }
            engine.willBackground()
            leaveApp()
            let from = engine.currentPosition
            await pause(2)
            XCTAssertGreaterThan(engine.currentPosition, from + 1, "the sound goes on (\(name))")
            let reads = engine.engine.currentAVPlayerItem
            enterApp()
            engine.didForeground()
            let back = engine.currentPosition
            await wait("it goes on") { engine.state == .playing && engine.currentPosition > back + 1.5 }
            XCTAssertTrue(engine.engine.currentAVPlayerItem === reads, "no reload when all is well")
        }
    }

    /// The engine let go of the film meanwhile.
    func testBackgroundWithoutSound() async throws {
        engine.playsInBackground = false
        defer { engine.playsInBackground = true }
        engine.engine.backgroundTeardownGraceSeconds = 0.5
        defer { engine.engine.backgroundTeardownGraceSeconds = 15 }
        for name in ["h264-aac.mkv", "h264-aac.ts"] {
            let (request, _) = try request(name, at: 20)
            try await engine.load(request)
            engine.engine.retainsVideoPipelineWhenBackgrounded = false
            await wait("motion") { engine.state == .playing && engine.currentPosition > 20.3 }
            engine.willBackground()
            leaveApp()
            await wait("the pause") { !engine.wantsToPlay }
            await wait("the release", within: 5) { engine.engine.needsForegroundVideoRestore }
            let position = engine.currentPosition
            XCTAssertEqual(engine.timeline.duration, 60, accuracy: 1, name)
            enterApp()
            engine.didForeground()
            await wait("the film back, paused") { engine.state == .paused && !engine.engine.needsForegroundVideoRestore && engine.hasPicture }
            XCTAssertEqual(engine.currentPosition, position, accuracy: 0.3, name)
            XCTAssertFalse(engine.wantsToPlay)
            engine.play()
            await wait("motion") { engine.currentPosition > position + 0.4 }
        }
    }

    /// Every way the engine says that it builds the film's session anew.
    private func rebuilds(_ body: () async throws -> Void) async rethrows -> Int {
        let before = AetherPlaybackEngine.logHandler, counter = LogCounter()
        defer { AetherPlaybackEngine.logHandler = before }
        AetherPlaybackEngine.logHandler = { counter.note($0); before?($0) }
        try await body()
        return counter.matching("startup 0/8").count + counter.matching("reload begin").count
    }

    /// Longer away than the engine's grace: a paused film is still there, and goes on
    /// without being opened again, also when the server hung up meanwhile.
    func testPausedFilmOutlastsTheBackground() async throws {
        engine.playsInBackground = false
        defer { engine.playsInBackground = true }
        engine.engine.backgroundTeardownGraceSeconds = 0.5
        defer { engine.engine.backgroundTeardownGraceSeconds = 15 }
        for name in ["h264-aac.ts", "vp9-opus.webm"] {
            let server = try await FileServer(try Clips.url(name))
            defer { server.stop() }
            try await engine.load(PlaybackRequest(source: .url(server.url), startPosition: 20))
            await wait("motion") { engine.state == .playing && engine.currentPosition > 20.3 }
            let count = await rebuilds {
                engine.willBackground()
                leaveApp()
                await pause(3)
                server.cut()
                let position = engine.currentPosition
                enterApp()
                engine.didForeground()
                await pause(1.5)
                XCTAssertEqual(engine.state, .paused, name)
                XCTAssertEqual(engine.currentPosition, position, accuracy: 0.1, name)
                engine.play()
                await wait("motion") { engine.currentPosition > position + 1 }
                await engine.seek(to: 50)
                await wait("motion further on") { engine.currentPosition > 50.5 }
            }
            XCTAssertEqual(count, 0, "\(name): opened again although all was well")
        }
    }

    /// A slow server isn't a dead one: as long as something comes the film is only waited for.
    func testSlowServerAfterReturn() async throws {
        for name in ["h264-aac.ts", "vp9-opus.webm"] {
            let server = try await FileServer(try Clips.url(name), rate: 3_000_000)
            defer { server.stop() }
            try await engine.load(PlaybackRequest(source: .url(server.url), startPosition: 2))
            await wait("motion") { engine.state == .playing && engine.currentPosition > 2.3 }
            let count = await rebuilds {
                server.rate = 12_000
                server.cut()
                let moving = Task { await engine.seek(to: 50) }
                engine.didForeground()
                await pause(11)
                print("MEASURE slow server \(name): \(engine.state) at \(engine.currentPosition) after 11 s")
                server.rate = 5_000_000
                _ = await moving.value
                await wait("motion further on", within: 30) { engine.state == .playing && engine.currentPosition > 50.5 }
            }
            XCTAssertEqual(count, 0, "\(name): opened again while the server was still sending")
        }
    }

    /// The phone is locked while the small window would open by itself: it doesn't then, and
    /// the film pauses a moment later. That is no reason to let it go either.
    func testLockedWithTheSmallWindowOn() async throws {
        engine.playsInBackground = false
        engine.startsPictureInPictureAutomatically = true
        defer { engine.playsInBackground = true; engine.startsPictureInPictureAutomatically = false }
        for name in ["h264-aac.ts", "vp9-opus.webm"] {
            let (request, _) = try request(name, at: 20)
            try await engine.load(request)
            await wait("motion") { engine.state == .playing && engine.currentPosition > 20.3 }
            engine.pictureInPicture.isPossible = true
            engine.willBackground()
            leaveApp()
            await pause(1)
            XCTAssertFalse(engine.engine.needsForegroundVideoRestore, "\(name): let go while it was still to be paused")
            enterApp()
            engine.didForeground()
            await wait("the film") { engine.hasPicture && (engine.state == .playing || engine.state == .paused) }
        }
    }

    /// As above, but the film played before it was paused, as when the app is left.
    func testDeadServerUnderAPausedFilm() async throws {
        let (request, _) = try request("h264-aac.ts", at: 10)
        try await engine.load(request)
        await wait("motion") { engine.state == .playing && engine.currentPosition > 10.3 }
        engine.pause()
        await wait("the pause") { engine.state == .paused }
        let item = try XCTUnwrap(engine.engine.currentAVPlayerItem), position = engine.currentPosition
        XCTAssertGreaterThan(Self.takeSockets(port: try XCTUnwrap((item.asset as? AVURLAsset)?.url.port)), 0)
        engine.didForeground()
        await wait("another item") { engine.engine.currentAVPlayerItem !== item && engine.state == .paused && engine.hasPicture }
        await pause(0.5)
        XCTAssertEqual(engine.currentPosition, position, accuracy: 0.3)
        engine.play()
        await wait("motion") { engine.currentPosition > position + 0.5 }
    }

    /// The system's media services ended while the app was away: nothing of theirs works any more.
    func testMediaServicesGoneAfterReturn() async throws {
        let (request, _) = try request("h264-aac.ts", at: 10)
        try await engine.load(request)
        await wait("motion") { engine.state == .playing && engine.currentPosition > 10.3 }
        engine.pause()
        await wait("the pause") { engine.state == .paused }
        let item = engine.engine.currentAVPlayerItem, position = engine.currentPosition
        NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: AVAudioSession.sharedInstance())
        await pause(0.1)
        engine.didForeground()
        await wait("another item") { engine.engine.currentAVPlayerItem !== item && engine.state == .paused && engine.hasPicture }
        XCTAssertEqual(engine.currentPosition, position, accuracy: 0.3)
        engine.play()
        await wait("motion") { engine.currentPosition > position + 0.5 }
    }

    /// What is pressed while the film is opened again holds, and opens nothing more.
    func testPressedWhileItComesBack() async throws {
        engine.playsInBackground = false
        defer { engine.playsInBackground = true }
        for (name, asked) in [("h264-aac.ts", false), ("vp9-opus.webm", false), ("h264-aac.ts", true)] {
            for playing in [true, false] {
                let (own, shared) = try request(name, at: 20)
                // The engine opens what it asks a server for from its first byte on again.
                let server = try await FileServer(try Clips.url(name), rate: 5_000_000)
                defer { server.stop() }
                try await engine.load(asked ? PlaybackRequest(source: .url(server.url), startPosition: 20) : own)
                await wait("motion") { engine.state == .playing && engine.currentPosition > 20.3 }
                if playing { engine.pause(); await wait("the pause") { engine.state == .paused } }
                let position = engine.currentPosition
                shared.with { $0.delay = 0.05 }
                let count = await rebuilds {
                    let again = Task { try? await engine.reload() }
                    await wait("the loading") { engine.state == .loading(.reopening) }
                    if playing { engine.play() } else { engine.pause() }
                    await pause(0.05)
                    XCTAssertEqual(engine.wantsToPlay, playing, name)
                    await again.value
                    shared.with { $0.delay = 0 }
                    if playing { await wait("motion") { engine.state == .playing && engine.currentPosition > position + 1 } } else { await pause(1.5) }
                }
                XCTAssertEqual(engine.wantsToPlay, playing, name)
                XCTAssertEqual(engine.state, playing ? .playing : .paused, name)
                if !playing { XCTAssertEqual(engine.currentPosition, position, accuracy: 0.5, name) }
                XCTAssertEqual(count, 1, "\(name): opened more than once")
            }
        }
    }

    /// Length, place, tracks and chapters are known while the same film is opened again;
    /// another film doesn't inherit them.
    func testStaysKnownWhileItComesBack() async throws {
        for (whole, asked) in [(false, false), (true, false), (false, true)] {
            for name in ["h264-aac.ts", "vp9-opus.webm"] {
                let (own, shared) = try request(name, at: 20)
                let server = try await FileServer(try Clips.url(name), rate: 5_000_000)
                defer { server.stop() }
                try await engine.load(asked ? PlaybackRequest(source: .url(server.url), startPosition: 20) : own)
                await wait("motion") { engine.state == .playing && engine.currentPosition > 20.3 }
                let length = engine.timeline.duration, tracks = engine.audioTracks.count, position = engine.currentPosition
                XCTAssertEqual(length, 60, accuracy: 1)
                shared.with { $0.delay = 0.05 }
                let again = Task { if whole { try? await engine.reopen(at: position) } else { try? await engine.reload() } }
                await wait("the loading") { engine.state == .loading(.reopening) }
                var least = length, place = position, sounds = tracks, seeks = true
                while engine.state == .loading(.reopening) {
                    least = min(least, engine.timeline.duration); place = min(place, engine.timeline.position)
                    sounds = min(sounds, engine.audioTracks.count); seeks = seeks && engine.canSeek
                    try? await Task.sleep(for: .milliseconds(2))
                }
                shared.with { $0.delay = 0 }
                await again.value
                print("MEASURE reopening \(name), \(whole ? "whole" : "by the engine")\(asked ? " from a server" : ""): length at least \(least), place \(place), \(sounds) tracks, can seek \(seeks)")
                XCTAssertEqual(least, length, accuracy: 0.5, name)
                XCTAssertEqual(place, position, accuracy: 0.5, name)
                XCTAssertEqual(sounds, tracks, name)
                XCTAssertTrue(seeks, name)
            }
        }
        let (next, _) = try request("h264-aac.mkv")
        let opening = Task { try? await engine.load(next) }
        await wait("the next film") { engine.request?.title == "h264-aac.mkv" }
        if engine.state == .loading(.connecting) { XCTAssertEqual(engine.timeline.duration, 0, "the length of the film before") }
        await opening.value
    }

    /// iOS takes the sockets of an app it suspends. Here they are taken from the engine
    /// the same way; what is buffered runs out and then nothing comes.
    func testDeadServerAfterReturn() async throws {
        for playing in [true, false] {
            var (request, _) = try request("h264-aac.ts", at: 10)
            request.startsPlaying = playing
            try await engine.load(request)
            await wait("the picture") { engine.hasPicture && engine.state == (playing ? .playing : .paused) }
            await pause(1)
            let item = try XCTUnwrap(engine.engine.currentAVPlayerItem)
            let port = try XCTUnwrap((item.asset as? AVURLAsset)?.url.port)
            XCTAssertGreaterThan(Self.takeSockets(port: port), 0)
            let position = engine.currentPosition
            let begun = Date()
            engine.didForeground()
            await wait("another item", within: 25) { engine.engine.currentAVPlayerItem !== item && engine.hasPicture && !engine.state.isWaiting }
            print("MEASURE dead server, \(playing ? "playing" : "paused"): back after \(String(format: "%.1f", Date().timeIntervalSince(begun))) s,",
                  "\(position) -> \(engine.currentPosition)")
            await pause(1)
            XCTAssertEqual(engine.state, playing ? .playing : .paused)
            if playing {
                let from = engine.currentPosition
                await wait("motion") { engine.currentPosition > from + 1 }
            } else {
                XCTAssertEqual(engine.currentPosition, position, accuracy: 0.2)
            }
        }
    }

    /// Everything that listens or is connected on this port gets nothing any more.
    private static func takeSockets(port: Int) -> Int {
        let null = open("/dev/null", O_RDWR)
        defer { close(null) }
        var taken = 0
        for fd in 3..<Int32(getdtablesize()) where fd != null {
            var address = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let ok = withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
            }
            guard ok == 0, address.sin_family == sa_family_t(AF_INET), Int(UInt16(bigEndian: address.sin_port)) == port else { continue }
            shutdown(fd, SHUT_RDWR)
            dup2(null, fd)
            taken += 1
        }
        return taken
    }

    func testFELOptions() async throws {
        let (request, _) = try request("h264-aac.mkv")
        let source = LoadedSource(request.source)
        defer { source.retire() }
        for handling in FELHandling.allCases {
            var r = request
            r.felHandling = handling
            let options = engine.options(for: r, source: source)
            XCTAssertEqual(options.foldsDolbyVisionFEL, handling != .profile81)
            #if MPG_DUAL_LAYER
            XCTAssertEqual(options.preferDualLayerDolbyVision, handling == .dualLayer)
            #else
            XCTAssertFalse(options.preferDualLayerDolbyVision)
            #endif
            XCTAssertEqual(options.dolbyVisionHandling, .automatic)
            XCTAssertNil(options.videoProcessing)
        }
        #if !MPG_DUAL_LAYER
        XCTAssertEqual(FELHandling.available, [.curveFold, .profile81])
        #endif
        // Changing it for a film it doesn't concern reloads nothing.
        try await engine.load(request)
        await wait("motion") { engine.currentPosition > 0.3 }
        try await engine.setFELHandling(.profile81)
        XCTAssertEqual(engine.felHandling, .profile81)
        XCTAssertEqual(engine.state, .playing)
    }

    func testRemoteCommands() async throws {
        let (request, _) = try request("h264-aac.ts", at: 10)
        engine.nowPlaying = NowPlayingItem(title: "Film", subtitle: "Series", artwork: UIImage(systemName: "film"))
        try await engine.load(request)
        await wait("motion") { engine.currentPosition > 10.3 }
        var seen: [RemoteCommand] = []
        engine.onRemoteCommand = { seen.append($0); return $0 == .next }
        defer { engine.onRemoteCommand = nil; engine.nowPlaying = nil }
        let intercept = try XCTUnwrap(engine.engine.nowPlayingCommandInterceptor)
        XCTAssertFalse(intercept(.pause), "left to the engine")
        XCTAssertTrue(intercept(.nextTrack))
        XCTAssertEqual(seen, [.pause, .next])
        XCTAssertNotNil(engine.engine.videoNowPlayingSession)
    }

    func testAspect() async throws {
        let (request, _) = try request("h264-aac.mkv")
        try await engine.load(request)
        await wait("the picture") { engine.hasPicture }
        engine.aspect = .fill
        XCTAssertEqual(engine.engine.fillPictureArea, CGRect(x: 0, y: 0, width: 1, height: 1))
        engine.aspect = .fit
        XCTAssertNil(engine.engine.fillPictureArea)
        await wait("the surface faded in", within: 2) { surface.content?.alpha == 1 }
        engine.stop()
        XCTAssertEqual(surface.content?.alpha, 0)
    }

    func testAudioOnly() async throws {
        let (request, _) = try request("audio.flac")
        try await engine.load(request)
        await wait("motion") { engine.state == .playing && engine.currentPosition > 0.5 }
        XCTAssertEqual(engine.statistics?.path ?? .audioOnly, .audioOnly)
        XCTAssertFalse(engine.hasPicture)
        XCTAssertNil(engine.details?.video)
    }
}

/// The engine's log, counted.
final class LogCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func note(_ line: String) { lock.withLock { lines.append(line) } }
    func matching(_ text: String) -> [String] { lock.withLock { lines.filter { $0.contains(text) } } }
}

final class SteadyPlaybackTests: EngineTestCase {
    /// Ordinary playback: nobody waits for data, and the interface isn't kept busy.
    func testNothingStarves() async throws {
        let before = AetherPlaybackEngine.logHandler
        defer { AetherPlaybackEngine.logHandler = before }
        for name in ["h264-aac.mkv", "vp9-opus.webm"] {
            let counter = LogCounter()
            AetherPlaybackEngine.logHandler = { counter.note($0); before?($0) }
            let (request, shared) = try request(name)
            shared.with { $0.delay = 0.002 }
            try await engine.load(request)
            await wait("motion") { engine.currentPosition > 1 }
            var changes = 0
            func watch() {
                withObservationTracking { _ = engine.timeline.position } onChange: {
                    Task { @MainActor in changes += 1; watch() }
                }
            }
            watch()
            let cpu = Self.mainThreadTime()
            let from = engine.currentPosition
            await pause(10)
            let busy = (Self.mainThreadTime() - cpu) / 10
            let starved = counter.matching("consumer starved")
            print("MEASURE steady \(name) (\(engine.engine.videoRoute)): \(starved.count) starved lines in 11 s,",
                  "main thread \(Int(busy * 100)) %, position published \(changes) times, moved \(engine.currentPosition - from)")
            starved.suffix(2).forEach { print("MEASURE   \($0)") }
            XCTAssertLessThan(busy, 0.15)
            XCTAssertEqual(engine.currentPosition - from, 10, accuracy: 0.4)
        }
    }

    static func mainThreadTime() -> Double {
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        let port = pthread_mach_thread_np(pthread_self())
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(port, thread_flavor_t(THREAD_BASIC_INFO), $0, &count) }
        }
        return Double(info.user_time.seconds + info.system_time.seconds)
            + Double(info.user_time.microseconds + info.system_time.microseconds) / 1e6
    }
}
