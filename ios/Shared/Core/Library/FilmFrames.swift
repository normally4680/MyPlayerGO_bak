import CryptoKit
import ImageIO
import Observation
import PlayerEngine
import SwiftUI
import UniformTypeIdentifiers

/// For a file nobody has a picture of: one out of the film itself, near the
/// place where it was left. They lie with the other pictures in the caches.
@Observable
final class FilmFrames {
    static let shared = FilmFrames()

    /// One film; views observe it alone.
    @Observable
    final class Slot {
        /// The address of its picture; empty without one.
        fileprivate(set) var image = ""
        /// The second it was made for.
        @ObservationIgnored fileprivate var at = 0
        @ObservationIgnored fileprivate var failed: Date?
    }

    @ObservationIgnored private var slots: [String: Slot] = [:]
    @ObservationIgnored private var isReading = false
    /// The files from earlier, by the name of their film.
    @ObservationIgnored private lazy var kept: [String: String] = {
        let all = (try? FileManager.default.contentsOfDirectory(atPath: ImageStore.shared.folder.path)) ?? []
        return Dictionary(all.compactMap { n in n.hasPrefix("frame-") ? (String(n.prefix(38)), n) : nil }) { $1 }
    }()
    /// Who makes them; tests put one of their own there.
    @ObservationIgnored var make: (API.MediaItem, [Double]) async throws -> CGImage? = { i, places in
        try await MediaProbe.still(of: FileDetails.source(i), at: places, width: 1280)
    }

    func slot(for i: API.MediaItem) -> Slot {
        let key = MetaStore.key(i)
        if let s = slots[key] { return s }
        let s = Slot()
        slots[key] = s
        if let n = kept[Self.name(key)] {
            s.image = ImageStore.shared.folder.appending(path: n).path
            s.at = Int(n.dropFirst(39).prefix { $0.isNumber }) ?? 0
        }
        return s
    }

    /// Sees to it that a film has its picture, for as long as the task lives:
    /// that of a card in sight. One at a time, and none while something plays.
    func want(_ i: API.MediaItem, progress: Double, seconds: Double, beside session: PlayerSession) async {
        guard FileDetails.canRead(i) else { return }
        let s = slot(for: i), places = Self.places(progress, seconds), at = Int(places[0])
        func isThere() -> Bool { !s.image.isEmpty && (seconds == 0 || abs(s.at - at) < 60) && FileManager.default.fileExists(atPath: s.image) }
        while !isThere() {
            if let f = s.failed, f.timeIntervalSinceNow > -600 { return }
            while isReading || Self.isBusy(session) || NetworkWatch.shared.isCostly {
                try? await Task.sleep(for: .milliseconds(400))
                if Task.isCancelled { return }
            }
            isReading = true
            let work = Task { try await make(i, places) }
            let watch = Task { for await busy in Observations({ Self.isBusy(session) }) where busy { work.cancel() } }
            let answer = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
            watch.cancel()
            isReading = false
            switch answer {
            case .success(let image?): await keep(image, MetaStore.key(i), s, at)
            case .failure(is CancellationError): break
            case .success(nil), .failure: s.failed = .now
            }
            if Task.isCancelled { return }
        }
    }

    private func keep(_ image: CGImage, _ key: String, _ s: Slot, _ at: Int) async {
        let folder = ImageStore.shared.folder, name = Self.name(key)
        let file = folder.appending(path: "\(name)-\(at).jpg"), old = s.image
        guard await Task.detached(priority: .utility, operation: { Self.write(image, to: file) }).value else { s.failed = .now; return }
        // In memory before it is shown: the one from before doesn't flash away.
        _ = await ImageStore.shared.load(file.path, pixels: 1280)
        s.at = at
        withMotion(.fade) { s.image = file.path }
        if !old.isEmpty, old != file.path { try? FileManager.default.removeItem(atPath: old) }
    }

    /// A film has the server and the decoder to itself; music only while it loads.
    private static func isBusy(_ s: PlayerSession) -> Bool { s.kind == .audio ? s.needsTheServer : s.isActive }

    /// Where it was left; one that is over, or barely begun, shows a scene of
    /// its first half and not its credits. The later ones are for when that is black.
    static func places(_ progress: Double, _ seconds: Double) -> [Double] {
        guard seconds > 0 else { return [300, 600] }
        return (progress > 0.02 && progress < 0.93 ? [progress] : []).map { $0 * seconds } + [0.25, 0.4, 0.6].map { $0 * seconds }
    }

    nonisolated private static func name(_ key: String) -> String { "frame-" + SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() }

    nonisolated private static func write(_ image: CGImage, to file: URL) -> Bool {
        guard let d = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        return CGImageDestinationFinalize(d)
    }

    /// Forgets what this run knows; the folder still has it.
    func forget() { slots = [:]; kept = [:] }
}

extension View {
    /// While it is in sight, the film gets a picture of its own; for one that
    /// has no other.
    func filmFrame(_ i: API.MediaItem, progress: Double, seconds: Double, isWanted: Bool, after wait: Double = 0.6) -> some View { modifier(FilmFrame(item: i, progress: progress, seconds: seconds, isWanted: isWanted, wait: wait)) }

    /// The same for a file on its page or beside its name; how far it was seen
    /// and how long it is are looked up.
    func filmFrame(_ i: API.MediaItem?) -> some View { modifier(FrameOfFile(item: i)) }
}

extension API.MediaItem {
    /// The picture out of the film, where nobody has another one of it; empty
    /// until it is there.
    var frame: String { lacksPicture ? FilmFrames.shared.slot(for: self).image : "" }

    /// Neither beside the file nor from its match.
    fileprivate var lacksPicture: Bool {
        guard FileDetails.canRead(self), kind != "image" else { return false }
        let m = MetaStore.shared.slot(for: self).meta
        return [posterUrl, backdropUrl, m?.posterUrl ?? "", m?.backdropUrl ?? "", m?.stillUrl ?? ""].allSatisfy(\.isEmpty)
    }
}

private struct FrameOfFile: ViewModifier {
    let item: API.MediaItem?
    @Environment(AppModel.self) private var model
    func body(content: Content) -> some View {
        let i = item ?? API.MediaItem()
        let long = [model.entry(of: i)?.durationSec ?? 0, Double(i.durationSec), FileDetails.shared.slot(for: i).details?.duration ?? 0].first { $0 > 0 } ?? 0
        // How long it is comes with its details; asked earlier, the place would be a guess.
        content.filmFrame(i, progress: model.progress(of: i), seconds: long, isWanted: item != nil && i.lacksPicture && (long > 0 || FileDetails.shared.slot(for: i).isSilent),
                          // Its match may come any moment, with a better one.
                          after: item != nil && i.awaitsMatch ? 4 : 0.6)
    }
}

private struct FilmFrame: ViewModifier {
    let item: API.MediaItem
    let progress: Double, seconds: Double
    let isWanted: Bool
    let wait: Double
    @Environment(PlayerSession.self) private var session
    private struct Request: Hashable { var key: String; var at: Double; var isWanted: Bool; var wait: Double }
    func body(content: Content) -> some View {
        content.task(id: Request(key: MetaStore.key(item), at: progress, isWanted: isWanted, wait: wait)) {
            // Not for a card that only passes, nor before its match had a moment to come.
            guard isWanted, (try? await Task.sleep(for: .seconds(wait))) != nil else { return }
            await FilmFrames.shared.want(item, progress: progress, seconds: seconds, beside: session)
        }
    }
}
