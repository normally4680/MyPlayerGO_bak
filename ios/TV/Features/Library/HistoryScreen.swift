import SwiftUI

/// What was played, by day.
struct HistoryScreen: View {
    @Environment(AppModel.self) private var model
    @State private var asksClear = false

    var body: some View {
        ZStack {
            AmbientBackground()
            if model.history.isEmpty { Notice(.history, L("history.emptyTitle")).transition(.opacity) } else { days.transition(.opacity) }
        }
        .opened()
        .motion(.fade, value: model.history.isEmpty)
        .alert(L("history.clearAsk"), isPresented: $asksClear) {
            Button(L("history.clearHistory"), role: .destructive) { Task { do { try await model.saveHistory([]) } catch { Toast.error(error.localizedDescription) } } }
            Button(L("common.cancel"), role: .cancel) {}
        }
    }

    private var days: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Measure.rows) {
                HStack {
                    Text(verbatim: L("nav.history")).font(.tvPage).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button(L("history.clearHistory")) { asksClear = true }.font(.tvCard).accessibilityIdentifier("history.clear")
                }
                .padding(.horizontal, Measure.side).focusSection()
                ForEach(HistoryDays.of(model.history), id: \.label) { d in
                    VStack(alignment: .leading, spacing: 24) {
                        Text(verbatim: d.label).font(.tvRow).foregroundStyle(.white).padding(.horizontal, Measure.side)
                        TVGrid(shape: .thumb) { ForEach(d.entries, id: \.self) { HistoryCard(entry: $0) } }
                    }
                    .focusSection()
                }
            }
            .padding(.top, 20).padding(.bottom, Measure.bottom)
        }
        .scrollClipDisabled().scrollIndicators(.hidden)
        .ignoresSafeArea(edges: [.horizontal, .bottom])
    }
}

struct HistoryCard: View {
    let entry: API.HistoryEntry
    @Environment(AppModel.self) private var model
    @Environment(PlayerSession.self) private var session
    @Environment(Router.self) private var router
    var body: some View {
        let h = HistoryLook(entry)
        TVCard(title: h.title, subtitle: [h.episode, h.rest].filter { !$0.isEmpty }.joined(separator: "  "),
               art: TVArtwork(image: h.image, shape: .thumb, icon: h.raw.isAudio ? .music : .film, progress: h.isDone ? 0 : h.progress, watched: h.isDone, logo: h.logo, others: h.others, more: entry.showPictures),
               words: h.raw.isAudio ? .below : .inside, action: { h.raw.isAudio ? h.play(session) : h.open(router) }) {
            Button { h.play(session) } label: { Label(L(h.isDone ? "common.play" : "detail.resume"), icon: .play) }
            if !h.raw.isAudio { Button { h.open(router) } label: { Label(L("home.openPage"), icon: .info) } }
            Button(role: .destructive) {
                Task { do { try await model.saveHistory(model.history.filter { $0 != entry }) } catch { Toast.error(error.localizedDescription) } }
            } label: { Label(L("history.removeFromHistory"), icon: .trash) }
        }
        .filmFrame(h.raw, progress: h.progress, seconds: entry.durationSec, isWanted: h.wantsFrame)
    }
}
