import SwiftUI

extension API.Entry {
    var icon: IconName {
        guard let m = media else { return kind == "share" ? .server : kind == "disc" ? .disc : .folder }
        return m.kind == "image" ? .image : m.isAudio ? .music : m.hasBlurayMenu || name.lowercased().hasSuffix(".iso") ? .disc : .fileVideo
    }
}

extension AppModel {
    /// How far something was seen, nothing at its very start and end.
    func going(_ i: API.MediaItem) -> Double { let p = progress(of: i); return p > 0.02 && p < Continue.done ? p : 0 }
}

/// A folder, film, song or picture in one line.
struct EntryRow: View {
    let entry: API.Entry
    let place: BrowserModel.Place
    @Environment(AppModel.self) private var model
    @Environment(PlayerSession.self) private var session

    var body: some View {
        let image = image, item = entry.media
        HStack(spacing: 28) {
            ZStack {
                if image.isEmpty { RowIcon(entry.icon, size: 40).transition(.opacity) } else {
                    RemoteImage(image, icon: entry.icon).frame(width: isSquare ? 72 : 52, height: isSquare ? 72 : 78).clipShape(.rect(cornerRadius: 8, style: .continuous)).transition(.opacity)
                }
            }
            .frame(width: 72, height: 78)
            VStack(alignment: .leading, spacing: 4) {
                // The end of a file's name says as much as its beginning.
                Text(verbatim: entry.name).font(.tvBody).lineLimit(1).truncationMode(.middle)
                details(item)
            }
            Spacer(minLength: 12)
            if let item, item.kind != "image" {
                let p = model.going(item)
                if p > 0 {
                    // In the row's own colours: they turn round with the focus.
                    Capsule().fill(.quaternary).overlay(alignment: .leading) { Capsule().fill(.primary).frame(width: max(6, 120 * p)) }.frame(width: 120, height: 6)
                        .accessibilityElement().accessibilityValue(Text(verbatim: "\(Int(p * 100)) %"))
                }
                if model.isWatched(item) { RowIcon(.circleCheck, size: 32).foregroundStyle(.secondary).transition(.opacity).accessibilityElement().accessibilityLabel(L("kit.watched")) }
            } else if item == nil { RowIcon(.chevronRight, size: 26).foregroundStyle(.tertiary) }
        }
        .motion(.fade, value: image)
        .onAppear { if entry.kind == "folder" { FolderCovers.shared.want(place.cover, entry.path) } }
        .onDisappear { if entry.kind == "folder" { FolderCovers.shared.leave(place.cover, entry.path) } }
        // Only of what stays on the screen, and never beside a film that plays.
        .task {
            guard Preferences.shared.showsFormats, let item, item.kind != "image", !item.isAudio, FileDetails.shared.slot(for: item).details == nil else { return }
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { await FileDetails.shared.load([item], beside: session) }
        }
    }

    private var isSquare: Bool { entry.media.map { $0.kind == "image" || $0.isAudio } ?? false }
    private var image: String { entry.poster(place) }

    private func details(_ item: API.MediaItem?) -> some View {
        HStack(spacing: 22) {
            if let item {
                Text(verbatim: Bytes.text(entry.size)).foregroundStyle(.secondary)
                let length = FileDetails.shared.slot(for: item).details?.duration ?? Double(item.durationSec)
                if length > 0 { Text(verbatim: Clock.short(Int(length))).foregroundStyle(.secondary) }
                if Preferences.shared.showsFormats, item.kind != "image", !item.isAudio {
                    HStack(spacing: 8) { ForEach(item.features.prefix(3)) { Badge($0) } }.opacity(0.85)
                }
            } else {
                if entry.childCount > 0 { Text(verbatim: L("browser.itemsCount", ["count": entry.childCount])).foregroundStyle(.secondary) }
            }
            if !entry.date.isEmpty { Text(verbatim: entry.date).foregroundStyle(.secondary) }
        }
        .font(.tvDetail).monospacedDigit().lineLimit(1)
    }
}

extension API.Entry {
    /// Its picture: the match's or the one beside it, a folder's cover, a photograph itself.
    func poster(_ place: BrowserModel.Place) -> String {
        guard let m = media else {
            if !posterUrl.isEmpty { return posterUrl }
            let c = FolderCovers.shared.slot(place.cover, path).cover
            // Without a picture of its own that of the film in it, as it was matched.
            return [c?.posterUrl ?? "", c?.film.map { MetaStore.shared.dressed($0).posterUrl } ?? ""].first { !$0.isEmpty } ?? ""
        }
        if m.kind == "image" { return Picture(self)?.thumb ?? "" }
        return m.isAudio ? m.posterUrl : MetaStore.shared.dressed(m).posterUrl
    }
}

/// Beside the rows: the one with the focus, with its whole name and all that
/// is known of it.
struct EntryPanel: View {
    let entry: API.Entry?
    let place: BrowserModel.Place
    @Environment(AppModel.self) private var model
    @Environment(PlayerSession.self) private var session
    /// What lies in the folders that had the focus; nil in it: it couldn't be looked into.
    @State private var inside: [String: API.Listing?] = [:]
    /// What is shown. It stays until the next one is known and loaded: one goes over into the
    /// other, never through an icon.
    @State private var art: Art?

    private struct Art: Equatable { var address = "", within: [String] = [], icon: IconName }

    /// The film: the file itself, or the only one in the folder.
    private func film(of e: API.Entry) -> API.MediaItem? {
        guard let m = e.media else { return FolderCovers.shared.slot(place.cover, e.path).cover?.film }
        return m.kind == "image" || m.isAudio ? nil : m
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            if let e = entry {
                let meta = film(of: e).flatMap { MetaStore.shared.slot(for: $0).meta }
                picture(e, art ?? Art(icon: e.icon))
                    .task(id: known(e, meta)) {
                        guard let new = known(e, meta), new != art else { return }
                        for a in new.address.isEmpty ? new.within : [new.address] where ImageStore.shared.cached(a) == nil { _ = await ImageStore.shared.load(a, pixels: new.address.isEmpty ? 240 : 1080) }
                        if !Task.isCancelled { withMotion(.fade) { art = new } }
                    }
                VStack(alignment: .leading, spacing: 12) {
                    if let meta, !meta.title.isEmpty, !meta.isRemoved { film(e, meta) } else {
                        Text(verbatim: e.name).font(.tvFacts.weight(.semibold)).foregroundStyle(.white).lineLimit(5).fixedSize(horizontal: false, vertical: true)
                    }
                    if e.media == nil, meta == nil, let l = inside[e.id] ?? nil, l.entries.count + l.images.count > 0 {
                        Text(verbatim: L("browser.itemsCount", ["count": l.entries.count + l.images.count])).font(.tvDetail).monospacedDigit().foregroundStyle(.white.opacity(0.6)).transition(.opacity)
                    }
                    if let m = e.media, m.kind != "image", !m.isAudio {
                        let f = m.features
                        if !f.isEmpty { FlowLayout(spacing: 12) { ForEach(f.prefix(6)) { Badge($0, size: .large) } }.foregroundStyle(.white.opacity(0.85)).padding(.top, 4).transition(.opacity) }
                    }
                    if let o = meta?.overview, !o.isEmpty { Text(verbatim: o).font(.tvDetail).lineSpacing(4).foregroundStyle(.white.opacity(0.65)).lineLimit(6) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .task(id: entry?.id) {
            // Only where one stays: every look is a question to the server.
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let e = entry else { return }
            if let m = e.media { if m.kind != "image", !m.isAudio { await FileDetails.shared.load([m], beside: session) }; return }
            if let known = inside[e.id], known != nil { return }
            let l = session.needsTheServer ? nil : await BrowserModel.peek(place, e.path)
            guard !Task.isCancelled else { return }
            guard let l else { inside[e.id] = .some(nil); return }
            for f in l.entries.filter({ $0.kind == "folder" }).prefix(4) { FolderCovers.shared.want(place.cover, f.path) }
            withMotion(.fade) { inside[e.id] = l }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private func film(_ e: API.Entry, _ meta: API.MetaView) -> some View {
        Text(verbatim: meta.title).font(.tvRow).foregroundStyle(.white).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 20) {
            if meta.rating > 0 { HStack(spacing: 8) { Icon(.star, style: .solid, size: 24).foregroundStyle(Color(hex: "F5C518")); Text(verbatim: String(format: "%.1f", meta.rating)) } }
            if meta.kind == "tv", meta.episode > 0 { Text(verbatim: String(format: "S%02dE%02d", meta.season, meta.episode)) }
            if meta.year > 0 { Text(verbatim: String(meta.year)) }
            if meta.runtimeMin > 0 { Text(verbatim: Clock.runtime(meta.runtimeMin * 60)) }
        }
        .font(.tvDetail.weight(.medium)).monospacedDigit().foregroundStyle(.white.opacity(0.8)).lineLimit(1)
        Text(verbatim: e.name).font(.tvDetail).foregroundStyle(.white.opacity(0.5)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
    }

    /// Up to four pictures of what lies in a folder; episodes share theirs.
    private func within(_ l: API.Listing) -> [String] {
        Self.distinct((l.entries.prefix(24) + l.images.prefix(4)).lazy.map { $0.poster(place) }, most: 4)
    }

    static func distinct(_ all: some Sequence<String>, most: Int) -> [String] {
        var out: [String] = []
        for a in all where !a.isEmpty && !out.contains(a) {
            out.append(a)
            if out.count == most { break }
        }
        return out
    }

    /// Nil while a folder hasn't been looked into.
    private func known(_ e: API.Entry, _ meta: API.MetaView?) -> Art? {
        let own = [meta?.stillUrl ?? "", meta?.backdropUrl ?? "", e.media?.backdropUrl ?? "", e.media?.frame ?? "", e.poster(place)].first { !$0.isEmpty } ?? ""
        if !own.isEmpty || e.media != nil { return Art(address: own, icon: e.icon) }
        guard let looked = inside[e.id] else { return nil }
        return Art(within: looked.map(within) ?? [], icon: e.icon)
    }

    private func picture(_ e: API.Entry, _ a: Art) -> some View {
        Color.plate.aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                ZStack {
                    if !a.address.isEmpty { RemoteImage(a.address, icon: a.icon, adapts: true).id(a.address).transition(.opacity) } else if !a.within.isEmpty {
                        HStack(spacing: 14) { ForEach(a.within, id: \.self) { RemoteImage($0, icon: .film).frame(width: 114, height: 171).clipShape(.rect(cornerRadius: 10, style: .continuous)) } }.id(a.within).transition(.opacity)
                    } else {
                        Icon(a.icon, size: 96).foregroundStyle(.white.opacity(0.3)).id(a.icon).transition(.opacity)
                    }
                }
            }
            .clipShape(.rect(cornerRadius: Measure.radius, style: .continuous))
            .filmFrame(e.media)
    }
}

/// An icon in a row that turns dark under the focus: it changes its colour with the words, at
/// once. `Icon` takes a new colour for a new picture, goes out and comes in again: with every step.
struct RowIcon: View {
    let name: IconName, size: CGFloat
    init(_ name: IconName, size: CGFloat) { (self.name, self.size) = (name, size) }
    var body: some View { Image(name.asset()).font(.system(size: size / 1.24)).frame(width: size, height: size).accessibilityHidden(true) }
}

// MARK: - Cards of the wall

struct DirectoryCard<M: View>: View {
    let entry: API.Entry
    let place: BrowserModel.Place
    let open: () -> Void
    @ViewBuilder let menu: () -> M
    var body: some View {
        let known = API.MediaItem.split(entry.name)
        TVCard(title: known.title, subtitle: entry.year > 0 ? String(entry.year) : known.year > 0 ? String(known.year) : "", art: TVArtwork(image: entry.poster(place), icon: entry.icon), action: open, menu: menu)
            .onAppear { if entry.kind == "folder" { FolderCovers.shared.want(place.cover, entry.path) } }
            .onDisappear { FolderCovers.shared.leave(place.cover, entry.path) }
    }
}

struct FileCard<M: View>: View {
    let entry: API.Entry
    let item: API.MediaItem
    let open: () -> Void
    @ViewBuilder let menu: () -> M
    @Environment(AppModel.self) private var model
    var body: some View {
        let i = item.isAudio ? item : MetaStore.shared.dressed(item)
        TVCard(title: i.shownTitle, subtitle: !i.episodeLabel.isEmpty ? i.episodeLabel : i.year > 0 ? String(i.year) : Bytes.text(entry.size),
               art: TVArtwork(image: i.posterUrl, icon: entry.icon, progress: item.isAudio ? 0 : model.going(item), watched: !item.isAudio && model.isWatched(item)), action: open, menu: menu)
    }
}
