import SwiftUI

/// 日历: which anime airs when this week, and what of it is here.
struct CalendarScreen: View {
    @State private var day = CalendarWeek.weekday(.now)
    @State private var days = CalendarWeek.days()
    @AppStorage("calendar.mine") private var wantsMine = false
    @Environment(AppModel.self) private var model
    private let week = CalendarStore.shared, preferences = Preferences.shared

    private var isMine: Bool { wantsMine && week.isSignedIn }
    private var hidden: [String] { model.settings.calendarHide }

    var body: some View {
        let shown = week.shown(mine: isMine), byTime = preferences.calendarByTime
        let list = shown.filter { $0.weekday == day }, today = days.first { $0.id == day }
        ZStack {
            Color.canvas.ignoresSafeArea()
            if week.items.isEmpty, !week.error.isEmpty, !week.isLoading {
                EmptyState(.calendar, week.error, action: L("common.retry")) { Task { await week.refresh() } }.transition(.opacity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        if week.at == 0, week.items.isEmpty { GridSkeleton() } else {
                            DayPicks(items: CalendarWeek.picks(list))
                            if list.isEmpty { EmptyState(.calendar, L(isMine ? "calendar.emptyMine" : "calendar.empty")).padding(.top, 90) }
                            DayParts(items: list, day: today, byTime: byTime)
                        }
                    }
                    .padding(.top, 14).padding(.bottom, 28)
                    .id("\(day) \(isMine) \(byTime)").transition(.opacity)
                }
                .refreshable { await week.refresh() }
                .transition(.opacity)
            }
        }
        .motion(.fade, value: day)
        .motion(.fade, value: isMine)
        .motion(.fade, value: byTime)
        .motion(.layout, value: hidden)
        .motion(.fade, value: week.items.isEmpty)
        .safeAreaBar(edge: .top, spacing: 0) { DayStrip(days: days, items: shown, day: $day) }
        .navigationTitle(today?.month ?? L("nav.calendar"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    if week.isSignedIn { MenuChoice(L("nav.calendar"), $wantsMine, [(false, L("calendar.all")), (true, L("calendar.watching"))]) }
                    // What one watches shows wherever it is from.
                    if !isMine {
                        Section(L("calendar.range")) {
                            ForEach(CalendarWeek.regions, id: \.self) { r in
                                MenuOption(L("calendar.region." + r), isOn: !hidden.contains(r)) { model.settings.calendarHide = CalendarWeek.toggled(r, in: hidden) }
                                    .disabled(CalendarWeek.isLast(r, in: hidden)).menuActionDismissBehavior(.disabled)
                            }
                        }
                    }
                    MenuChoice(L("calendar.layout"), Binding { byTime } set: { preferences.calendarByTime = $0 }, [(false, L("calendar.inParts")), (true, L("calendar.byTime"))])
                    // The regions don't change the icon: another one would close the menu, which stays open for the next.
                } label: { Label(L("calendar.range"), icon: .filter, style: isMine ? .solid : .line) }
                .accessibilityIdentifier("calendar.filter")
            }
        }
        .task { await week.load() }
        // After midnight it is another day. Nothing else is drawn anew here: a
        // choice made in that moment would keep its old tick in the open menu.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                let old = days, new = CalendarWeek.days()
                guard new != old else { continue }
                withMotion(.layout) { days = new }
                if let was = old.first(where: \.isToday), was.id == day { day = CalendarWeek.weekday(.now) }
            }
        }
    }
}

/// A day's shows in their parts. What has aired moves over by itself.
private struct DayParts: View {
    let items: [API.CalendarItem]
    let day: CalendarWeek.Day?
    let byTime: Bool
    @State private var now = Date.now

    var body: some View {
        // The task needs something to hang on, also on a day without shows.
        VStack(alignment: .leading, spacing: 26) {
            ForEach(CalendarWeek.parts(items, isToday: day?.isToday == true, byTime: byTime, now: now)) { p in
                VStack(alignment: .leading, spacing: 12) {
                    if !byTime { SectionTitle(p.id == "day" ? day?.long ?? "" : L("calendar." + p.id)).padding(.horizontal, Space.margin(.compact)) }
                    PosterGrid(.poster, items: p.items) { AiringCard(item: $0) }
                }
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                withMotion(.layout) { now = .now }
            }
        }
    }
}

/// The seven days; how much airs shows as a line below the number.
private struct DayStrip: View {
    let days: [CalendarWeek.Day]
    let items: [API.CalendarItem]
    @Binding var day: Int
    @Namespace private var glide
    @Environment(\.accent) private var accent

    var body: some View {
        HStack(spacing: 4) {
            ForEach(days) { d in
                let on = d.id == day
                Button { withMotion(.glide) { day = d.id }; Haptics.select() } label: {
                    VStack(spacing: 3) {
                        Text(verbatim: d.short).font(.system(.caption2, weight: .medium)).foregroundStyle(on ? accent.onColor.opacity(0.8) : d.isToday ? .ink1 : .ink3).lineLimit(1).minimumScaleFactor(0.7)
                        Text(verbatim: d.number).font(.system(.headline, design: .rounded, weight: .semibold)).monospacedDigit().foregroundStyle(on ? accent.onColor : .ink1)
                        Circle().fill(on ? accent.onColor : .ink3).frame(width: 4, height: 4).opacity(items.contains { $0.weekday == d.id && $0.watching } ? 1 : 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background { if on { RoundedRectangle(cornerRadius: 17, style: .continuous).fill(accent.color).matchedGeometryEffect(id: "day", in: glide) } }
                    .contentShape(.rect)
                }
                .buttonStyle(PressStyle(scale: 0.95))
                .accessibilityLabel(d.long + " " + d.number).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("day.\(d.id)")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(maxWidth: 620).padding(.horizontal, 12).padding(.vertical, 6)
        .frame(maxWidth: .infinity)
    }
}

/// The day's most watched, one's own first, side by side in wide pictures.
private struct DayPicks: View {
    let items: [API.CalendarItem]
    @Environment(\.horizontalSizeClass) private var width
    var body: some View {
        if !items.isEmpty {
            let margin = Space.margin(width)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(items) { i in
                        DayPick(item: i).containerRelativeFrame(.horizontal) { w, _ in width == .regular ? min(520, w - 2 * margin) : w - 2 * margin }
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, margin, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden).scrollClipDisabled()
            .task(id: items.map(\.id)) { await CalendarStore.shared.wantArt(items.map(\.id)) }
        }
    }
}

private struct DayPick: View {
    let item: API.CalendarItem
    @Environment(Router.self) private var router
    var body: some View {
        let art = CalendarStore.shared.arts[item.id]
        let clip = RoundedRectangle(cornerRadius: 24, style: .continuous), wide = art?.backdropUrl ?? ""
        Button { router.push(.airing(item), zoom: "pick/\(item.id)") } label: {
            Color.clear.aspectRatio(16 / 10, contentMode: .fit)
                .overlay { RemoteImage(wide.isEmpty ? item.coverUrl : wide, icon: .calendar, adapts: wide.isEmpty) }
                .overlay { LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .init(x: 0.5, y: 0.35), endPoint: .bottom) }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 9) {
                        TitleLogo(title: item.title, logo: art?.logoUrl ?? "", height: 64, width: 210, leading: true, isSettled: art != nil)
                        HStack(spacing: 12) {
                            if item.score > 0 { HStack(spacing: 5) { ScoreMark(source: "Bangumi", height: 14); Text(verbatim: String(format: "%.1f", item.score)) } }
                            ForEach([item.clock, item.part].filter { !$0.isEmpty }, id: \.self) { Text(verbatim: $0) }
                        }
                        .font(.system(.footnote, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.88))
                    }
                    .padding(18)
                }
                .clipShape(clip).overlay { clip.strokeBorder(.hairline, lineWidth: 0.5) }
                .zoomSource("pick/\(item.id)")
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore).accessibilityLabel(item.title).accessibilityAddTraits(.isButton)
    }
}

/// A show on its day: its time on the cover, which episode, how much of it was seen.
struct AiringCard: View {
    let item: API.CalendarItem
    @Environment(Router.self) private var router
    var body: some View {
        let zoom = "airing/\(item.id)"
        MediaCard(.poster, item.title, subtitle: item.part, artwork: Artwork(image: item.coverUrl, icon: .calendar, progress: item.share), zoom: zoom) { router.push(.airing(item), zoom: zoom) } menu: { EmptyView() }
            .overlay(alignment: .topLeading) {
                HStack(spacing: 5) {
                    if item.have { Icon(.play, style: .solid, size: 11) }
                    if !item.clock.isEmpty { Text(verbatim: item.clock).font(.system(size: 12, weight: .semibold)).monospacedDigit() }
                }
                .foregroundStyle(.white).padding(.horizontal, 7).frame(height: 21).background(.black.opacity(0.55), in: .capsule)
                .padding(6).opacity(item.have || !item.clock.isEmpty ? 1 : 0).allowsHitTesting(false)
            }
            .accessibilityIdentifier("airing.\(item.title)")
    }
}
