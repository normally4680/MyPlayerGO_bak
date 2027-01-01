import SwiftUI
import XCTest
import PlayerEngine
@testable import MyPlayerGO

/// The whole chain: a share read by Go, its bytes in the player, picture and
/// sound out of it.
@MainActor
final class PlaybackProofTests: XCTestCase {
    private static let session = PlayerSession(engine: try! AetherPlaybackEngine())
    private var session: PlayerSession { Self.session }
    private var engine: any PlaybackEngine { session.engine }

    override func setUp() async throws {
        try await Lab.requireRunning()
        continueAfterFailure = true
        session.engine.volume = 0
    }

    override func tearDown() async throws { session.close() }

    private func open(_ name: String, in folder: String, _ proto: String) async throws {
        let server = try await Backend.shared.upsertServer(Lab.server(proto))
        let item = try await Lab.find(name, in: folder, on: server)
        show(PlayerSurface(engine: engine).ignoresSafeArea().background(.black))
        session.play(item, fromStart: true)
        try await until("the picture of \(name) over \(proto)", 30) { self.session.problem != nil || (self.engine.hasPicture && self.engine.state == .playing) }
        XCTAssertNil(session.problem)
        let t = engine.currentPosition
        try await until("time going on") { self.engine.currentPosition > t + 0.7 }
    }

    func testEveryProtocolPlays() async throws {
        for proto in ["SMB", "WebDAV", "NFS", "SFTP", "FTP"] {
            let start = Date.now
            try await open("H264 AAC 1080p24.mp4", in: "测试/格式", proto)
            print("PROOF \(proto) played after \(String(format: "%.2f", Date.now.timeIntervalSince(start))) s")
            session.close()
        }
    }

    func testMKVSeeksTracksAndSubtitles() async throws {
        try await open("多音轨多字幕.mkv", in: "测试/字幕", "SMB")
        let d = engine.timeline.duration
        XCTAssertGreaterThan(d, 10)
        var worst = 0.0
        for i in 0..<20 {
            let to = Double.random(in: 0...(d - 4))
            let t0 = Date.now
            let ok = await engine.seek(to: to)
            worst = max(worst, Date.now.timeIntervalSince(t0))
            XCTAssertTrue(ok, "seek \(i)")
            XCTAssertEqual(engine.currentPosition, to, accuracy: 1.5)
        }
        print("PROOF 20 seeks, slowest \(String(format: "%.2f", worst)) s")
        print("PROOF audio", engine.audioTracks.map { "\($0.id) \($0.language ?? "-") \(PlaybackText.audio($0))" })
        print("PROOF subtitles", engine.subtitleTracks.map { "\($0.id) \($0.language ?? "-") \($0.kind) \($0.title)" })
        XCTAssertGreaterThan(engine.audioTracks.count, 1)
        let other = try XCTUnwrap(engine.audioTracks.first { $0.id != engine.selectedAudioTrack })
        engine.selectAudioTrack(other.id)
        try await until("the other sound") { self.engine.selectedAudioTrack == other.id && self.engine.state == .playing }
        let sub = try XCTUnwrap(engine.subtitleTracks.first { $0.kind != .bitmap })
        engine.selectSubtitleTrack(sub.id)
        await engine.seek(to: 1)
        try await until("a line of the subtitle", 20) { !self.engine.subtitles.cues.isEmpty }
        engine.beginScrub()
        engine.moveScrub(to: d / 2)
        try await until("a still while scrubbing", 20) { self.engine.scrub?.still != nil }
        await engine.endScrub(commit: true)
        XCTAssertEqual(engine.currentPosition, d / 2, accuracy: 2)
        print("PROOF details", engine.details.map { "\($0.video.map { PlaybackText.name($0.codec) + " " + PlaybackText.dynamicRange($0) } ?? "-")" } ?? "none")
    }

    func testBackgroundAndHistory() async throws {
        try await open("H264 AAC 1080p24.mp4", in: "测试/格式", "SMB")
        await engine.seek(to: 12)
        session.appWillLeave()
        try await Task.sleep(for: .seconds(2))
        session.appCameBack()
        try await until("playing again", 20) { self.engine.state == .playing || self.engine.state == .paused }
        let path = try XCTUnwrap(session.request?.displayPath)
        session.close()
        try await Task.sleep(for: .seconds(1))
        let h = try await Backend.shared.getState().history.first { $0.path == path }
        XCTAssertGreaterThan(try XCTUnwrap(h).positionSec, 10)
    }

    /// Folders are read while a large film plays and is moved about in: neither
    /// holds the other up. Not the film of testServerVanishes: its end stays in
    /// memory for a while, and is played without the server.
    func testPlaysWhileBrowsing() async throws {
        try await Backend.shared.hostClearCache()
        try await open("ProRes 422 PCM 1080p25.mov", in: "测试/格式", "SMB")
        let length = engine.timeline.duration, server = Lab.server("SMB").id
        let browsing = Task { () -> (Int, Double) in
            var n = 0, longest = 0.0
            while !Task.isCancelled {
                let t = Date.now, path = ["/", "/电影", "/千项", "/测试/格式", "/剧集"][n % 5]
                let l = try await Backend.shared.listDirectory(server, path: path)
                XCTAssertFalse(l.entries.isEmpty, path)
                longest = max(longest, Date.now.timeIntervalSince(t)); n += 1
            }
            return (n, longest)
        }
        var slowest = 0.0
        for part in [0.5, 0.1, 0.8, 0.3, 0.6] {
            let t = Date.now
            await engine.seek(to: length * part)
            try await until("playing on after the move to \(part)", 15) { self.engine.state == .playing && self.engine.currentPosition > length * part + 0.5 }
            slowest = max(slowest, Date.now.timeIntervalSince(t))
        }
        browsing.cancel()
        let (count, longest) = try await browsing.value
        XCTAssertNil(session.problem)
        XCTAssertGreaterThan(count, 10)
        XCTAssertLessThan(longest, 3)
        print("PROOF \(count) folders read beside the film, the slowest in \(String(format: "%.2f", longest)) s; slowest move \(String(format: "%.2f", slowest)) s")
    }

    /// The speed on the screen is what came over the network: from a media server, which
    /// the engine reads by itself, from a share, and from a share whose film is there already.
    func testSpeedOnTheScreen() async throws {
        addTeardownBlock { for p in ["jellyfin", "webdav"] { await Lab.control("proto=\(p)&mode=ok") } }
        try await Backend.shared.hostClearCache()
        show(PlayerSurface(engine: engine).ignoresSafeArea().background(.black))
        let limit = 2_000_000.0, jellyfin = try await Backend.shared.upsertServer(Lab.server("Jellyfin")), share = try await Backend.shared.upsertServer(Lab.server("WebDAV"))
        var q = API.MSQuery()
        q.types = ["Movie"]; q.recursive = true; q.limit = 40
        let films = try await Backend.shared.msItems(jellyfin.id, q: q).items
        var plays = films.filter { ["千与千寻", "Arrival", "降临"].contains($0.name) }.compactMap { f in f.media.map { ("Jellyfin \(f.name)", $0) } }
        XCTAssertFalse(plays.isEmpty, "\(films.map(\.name))")
        let file = try await Lab.find("Spirited.Away.2001.1080p.BluRay.x264.DTS.mkv", in: "电影/千与千寻 (2001)", on: share)
        plays += [("WebDAV", file), ("WebDAV again", file)]
        for (name, item) in plays {
            let proto = name.hasPrefix("Jellyfin") ? "jellyfin" : "webdav"
            await Lab.control("proto=\(proto)&mode=slow&kbps=\(Int(limit * 8 / 1000))")
            session.play(item, fromStart: true)
            try await until("motion of \(name)", 40) { self.session.problem != nil || self.engine.state == .playing && self.engine.currentPosition > 0.3 }
            XCTAssertNil(session.problem, name)
            var seen: [Double] = []
            for i in 0..<12 {
                try await Task.sleep(for: .seconds(1))
                if i == 6 { await engine.seek(to: engine.timeline.duration / 2) }
                seen.append(session.speed)
            }
            print("PROOF speed of \(name) (\(engine.statistics?.path.rawValue ?? "-")), at most \(PlayerText.network(limit)):", seen.map(PlayerText.network).joined(separator: ", "))
            XCTAssertLessThan(seen.max()!, limit * 1.5, name)
            if name != "WebDAV again" { XCTAssertGreaterThan(seen.max()!, limit * 0.4, name) }
            session.close()
            try await Task.sleep(for: .seconds(4))
        }
    }

    func testServerVanishes() async throws {
        try await Backend.shared.hostClearCache()
        try await open("Test Jellyfin 4K HEVC HDR10 50M.mp4", in: "测试/HDR", "SMB")
        addTeardownBlock { await Lab.control("proto=smb&mode=ok") } // also for the tests after a failure
        await Lab.control("proto=smb&mode=drop")
        let t0 = Date.now
        Task { await engine.seek(to: engine.timeline.duration * 0.9) }
        try await until("an error", 90) { self.session.problem != nil }
        print("PROOF vanished after \(Int(Date.now.timeIntervalSince(t0))) s:", PlaybackText.of(session.problem))
        await Lab.control("proto=smb&mode=ok")
        session.retry()
        try await until("playing again once the server is back", 40) { self.session.problem == nil && self.engine.state == .playing }
    }

    /// 50 films opened and closed through the whole chain: memory, and the
    /// readers of the backend.
    func testFiftyTimesOpenAndClose() async throws {
        let server = try await Backend.shared.upsertServer(Lab.server("SMB"))
        let names = ["H264 AAC 1080p24.mp4", "HEVC 8bit PCM 1080p25.mov", "MPEG2 AC3 1080i50.ts", "VP9 Opus 720p30.webm"]
        var items: [API.MediaItem] = []
        for n in names { items.append(try await Lab.find(n, in: "测试/格式", on: server)) }
        show(PlayerSurface(engine: engine).ignoresSafeArea().background(.black))
        var marks: [Int] = []
        for i in 0..<50 {
            session.play(items[i % items.count], fromStart: true)
            try await until("film \(i)", 30) { self.session.problem != nil || self.engine.hasPicture && self.engine.state == .playing }
            XCTAssertNil(session.problem, "film \(i)")
            session.close()
            try await Task.sleep(for: .milliseconds(150))
            if i % 10 == 9 { try await Task.sleep(for: .seconds(1)); marks.append(footprintMB()) }
        }
        print("PROOF 50 x open and close, MB after every ten:", marks, "open readers:", MPGOpenFiles())
        XCTAssertLessThan(marks.last! - marks[1], 40)
        XCTAssertLessThanOrEqual(MPGOpenFiles(), 1, "the player keeps the last one")
    }

    /// A script with its fonts inside, 100 MB: read, drawn, and what it takes.
    func testLargeSubtitle() async throws {
        let file = URL.temporaryDirectory.appending(path: "large.ass")
        defer { try? FileManager.default.removeItem(at: file) }
        let megabytes = Int(ProcessInfo.processInfo.environment["SUBTITLE_MB"] ?? "") ?? 100
        try Self.script(at: file, megabytes: megabytes)
        try await open("外挂 ASS SUP VTT.mp4", in: "测试/字幕", "SMB")
        engine.selectSubtitleTrack(nil)
        try await Task.sleep(for: .seconds(1))
        let before = footprintMB(), began = Date.now
        var peak = before
        let watch = Task.detached { () -> Int in
            var most = 0
            while !Task.isCancelled { most = max(most, Self.footprint()); try? await Task.sleep(for: .milliseconds(3)) }
            return most
        }
        let track = try XCTUnwrap(engine.addSubtitle(ExternalSubtitle(url: file, name: "Large", format: "ass")))
        engine.selectSubtitleTrack(track.id)
        let feed = engine.subtitles
        try await until("its lines", 60) { feed.assHeader != nil && !feed.cues.isEmpty }
        let read = Date.now.timeIntervalSince(began)
        let view = SubtitleView(engine: engine)
        view.frame = CGRect(x: 0, y: 0, width: 960, height: 540)
        let window = UIWindow(frame: view.frame); window.addSubview(view); window.isHidden = false
        defer { view.stop(); window.isHidden = true }
        var style = API.SubtitleStyleSettings()
        style.fontSize = 40
        view.take(SubtitleInput(style: style, picture: view.frame, coded: CGSize(width: 1920, height: 1080), screen: view.frame.size, bottomInset: 0, primary: track.id, secondary: nil,
                                header: feed.assHeader, secondHeader: nil, fonts: 0, isHidden: false, ceiling: .infinity, sample: nil))
        try await until("a line on the screen", 60) { (view.layer.sublayers ?? []).contains { ($0.sublayers ?? []).contains { $0.contents != nil } } }
        let drawn = Date.now.timeIntervalSince(began)
        try await Task.sleep(for: .seconds(2))
        watch.cancel()
        peak = await watch.value
        print("PROOF subtitle of \(megabytes) MB: read in \(String(format: "%.1f", read)) s, drawn after \(String(format: "%.1f", drawn)) s; MB before \(before), at most \(peak), then \(footprintMB())")
        XCTAssertNil(session.problem)
        session.close(); view.stop()
        try await Task.sleep(for: .seconds(2))
        print("PROOF subtitle closed, MB", footprintMB())
    }

    /// Lines all along the film, before them fonts of the system as tools put them into a script.
    private static func script(at file: URL, megabytes: Int) throws {
        let files = Set(UIFont.familyNames.flatMap(UIFont.fontNames).compactMap { CTFontDescriptorCopyAttribute(CTFontDescriptorCreateWithNameAndSize($0 as CFString, 12), kCTFontURLAttribute) as? URL })
        let font = try XCTUnwrap(files.compactMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }.filter { (1 << 18...8 << 20).contains($0.count) }.max { $0.count < $1.count })
        var coded = Data(capacity: font.count * 3 / 2)
        font.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            var line = [UInt8]()
            for i in stride(from: 0, to: b.count - 2, by: 3) {
                let v = UInt32(b[i]) << 16 | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2])
                for s in [18, 12, 6, 0] as [UInt32] { line.append(UInt8(v >> s & 63) + 33) }
                if line.count == 80 { line.append(10); coded.append(contentsOf: line); line.removeAll(keepingCapacity: true) }
            }
            line.append(10); coded.append(contentsOf: line)
        }
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let out = try FileHandle(forWritingTo: file)
        defer { try? out.close() }
        out.write(Data("""
        [Script Info]
        ScriptType: v4.00+
        PlayResX: 1920
        PlayResY: 1080

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,PingFang SC,72,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,3,1,2,30,30,40,1

        [Fonts]

        """.utf8))
        for n in 0..<max(1, (megabytes << 20) / coded.count) { out.write(Data("fontname: lab\(n)_0.ttf\n".utf8)); out.write(coded) }
        var lines = "\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n"
        for n in 0..<120 { lines += String(format: "Dialogue: 0,0:%02d:%02d.00,0:%02d:%02d.00,Default,,0,0,0,,第 %d 行 Large\n", n / 60, n % 60, (n + 1) / 60, (n + 1) % 60, n) }
        out.write(Data(lines.utf8))
    }

    private func footprintMB() -> Int { Self.footprint() }
    nonisolated private static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return Int(info.phys_footprint >> 20)
    }

    /// What the files of the lab say they are, and what is done with them.
    func testDolbyVisionIsNamed() async throws {
        let wanted = [
            "Dolby Vision P5 2160p.mkv": "Dolby Vision Profile 5", "Dolby Vision P7 FEL 2160p.mkv": "Dolby Vision Profile 7 FEL",
            "Dolby Vision P7 MEL 2160p.mkv": "Dolby Vision Profile 7 MEL", "Dolby Vision P8.1 2160p.mkv": "Dolby Vision Profile 8.1",
            "Dolby Vision P8.4 2160p.mp4": "Dolby Vision Profile 8.4", "HDR10+ 2160p.mkv": "HDR10+", "HLG 2160p.mp4": "HLG",
        ]
        let server = try await Backend.shared.upsertServer(Lab.server("SMB"))
        show(PlayerSurface(engine: engine).ignoresSafeArea().background(.black))
        for (name, range) in wanted.sorted(by: { $0.key < $1.key }) {
            let item = try await Lab.find(name, in: "测试/HDR", on: server)
            session.play(item, fromStart: true)
            try? await until("details of \(name)", 25) { self.session.problem != nil || (self.engine.details?.video != nil && self.engine.request?.title == self.session.title && !self.session.isOpening) }
            try await Task.sleep(for: .seconds(4))
            let said = engine.details?.video.map(PlaybackText.dynamicRange) ?? "nothing"
            print("PROOF \(name): \(said) | \(engine.statistics?.profile7.map(PlaybackText.profile7) ?? "-") | \(engine.statistics.map { "\($0.path) \($0.videoDecoder)" } ?? "-") | \(PlaybackText.of(session.problem)) | \(engine.state)")
            XCTAssertEqual(said, range, name)
            session.close()
            try await Task.sleep(for: .milliseconds(300))
        }
    }
}

extension PlaybackText {
    static func of(_ p: PlayerSession.Problem?) -> String {
        switch p {
        case nil: "no problem"
        case .message(let m): m
        case .playback(let f, let server): failure(f, server: server) + " [\(f.code)]"
        }
    }
}
