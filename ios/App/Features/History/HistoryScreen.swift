import SwiftUI

/// What was played, by day.
struct HistoryScreen: View {
    @Environment(AppModel.self) private var model
    @State private var asksClear = false

    var body: some View {
        Group {
            if model.history.isEmpty { EmptyState(.history, L("history.emptyTitle")) } else { list }
        }
        .navigationTitle(L("nav.history")).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !model.history.isEmpty {
                ToolbarItem(placement: .primaryAction) { Button { asksClear = true } label: { Label(L("history.clearHistory"), icon: .trash) }.accessibilityIdentifier("history.clear") }
            }
        }
        .confirmationDialog(L("history.clearAsk"), isPresented: $asksClear, titleVisibility: .visible) {
            Button(L("history.clearHistory"), role: .destructive) { save([]) }
        }
    }

    private var list: some View {
        List {
            ForEach(HistoryDays.of(model.history), id: \.label) { d in
                Section(d.label) {
                    ForEach(d.entries, id: \.self) { h in
                        HistoryRow(entry: h) { remove(h) }
                            .swipeActions { Button(role: .destructive) { remove(h) } label: { Label(L("common.remove"), icon: .trash) }.tint(.red) }
                    }
                }
            }
        }
        .kitForm()
        .refreshable { await model.refresh() }
        .accessibilityIdentifier("history")
    }

    private func remove(_ h: API.HistoryEntry) { save(model.history.filter { $0 != h }) }
    private func save(_ l: [API.HistoryEntry]) {
        Task { do { try await model.saveHistory(l) } catch { Toast.error(error.localizedDescription) } }
    }
}

extension HistoryLook {
    var info: MediaInfoTarget {
        guard isServed else { return .file(raw) }
        var i = raw.serverItem
        (i.id, i.serverId, i.name) = (entry.remoteId, entry.serverId, title)
        return .item(i)
    }
}

struct HistoryMenu: View {
    let look: HistoryLook
    let remove: () -> Void
    @Environment(Router.self) private var router
    @Environment(PlayerSession.self) private var session
    var body: some View {
        Button { look.play(session) } label: { Label(L(look.isDone ? "common.play" : "detail.resume"), icon: .play) }
        if !look.raw.isAudio { Button { Task { await Tickets.shared.offer(TicketSource(look.entry)) } } label: { Label(L("ticket.make"), icon: .ticket) } }
        if !look.raw.isAudio {
            Button { look.open(router) } label: { Label(L("home.openPage"), icon: .info) }
            InfoButton(look.info)
        }
        Section { Button(role: .destructive, action: remove) { Label(L("history.removeFromHistory"), icon: .trash) } }
    }
}

private struct HistoryRow: View {
    let entry: API.HistoryEntry
    let remove: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(PlayerSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let h = HistoryLook(entry)
        Button { h.raw.isAudio ? h.play(session) : h.open(router) } label: {
            HStack(spacing: 14) {
                Artwork(image: h.image, shape: .thumb, icon: h.raw.isAudio ? .music : .film, progress: h.isDone ? 0 : h.progress, watched: h.isDone, radius: Radius.thumb, others: h.others, more: entry.showPictures).frame(width: type.isAccessibilitySize ? 84 : 112)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: h.title).font(.system(.subheadline, weight: .medium)).foregroundStyle(.ink1).lineLimit(2)
                    if !h.episode.isEmpty { Text(verbatim: h.episode).font(.footnote).foregroundStyle(.ink2).lineLimit(1) }
                    HStack(spacing: 10) {
                        Text(verbatim: h.rest)
                        if let s = model.server(entry.serverId) { Text(verbatim: s.displayName) }
                    }
                    .font(.caption).foregroundStyle(.ink3).lineLimit(1).monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .accessibilityElement(children: .combine)
        .overlay(alignment: .leading) {
            if !h.raw.isAudio {
                Button { h.play(session) } label: { PlayMark().frame(width: type.isAccessibilitySize ? 84 : 112, height: 62).contentShape(.rect) }
                    .buttonStyle(PressStyle(scale: 0.88)).accessibilityLabel(L("detail.playAria", ["title": h.title])).accessibilityIdentifier("history.play")
            }
        }
        .contextMenu { HistoryMenu(look: h, remove: remove) }
        .filmFrame(h.raw, progress: h.progress, seconds: entry.durationSec, isWanted: h.wantsFrame)
    }
}

/// Favourites of the files and of every media server, as a wall.
struct FavoritesScreen: View {
    @Environment(AppModel.self) private var model
    @State private var all = Favorites()

    var body: some View {
        let tiles = all.tiles(model), films = tiles.filter { !$0.isEpisode }, episodes = tiles.filter(\.isEpisode)
        Group {
            if tiles.isEmpty, all.hasLoaded, all.errors.isEmpty { EmptyState(.heart, L("favorites.emptyTitle")) } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 28) {
                        ForEach(all.errors, id: \.self) { ErrorLine($0).padding(.horizontal, Space.l) }
                        if tiles.isEmpty, !all.hasLoaded { GridSkeleton() }
                        if !films.isEmpty { PosterGrid(items: films) { TileCard(tile: $0, space: "favorites") } }
                        if !episodes.isEmpty { Shelf(L("common.episode"), .thumb, items: episodes) { TileCard(tile: $0, shape: .thumb, space: "favorites") } }
                    }
                    .padding(.vertical, Space.m)
                }
                .refreshable { await all.load(model) }
            }
        }
        .navigationTitle(L("nav.favorites")).navigationBarTitleDisplayMode(.inline)
        .task { await all.load(model) }
    }
}
