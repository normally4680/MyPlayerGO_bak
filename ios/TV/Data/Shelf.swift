import CryptoKit
import SwiftUI
import TVServices

/// Keeps what the home screen shows above the apps as the home page is, and opens
/// what is chosen there.
@MainActor
final class Shelf {
    static let shared = Shelf()
    static let most = 8
    private let store = ShelfStore()
    private var session: PlayerSession?
    private var waiting: URL?
    private var following: Task<Void, Never>?
    private(set) var written: ShelfFile?

    // MARK: Out

    func follow(_ session: PlayerSession) {
        self.session = session
        if let u = waiting { waiting = nil; open(u) }
        guard following == nil else { return }
        written = store.read()
        following = Task { [weak self] in
            while !Task.isCancelled {
                let changed = AsyncStream<Void> { c in
                    withObservationTracking { _ = Self.suggested(); _ = Language.shared.code } onChange: { c.yield(); c.finish() }
                }
                await self?.write()
                for await _ in changed { break }
                // Playing writes the history every few seconds.
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// Before the app goes: what was just played is first there at once.
    func leave() async { if following != nil { await write() } }

    private func write() async {
        let model = AppModel.shared, all = Self.suggested()
        // Nothing yet isn't nothing: a server may still be asked.
        if all.isEmpty, model.mediaServers.contains(where: { MediaServers.shared.home($0.id).value == nil }) { return }
        var items: [ShelfFile.Item] = [], pictures: [String: Data] = [:]
        let there = store.names
        for h in all.prefix(Self.most) {
            guard var item = Self.item(h) else { continue }
            // The lettering is in it too.
            let name = Self.name([h.image, h.logo, h.title, "lettering"].joined(separator: "|"))
            if !there.contains(name) {
                guard let i = await ImageStore.shared.load(h.image, pixels: 2560)?.image else { continue }
                let lettering = h.logo.isEmpty ? nil : await ImageStore.shared.load(h.logo, pixels: 1080)?.image
                guard let d = Self.poster(h, i, lettering) else { continue }
                pictures[name] = d
            }
            item.picture = name
            await more(&item, h)
            items.append(item)
        }
        let new = ShelfFile(heading: L("search.suggestions"), items: items)
        guard new != written, !Task.isCancelled else { return }
        guard store.write(new, pictures: pictures) else { return }
        written = new
        TVTopShelfContentProvider.topShelfContentDidChange()
    }

    private var details: [String: API.ItemDetail] = [:]

    /// Who is in it, and what its file is proud of: a media server tells that one by one.
    private func more(_ item: inout ShelfFile.Item, _ h: HeroItem) async {
        switch h.tile {
        case .server(let i):
            if details[h.id] == nil { details[h.id] = try? await Backend.shared.mediaServerDetail(i.serverId, itemID: i.id) }
            guard let d = details[h.id] else { return }
            func names(_ type: String) -> [String] { d.people.filter { $0.type == type }.map(\.name) }
            Self.tell(&item, cast: names("Actor"), directors: names("Director"), marks: d.sources.first.map { Feature.of($0.streams, name: $0.name + " " + $0.path) } ?? [])
        case .work(let w):
            let m = MetaStore.shared.known(w.sample)
            Self.tell(&item, cast: m?.cast.map(\.name) ?? [], directors: m?.directors ?? [], marks: w.sample.features)
        }
    }

    static func tell(_ item: inout ShelfFile.Item, cast: [String], directors: [String], marks: [Feature]) {
        for (name, all) in [("tv.detail.starring", cast), ("ms.factDirector", directors)] where !all.isEmpty { item.facts.append(.init(name: L(name), values: Array(all.prefix(3)))) }
        var o: TVTopShelfCarouselItem.MediaOptions = []
        for f in marks {
            switch f.kind {
            case .resolution where f.label == "4K" || f.label == "8K": o.insert(.videoResolution4K)
            case .resolution where f.label != "SD": o.insert(.videoResolutionHD)
            case .dolbyVision: o.insert(.videoColorSpaceDolbyVision)
            case .hdr10, .hdr10plus, .hlg: o.insert(.videoColorSpaceHDR)
            case .atmos: o.insert(.audioDolbyAtmos)
            default: break
            }
        }
        item.marks = o.rawValue
    }

    private static func url(_ what: String, _ link: [URLQueryItem]) -> URL { var c = URLComponents(); (c.scheme, c.host, c.queryItems) = ("myplayergo", what, link); return c.url! }

    /// What the home page suggests.
    private static func suggested() -> [HeroItem] {
        let model = AppModel.shared
        return HeroItem.items(model, shelves: HomeContent.shelves(model).filter { !HomeLayout.shared.hidden.contains($0.id) })
    }

    /// Nil for one that isn't for everybody's eyes: the home screen is seen by who walks by.
    static func item(_ h: HeroItem) -> ShelfFile.Item? {
        guard !h.image.isEmpty, !Veil.covers(h.image) else { return nil }
        let link: [URLQueryItem], genres: [String], seconds: Double, year: Int
        switch h.tile {
        case .server(let i): (link, genres, seconds, year) = ([.init(name: "server", value: i.serverId), .init(name: "item", value: i.id)], i.genres, i.type == "Series" ? 0 : Double(i.runtimeSec), i.year)
        case .work(let w):
            let m = MetaStore.shared.known(w.sample)
            (link, genres, seconds, year) = ([.init(name: "server", value: w.sample.serverId), .init(name: "file", value: w.sample.path)], m?.genres ?? [], Double((m?.runtimeMin ?? 0) * 60), m?.year ?? 0)
        }
        return .init(id: h.id, title: h.title, picture: "", page: url("page", link),
                     summary: h.overview, genre: genres.prefix(2).joined(separator: " · "), length: seconds, year: year,
                     facts: h.rating > 0 ? [.init(name: L("ms.sorts.rating"), values: [String(format: "%.1f", h.rating)])] : [])
    }

    /// The whole picture with the film's lettering on it, which the home screen has no place
    /// for. It stands at the upper left, for the apps lie over the lower half until one goes
    /// in; then the home screen writes the story and the facts there itself.
    /// The keychain takes it only up to a size: a picture full of detail is pressed harder.
    static func poster(_ h: HeroItem, _ i: UIImage, _ logo: UIImage?) -> Data? {
        let r = ImageRenderer(content: ShelfPoster(item: h, picture: i, logo: logo.map { Lettering.shared.light($0) ?? $0 }))
        (r.scale, r.isOpaque) = (4.0 / 3, true)
        guard let all = r.uiImage else { return nil }
        for q in [0.82, 0.7, 0.55, 0.4] { if let d = all.jpegData(compressionQuality: q), d.count < 900_000 || q == 0.4 { return d } }
        return nil
    }

    /// The backend's port is another each time it starts.
    static func name(_ address: String) -> String {
        let own = address.hasPrefix("http://127.0.0.1:") ? String(address.dropFirst(17).drop { $0 != "/" }) : address
        return SHA256.hash(data: Data(own.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() + ".jpg"
    }

    // MARK: In

    /// `myplayergo://page?server=…&item=…` or `…&file=…`.
    func open(_ url: URL) {
        guard session != nil else { waiting = url; return }
        guard url.scheme == "myplayergo", url.host() == "page" else { return }
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ n: String) -> String { q.first { $0.name == n }?.value ?? "" }
        let server = value("server"), router = Router.shared
        if !value("item").isEmpty {
            Task {
                do {
                    let i = try await Backend.shared.msItem(server, id: value("item"))
                    router.go(.home, .place(.item(i)))
                } catch { Toast.error(error.localizedDescription) }
            }
            return
        }
        // Only a file that is in the library or was played: a link from elsewhere leads nowhere.
        let path = value("file"), model = AppModel.shared
        func file() -> API.MediaItem? {
            LibraryStore.shared.items.first { $0.path == path && $0.serverId == server } ?? model.history.first { $0.path == path && $0.serverId == server }.map(API.MediaItem.init(history:))
        }
        Task {
            // The link may have started the app: its library is read first.
            for _ in 0..<60 where file() == nil { try? await Task.sleep(for: .milliseconds(250)) }
            guard let f = file() else { return }
            router.go(.home, .place(.file(LibraryStore.shared.work(of: f)?.routeItem ?? f)))
        }
    }
}

/// One of the pictures above the home screen's apps.
private struct ShelfPoster: View {
    let item: HeroItem
    let picture: UIImage
    let logo: UIImage?
    var body: some View {
        ZStack(alignment: .topLeading) {
            Image(uiImage: picture).resizable().aspectRatio(contentMode: .fill).frame(width: 1920, height: 1080).clipped()
            // Under the lettering, over bright pictures too.
            RadialGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .black.opacity(0.34), location: 0.45), .init(color: .clear, location: 1)], center: .init(x: 0.12, y: 0.1), startRadius: 0, endRadius: 820)
            Group {
                if let logo {
                    let s = TitleLogo.fit(logo.size, 620, 190)
                    Image(uiImage: logo).resizable().interpolation(.high).frame(width: s.width, height: s.height)
                } else { Text(verbatim: item.title).font(.system(size: 66, weight: .bold)).lineLimit(2).frame(maxWidth: 900, alignment: .leading) }
            }
            .foregroundStyle(.white).shadow(color: .black.opacity(0.35), radius: 8)
            .padding(.leading, 90).padding(.top, 76)
        }
        .frame(width: 1920, height: 1080).background(.black).environment(\.colorScheme, .dark)
    }
}
