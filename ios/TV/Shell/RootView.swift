import SwiftUI

/// The sidebar, the pages it leads to and the player. Always dark: the pages are
/// their pictures, and a television stands in a dark room.
struct RootView: View {
    @Environment(PlayerSession.self) private var session
    @Environment(AppModel.self) private var model
    @State private var router = Router.shared
    @State private var asksWho = WhoScreen.isWanted(.shared)
    @State private var song = SongPage()
    /// A film is open, or was a moment ago.
    @State private var isDark = false

    var body: some View {
        @Bindable var session = session
        @Bindable var guide = Guide.shared
        let language = Language.shared.code
        ZStack {
            if guide.showsApp { tabBar.disabled(guide.isFirst).accessibilityHidden(guide.isFirst) }
            if guide.isFirst { GuideView().buttonStyle(.glass).transition(.opacity).zIndex(1) }
        }
        // Into a film and out of it through the dark.
        .overlay { Color.black.opacity(isDark ? 1 : 0).ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true) }
        .onChange(of: session.isPresented) { _, on in if on { withAnimation(.easeInOut(duration: 0.28)) { isDark = true } } }
        .environment(router)
        .environment(song)
        .modifier(FollowsTheSong(song: song))
        .onPlayPauseCommand { if isMusicOn, session.problem == nil { session.engine.togglePlayPause() } }
        .onChange(of: isMusicOn) { _, on in if !on, router.tab == .playing { router.tab = .home } }
        .onChange(of: model.activeProfileId) { old, _ in if !old.isEmpty { router.forgetPages() } }
        .environment(\.locale, language.locale)
        .environment(\.accent, model.accent)
        .preferredColorScheme(.dark)
        #if DEBUG
        .task { await PlayerDebug.start(session) }
        .task { await DebugSetup.show() }
        #endif
        .fullScreenCover(isPresented: $session.isPresented, onDismiss: { withAnimation(.easeOut(duration: 0.55)) { isDark = false }; if session.isActive, session.kind != .audio { session.close() } }) {
            PlayerScreen(session: session).environment(model).buttonStyle(.glass).environment(song).environment(\.locale, language.locale)
        }
        .background { Color.clear.fullScreenCover(isPresented: $guide.isReopened) { GuideView().tvLook(model) } }
        .background { Color.clear.fullScreenCover(isPresented: $asksWho) { WhoScreen().environment(session).tvLook(model) } }
    }

    private var tabBar: some View {
        @Bindable var router = router
        let pins = model.shownPins
        return TabView(selection: $router.tab) {
            place(.search)
            place(.home)
            place(.library)
            place(.files)
            place(.calendar)
            place(.live)
            if !pins.isEmpty { TabSection(L("mine.pins")) { ForEach(pins) { place(.pin($0.id)) } } }
            place(.settings)
            if isMusicOn { place(.playing) }
        }
        // The system's own, as the TV app has it. It is open at the start and closes by
        // itself after some seconds, or with the first choice: a small sign at the
        // upper left stays, until 返回 or the left edge opens it again.
        .tabViewStyle(.sidebarAdaptable)
        .modifier(SidebarHead(rows: 8 + pins.count + (pins.isEmpty ? 0 : 1) + (isMusicOn ? 1 : 0)))
        .onChange(of: pins.map(\.id)) { _, ids in if case .pin(let id) = router.tab, !ids.contains(id) { router.tab = .home } }
    }

    private func place(_ t: TVTab) -> some TabContent<TVTab> {
        Tab(value: t) { TabStack(tab: t) } label: { Label(t.title, icon: t.icon) }
    }

    /// It goes on while one looks around, and has a tab of its own meanwhile.
    private var isMusicOn: Bool { session.kind == .audio && session.isActive }
}

/// Who watches and what time it is, over the sidebar, which reaches down to the
/// foot of the screen: as in the TV app. Before tvOS 27 the system has no place for it.
private struct SidebarHead: ViewModifier {
    let rows: Int
    func body(content: Content) -> some View {
        if #available(tvOS 27, *) {
            content.tabViewSidebarHeader { Head() }.tabViewSidebarFooter { Color.clear.frame(height: max(0, 912 - CGFloat(rows) * 76)).accessibilityHidden(true) }
        } else { content }
    }

    private struct Head: View {
        @Environment(AppModel.self) private var model
        var body: some View {
            HStack(spacing: 14) {
                if let p = model.profile { Avatar(profile: p, size: 58) }
                // One over the other: a name has the whole width.
                VStack(alignment: .leading, spacing: 1) {
                    if let p = model.profile { Text(verbatim: p.shownName).font(.system(size: 25, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7) }
                    TimelineView(.everyMinute) { t in Text(verbatim: t.date.formatted(date: .omitted, time: .shortened)).font(.system(size: 20, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.5)) }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white.opacity(0.88))
            .accessibilityElement(children: .combine)
        }
    }
}

extension EnvironmentValues {
    /// The page the sidebar itself leads to, not one opened from another.
    @Entry var isFirstPage = false
}

private struct TabStack: View {
    let tab: TVTab
    @Environment(Router.self) private var router
    var body: some View {
        NavigationStack(path: router.path(of: tab)) {
            PageFrame(tab: tab, page: nil) { Screens.tab(tab) }.environment(\.isFirstPage, true).toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Page.self) { p in PageFrame(tab: tab, page: p) { Screens.page(p) }.toolbar(.hidden, for: .navigationBar).environment(\.page, p) }
        }
        // The system's search field would stand under the sidebar's sign.
        .padding(.top, tab == .search ? 76 : 0)
        .background { if tab == .search { AmbientBackground() } }
        // Their words are made anew in another language. Not the sidebar's with them: a new one
        // opens by itself and takes the focus.
        .id(Language.shared.turns)
        // Of the pages only: the rows of the sidebar have the system's own look.
        .buttonStyle(.glass)
    }
}
