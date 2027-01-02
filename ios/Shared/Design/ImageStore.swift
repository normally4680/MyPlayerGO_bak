import CryptoKit
import ImageIO
import Synchronization
import SwiftUI
import UIKit

/// Pictures by address: in memory, on disk, or fetched. Decoded off the main
/// thread at the size they are shown.
nonisolated final class ImageStore: Sendable {
    static let shared = ImageStore()

    final class Entry: Sendable {
        let image: UIImage
        /// The longer side it was decoded for; nothing larger exists when `full`.
        let pixels: Int
        let full: Bool
        init(image: UIImage, pixels: Int, full: Bool) { self.image = image; self.pixels = pixels; self.full = full }
    }

    private struct Flight { var task: Task<Entry?, Never>; var waiting: Int }

    private nonisolated(unsafe) let memory = NSCache<NSString, Entry>()
    private nonisolated(unsafe) let tones = NSCache<NSString, UIColor>()
    private let flights = Mutex<[String: Flight]>([:])
    /// Where the picture of an address was that has none itself.
    private let found = Mutex<[String: String]>([:])
    private let copies = Gate(4)
    private let session: URLSession
    /// Emptied and kept small with all that lies in it.
    let folder: URL
    private static let diskLimit = 400 << 20

    init() {
        memory.totalCostLimit = 160 << 20
        let c = URLSessionConfiguration.default
        c.urlCache = nil
        // Everything comes through the gateway, one host: a few pictures that a
        // server never sends mustn't stop the others.
        c.httpMaximumConnectionsPerHost = 24
        c.timeoutIntervalForRequest = 20
        session = URLSession(configuration: c)
        folder = URL.cachesDirectory.appending(path: "pictures", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Task.detached(priority: .background) { [folder] in Self.trim(folder) }
    }

    /// The gateway's port changes with every launch; the picture doesn't.
    private static func key(_ address: String) -> String {
        guard address.hasPrefix("http://127.0.0.1:"), let slash = address.dropFirst(17).firstIndex(of: "/") else { return address }
        return "gateway:" + address[slash...]
    }

    /// What is in memory now, at any size.
    func cached(_ address: String) -> Entry? { memory.object(forKey: Self.key(found.withLock { $0[address] } ?? address) as NSString) }

    /// The first of several places that has a picture; `more` is asked when
    /// none does. The place is remembered: the empty ones aren't asked again.
    func load(_ address: String, or others: [String], more: (@MainActor @Sendable () async -> [String])? = nil, pixels: Int) async -> Entry? {
        if let there = found.withLock({ $0[address] }), let e = await load(there, pixels: pixels) { return e }
        func first(of all: [String]) async -> Entry? {
            for a in all where !Task.isCancelled {
                guard let e = await load(a, pixels: pixels) else { continue }
                if a != address { found.withLock { $0[address] = a } }
                return e
            }
            return nil
        }
        if let e = await first(of: [address] + others) { return e }
        guard let more, !Task.isCancelled else { return nil }
        return await first(of: more())
    }

    /// The picture for a view whose longer side has `pixels`. Nil when there
    /// is none or the task was cancelled.
    func load(_ address: String, pixels: Int, priority: TaskPriority = .userInitiated) async -> Entry? {
        let key = Self.key(address)
        let size = max(120, (pixels + 119) / 120 * 120)
        if let e = memory.object(forKey: key as NSString), e.full || e.pixels >= size { return e }
        let id = "\(size) \(key)"
        let task = flights.withLock { f in
            if f[id] != nil { f[id]!.waiting += 1; return f[id]!.task }
            let t = Task.detached(priority: priority) { [self] in
                let e = await fetch(address, key: key, pixels: size)
                flights.withLock { _ = $0.removeValue(forKey: id) }
                return e
            }
            f[id] = Flight(task: t, waiting: 1)
            return t
        }
        return await withTaskCancellationHandler {
            let e = await task.value
            return Task.isCancelled ? nil : e
        } onCancel: {
            flights.withLock { f in
                guard var one = f[id] else { return }
                one.waiting -= 1
                if one.waiting <= 0 { one.task.cancel(); f[id] = nil } else { f[id] = one }
            }
        }
    }

    /// Loads pictures that will be needed soon. Cancel the task to stop.
    @discardableResult
    func prefetch(_ addresses: [String], pixels: Int) -> Task<Void, Never> {
        Task.detached(priority: .utility) { [self] in
            await withTaskGroup(of: Void.self) { g in
                var all = addresses.makeIterator()
                func next() { if let a = all.next() { g.addTask { _ = await self.load(a, pixels: pixels, priority: .utility) } } }
                for _ in 0..<4 { next() }
                while await g.next() != nil, !Task.isCancelled { next() }
            }
        }
    }

    /// The colour a detail page takes from its picture: the average, with the
    /// colourful parts counting more.
    func tone(_ address: String) async -> UIColor? {
        let key = Self.key(address) as NSString
        if let c = tones.object(forKey: key) { return c }
        guard let e = await load(address, pixels: 240) else { return nil }
        let c = await Task.detached { Self.average(e.image) }.value
        if let c { tones.setObject(c, forKey: key) }
        return c
    }

    func diskSize() -> Int { Self.files(folder).reduce(0) { $0 + $1.size } }

    func clear() {
        memory.removeAllObjects(); tones.removeAllObjects()
        for f in Self.files(folder) { try? FileManager.default.removeItem(at: f.url) }
    }

    // MARK: Fetching

    private func fetch(_ address: String, key: String, pixels: Int) async -> Entry? {
        guard let url = address.hasPrefix("/") ? URL(filePath: address) : URL(string: address) else { return nil }
        if url.isFileURL {
            guard let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return decode(s, key: key, pixels: pixels)
        }
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = folder.appending(path: name)
        if let d = try? Data(contentsOf: file, options: .mappedIfSafe), let s = CGImageSourceCreateWithData(d as CFData, nil),
           let e = decode(s, key: key, pixels: pixels) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            return e
        }
        guard !Task.isCancelled, let (data, answer) = await get(url),
              (answer as? HTTPURLResponse).map({ 200..<300 ~= $0.statusCode }) ?? true, !Task.isCancelled,
              let s = CGImageSourceCreateWithData(data as CFData, nil), let e = decode(s, key: key, pixels: pixels) else { return nil }
        try? data.write(to: file, options: .atomic)
        return e
    }

    private func get(_ url: URL) async -> (Data, URLResponse)? {
        guard url.path().hasPrefix("/thumb/image") else { return try? await session.data(from: url) }
        // The backend makes the small copy of a photograph meanwhile, and refuses
        // it for ten minutes when it is broken off: what has begun comes to its
        // end, only what still waits is given up.
        guard await copies.enter() else { return nil }
        return await Task.detached { [session, copies] in
            defer { copies.leave() }
            return try? await session.data(from: url)
        }.value
    }

    private func decode(_ source: CGImageSource, key: String, pixels: Int) -> Entry? {
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let own = max(info?[kCGImagePropertyPixelWidth] as? Int ?? 0, info?[kCGImagePropertyPixelHeight] as? Int ?? 0)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let e = Entry(image: UIImage(cgImage: image), pixels: pixels, full: own <= pixels)
        if let old = memory.object(forKey: key as NSString), old.full || old.pixels >= pixels { return old }
        memory.setObject(e, forKey: key as NSString, cost: image.bytesPerRow * image.height)
        return e
    }

    private static func average(_ image: UIImage) -> UIColor? {
        let n = 24
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let cg = image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .medium
        c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        var r = 0.0, g = 0.0, b = 0.0, w = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            let x = Double(px[i]), y = Double(px[i + 1]), z = Double(px[i + 2])
            let hi = max(x, y, z), k = 0.15 + (hi - min(x, y, z)) / max(hi, 1)
            r += x * k; g += y * k; b += z * k; w += k
        }
        return w == 0 ? nil : UIColor(red: r / w / 255, green: g / w / 255, blue: b / w / 255, alpha: 1)
    }

    // MARK: Disk

    private static func files(_ folder: URL) -> [(url: URL, size: Int, used: Date)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        return ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []).map {
            let v = try? $0.resourceValues(forKeys: Set(keys))
            return ($0, v?.fileSize ?? 0, v?.contentModificationDate ?? .distantPast)
        }
    }

    private static func trim(_ folder: URL) {
        var all = files(folder), total = all.reduce(0) { $0 + $1.size }
        guard total > diskLimit else { return }
        all.sort { $0.used < $1.used }
        for f in all where total > diskLimit * 3 / 4 {
            try? FileManager.default.removeItem(at: f.url); total -= f.size
        }
    }
}

/// Lets a few in at a time, the last to come first: that is what is on the screen.
private nonisolated final class Gate: Sendable {
    private struct Line { var free: Int; var waiting: [(id: UUID, go: CheckedContinuation<Bool, Never>)] = [] }
    private let line: Mutex<Line>
    init(_ n: Int) { line = Mutex(Line(free: n)) }

    /// False when the task was cancelled while it waited; then there is nothing to leave.
    func enter() async -> Bool {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                let now: Bool? = line.withLock { l in
                    if Task.isCancelled { return false }
                    if l.free > 0 { l.free -= 1; return true }
                    l.waiting.append((id, c))
                    return nil
                }
                if let now { c.resume(returning: now) }
            }
        } onCancel: {
            line.withLock { l in l.waiting.firstIndex { $0.id == id }.map { l.waiting.remove(at: $0).go } }?.resume(returning: false)
        }
    }

    func leave() {
        let next = line.withLock { l -> CheckedContinuation<Bool, Never>? in
            guard let n = l.waiting.popLast() else { l.free += 1; return nil }
            return n.go
        }
        next?.resume(returning: true)
    }
}

/// A picture from the backend, the net or a file, cropped to fill its frame.
/// Until it is there, one flat colour and an icon.
struct RemoteImage: View {
    let address: String
    var icon: IconName = .film
    var mode: ContentMode = .fill
    /// False leaves out the placeholder (a title logo, a backdrop).
    var placeholder = true
    /// Which part stays when it is cropped: the top of a portrait.
    var alignment = Alignment.center
    /// One of quite another shape than its place isn't cut in two: it stands
    /// whole, on itself out of focus.
    var adapts = false
    /// Where else it may lie, and who knows of more places.
    var others: [String] = []
    var more: (@MainActor @Sendable () async -> [String])?

    @State private var shown: (address: String, image: UIImage)?
    @State private var pixels = 0
    @Environment(\.displayScale) private var scale
    @Environment(\.liftsVeil) private var liftsVeil

    init(_ address: String?, icon: IconName = .film, mode: ContentMode = .fill, placeholder: Bool = true, alignment: Alignment = .center, adapts: Bool = false, others: [String] = [], more: (@MainActor @Sendable () async -> [String])? = nil) {
        self.adapts = adapts; self.others = others; self.more = more
        self.address = address ?? ""; self.icon = icon; self.mode = mode; self.placeholder = placeholder; self.alignment = alignment
    }

    private struct Request: Hashable { var address: String; var pixels: Int }

    /// Also what another view loaded earlier: then it is there at once.
    private var image: UIImage? {
        if let shown, shown.address == address { return shown.image }
        return address.isEmpty ? nil : ImageStore.shared.cached(address)?.image
    }

    @State private var ratio: CGFloat = 0
    private func differs(_ i: UIImage) -> Bool {
        guard ratio > 0, i.size.height > 0 else { return false }
        let k = i.size.width / i.size.height / ratio
        return k > 1.5 || k < 1 / 1.5
    }

    var body: some View {
        let image = image.map { liftsVeil ? $0 : Veil.over($0, address) }
        ZStack {
            // Without a placeholder nothing else would have a size to load the picture for.
            if !placeholder { Color.clear }
            if placeholder && (image == nil || mode == .fit) { Placeholder(icon: icon).opacity(image == nil ? 1 : 0) }
            if let image {
                Color.clear.overlay(alignment: alignment) {
                    if adapts, differs(image) {
                        ZStack {
                            Image(uiImage: Haze.shared.of(image) ?? image).resizable().aspectRatio(contentMode: .fill).overlay(.black.opacity(0.12))
                            Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
                        }
                    } else { Image(uiImage: image).resizable().aspectRatio(contentMode: mode) }
                }
                .transition(.opacity)
            }
        }
        .clipped()
        .onGeometryChange(for: Int.self) { [scale] g in Int((max(g.size.width, g.size.height) * scale).rounded(.up)) } action: { pixels = $0 }
        .onGeometryChange(for: CGFloat.self) { adapts && $0.size.height > 0 ? ($0.size.width / $0.size.height * 100).rounded() / 100 : 0 } action: { ratio = $0 }
        .task(id: Request(address: address, pixels: pixels)) {
            guard !address.isEmpty, pixels > 0 else { return }
            let had = self.image != nil
            guard let e = await ImageStore.shared.load(address, or: others, more: more, pixels: pixels), !Task.isCancelled else { return }
            if had { shown = (address, e.image) } else { withMotion(.fade) { shown = (address, e.image) } }
        }
        .accessibilityHidden(true)
    }
}

/// Where there is no picture: a flat colour and an icon.
struct Placeholder: View {
    var icon: IconName = .film
    #if os(tvOS)
    /// The light behind the page comes through.
    private static let ground = Color.white.opacity(0.08), mark = Color.white.opacity(0.3)
    #else
    private static let ground = Color.sunken, mark = Color.ink4
    #endif
    var body: some View {
        Rectangle().fill(Self.ground).overlay {
            GeometryReader { g in
                let side = min(56, max(16, min(g.size.width, g.size.height) * 0.3))
                Image(icon.asset())
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: side / 1.24))
                    .foregroundStyle(Self.mark)
                    .position(x: g.size.width / 2, y: g.size.height / 2)
            }
        }
    }
}
