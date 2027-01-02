import Observation
import PlayerEngine
import SwiftUI
import UniformTypeIdentifiers

/// 截图: the film's own picture, without what lies on it. A television has no Photos:
/// a phone fetches them from a page this one serves in the home network.
@Observable
final class Shots {
    static let shared = Shots()

    /// The newest last. They are kept until the app starts again.
    private(set) var all: [URL] = []
    private(set) var latest: UIImage?
    /// The page with all of them; nil: no network at home.
    private(set) var address: String?
    private(set) var trouble: String?
    private(set) var isBusy = false
    @ObservationIgnored private let folder = URL.cachesDirectory.appending(path: "shots", directoryHint: .isDirectory)

    init() {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// The frame that is on the screen; the film stands still then. False: it couldn't be had.
    func take(_ engine: any PlaybackEngine) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        defer { isBusy = false }
        engine.pause()
        guard let frame = await engine.captureFrame() else { return false }
        let to = folder.appending(path: Self.name(.now, after: all.map(\.lastPathComponent)))
        guard await Task.detached(operation: { Self.write(frame, to) }).value else { return false }
        all.append(to)
        latest = UIImage(cgImage: frame)
        #if DEBUG
        if CommandLine.arguments.contains("-alone") { try? await Backend.shared.hostPhoneLab() }
        #endif
        do { address = try await Backend.shared.hostPhoneShots(folder.path(percentEncoded: false)); trouble = nil } catch { address = nil; trouble = error.localizedDescription }
        #if DEBUG
        if let p = ProcessInfo.processInfo.environment["MPG_SHOTS_PAGE"] { try? address?.write(toFile: p, atomically: true, encoding: .utf8) }
        #endif
        return true
    }

    /// By the time it was taken, so that they lie in their order.
    nonisolated static func name(_ at: Date, after had: [String]) -> String {
        let f = DateFormatter()
        (f.locale, f.dateFormat) = (Locale(identifier: "en_US_POSIX"), "yyyyMMdd-HHmmss")
        let base = f.string(from: at)
        var name = base + ".jpg", n = 2
        while had.contains(name) { name = "\(base)-\(n).jpg"; n += 1 }
        return name
    }

    private nonisolated static func write(_ i: CGImage, _ to: URL) -> Bool {
        guard let d = CGImageDestinationCreateWithURL(to as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(d, i, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        return CGImageDestinationFinalize(d)
    }
}

/// The picture that was taken, and the code that leads to it.
struct ShotPanel: View {
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session
    private let shots = Shots.shared
    var body: some View {
        HStack(alignment: .center, spacing: 34) {
            if let i = shots.latest {
                Image(uiImage: i).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: 430, maxHeight: 284)
                    .clipShape(.rect(cornerRadius: Measure.radius, style: .continuous)).id(shots.all.count).transition(.opacity)
                    .frame(width: 430)
            }
            if let a = shots.address { PhoneCode(address: a, size: 232, showsAddress: false) } else { PanelNote(text: shots.trouble ?? "", isError: true) }
        }
        .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 16)
        .accessibilityElement(children: .combine).accessibilityIdentifier("player.shot")
        PanelRow(title: L("tv.shot.goOn")) { remote.closePanels(); session.engine.play() }.accessibilityIdentifier("player.shot.goOn")
    }
}
