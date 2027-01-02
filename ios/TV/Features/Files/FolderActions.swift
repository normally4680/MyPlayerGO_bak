import SwiftUI

/// What can be done in a folder and with what lies in it.
struct FolderActions {
    let browser: BrowserModel
    let server: String
    let model: AppModel
    let router: Router
    let session: PlayerSession
    /// The viewer is about to go from this picture, then it is gone: the focus goes there.
    var left: (API.Entry, Bool) -> Void = { _, _ in }

    var isRoot: Bool { browser.isRoot }
    private var steps: [String] { browser.path.split(separator: "/").map(String.init) }
    var title: String { isRoot ? model.server(server)?.displayName ?? "" : steps.last ?? "" }
    /// The folders above this one, the server first.
    var above: [API.Crumb] { browser.above(root: model.server(server)?.displayName ?? "") }
    /// Straight to one of them.
    func climb(_ c: API.Crumb) { router.climb(to: c.path == "/" ? .server(server) : .folder(server: server, path: c.path)) }

    // MARK: Opening

    /// A folder and a film have a page; music plays, pictures are looked at.
    func open(_ e: API.Entry, _ images: [API.Entry]) {
        if let p = Picture(e) {
            PictureViewer.open(images.compactMap(Picture.init), at: p, clips: clips(images)) { p, isGone in if let e = images.first(where: { $0.media?.path == p.path }) { left(e, isGone) } }
            return
        }
        guard let m = e.media else { router.push(.folder(server: server, path: e.path)); return }
        guard !m.isAudio, Screens.has(.picked(m)) else { play(m); return }
        PlayerSession.folder = browser.queue
        router.push(.picked(m))
    }

    /// The films of Live Photos: IMG_1.MOV beside IMG_1.HEIC, and not large.
    private func clips(_ images: [API.Entry]) -> [String: URL] {
        func stem(_ s: String) -> String { (s as NSString).deletingPathExtension.lowercased() }
        let films = Dictionary(browser.files.filter { $0.name.lowercased().hasSuffix(".mov") && $0.size < 20_000_000 }.map { (stem($0.name), $0) }) { a, _ in a }
        guard !films.isEmpty else { return [:] }
        return Dictionary(images.compactMap { i in
            guard ["heic", "heif", "jpg", "jpeg"].contains((i.name as NSString).pathExtension.lowercased()), let p = Picture(i), let u = films[stem(i.name)]?.media.flatMap({ URL(string: $0.streamUrl) }) else { return nil }
            return (p.id, u)
        }) { a, _ in a }
    }

    func play(_ m: API.MediaItem, fromStart: Bool = false) { session.play(file: m, in: browser.queue, fromStart: fromStart) }

    // MARK: Changing

    func pin(_ name: String, _ path: String) -> API.SidebarPin {
        var p = API.SidebarPin()
        (p.name, p.path, p.kind, p.serverId) = (name, path, "server", server)
        return p
    }

    func scrape(_ path: String) {
        perform {
            let r = try await Backend.shared.metaScrapeFolder("server", id: server, path: path, force: false)
            Toast.show(L("sources.queued", ["count": r.queued]), icon: .sparkles)
        }
    }

    func perform(_ work: @escaping () async throws -> Void) { Task { do { try await work() } catch { Toast.error(error.localizedDescription) } } }
}

/// Of a folder: this one, or one in it.
struct FolderMenu: View {
    let actions: FolderActions
    let name: String, path: String
    var isRoot = false
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        if !isRoot {
            let on = model.isOnHome(actions.server, path), pin = actions.pin(name, path), isPinned = model.isPinned(pin)
            Button { model.setOnHome(actions.server, path, !on) } label: { Label(L(on ? "menus.removeFromHome" : "menus.addToHome"), icon: .home) }
            Button { actions.perform { try await model.togglePin(pin) } } label: { Label(L(isPinned ? "mine.unpin" : "mine.pin"), icon: isPinned ? .pinOff : .pin) }
            if model.settings.scrapeEnabled { Button { actions.scrape(path) } label: { Label(L("sources.scrapeFolder"), icon: .sparkles) } }
        }
        Button { router.push(.speedTest(.init(label: name, server: actions.server, path: path.isEmpty ? "/" : path))) } label: { Label(L("servers.speedTest"), icon: .gauge) }
        if isRoot, let s = model.server(actions.server) { Button { router.push(.editServer(s, isNew: false)) } label: { Label(L("browser.editConnection"), icon: .pencil) } }
        if path == actions.browser.path {
            @Bindable var own = Preferences.shared
            Toggle(isOn: $own.showsFormats) { Label(L("sources.showBadges"), icon: .hd) }
        }
        if path == actions.browser.path { Button { FolderCovers.shared.refresh(); Task { await actions.browser.load() } } label: { Label(L("home.pull.refresh"), icon: .rotateCw) } }
    }
}

/// Straight up, from anywhere in a long list: the nearest folder first.
struct BackToMenu: View {
    let actions: FolderActions
    var body: some View {
        let above = actions.above
        // One step up is what 返回 does.
        if above.count > 1 {
            Menu { ForEach(above.reversed(), id: \.path) { c in Button { actions.climb(c) } label: { Label(c.name, icon: c.path == "/" ? .server : .folder) } } } label: { Label(L("browser.backTo"), icon: .undo) }
        }
    }
}

/// Behind a long press on something in a folder.
struct EntryMenu: View {
    let entry: API.Entry
    let actions: FolderActions
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        if let m = entry.media, m.kind != "image" {
            let seen = model.isWatched(m), fav = model.isFavorite(m.id), goes = model.progress(of: m)
            Button { actions.play(m) } label: { Label(L(goes > 0.02 && goes < Continue.done ? "detail.resume" : "common.play"), icon: .play) }
            if !m.isAudio {
                Button { actions.play(m, fromStart: true) } label: { Label(L("sources.playFromStart"), icon: .rotateCcw) }
                if Screens.has(.picked(m)) { Button { PlayerSession.folder = actions.browser.queue; router.push(.picked(m)) } label: { Label(L("home.openPage"), icon: .info) } }
                Button { model.setWatched([m], !seen) } label: { Label(L(seen ? "sources.markUnwatched" : "sources.markWatched"), icon: seen ? .eyeOff : .eye) }
            }
            Button { model.toggleFavorite(m.id) } label: { Label(L(fav ? "detail.unfavorite" : "detail.favorite"), icon: fav ? .heartMinus : .heart) }
            if !m.isPointer {
                Button { router.push(.speedTest(.init(label: entry.name, server: actions.server, path: m.path, isFile: true))) } label: { Label(L("servers.speedTest"), icon: .gauge) }
            }
        } else if entry.media == nil {
            FolderMenu(actions: actions, name: entry.name, path: entry.path)
        }
        BackToMenu(actions: actions)
    }
}
