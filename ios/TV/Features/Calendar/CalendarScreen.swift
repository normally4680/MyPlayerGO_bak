import SwiftUI

/// 日历 on the television: the days in a line, and below it what airs on the
/// one that has the focus or had it last.
struct CalendarScreen: View {
    @State private var day = CalendarWeek.weekday(.now)
    @State private var days = CalendarWeek.days()
    @State private var now = Date.now
    @AppStorage("calendar.mine") private var wantsMine = false
    @FocusState private var focus: Int?
    @Environment(\.isFirstPage) private var isFirst
    @Environment(AppModel.self) private var model
    private let week = CalendarStore.shared, preferences = Preferences.shared

    private var hidden: [String] { model.settings.calendarHide }
    private var isMine: Bool { wantsMine && week.isSignedIn }

    var body: some View {
        let shown = week.shown(mine: isMine), byTime = preferences.calendarByTime
        let list = shown.filter { $0.weekday == day }, today = days.first { $0.id == day }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Measure.rows) {
                VStack(alignment: .leading, spacing: 30) {
                    HStack {
                        // The sidebar's sign says it already.
                        if !isFirst { PageTitle(L("nav.calendar")) }
                        Spacer()
                        Menu {
                            if week.isSignedIn {
                                Picker(L("nav.calendar"), selection: $wantsMine) { Text(L("calendar.all")).tag(false); Text(L("calendar.watching")).tag(true) }.pickerStyle(.inline).labelsHidden()
                            }
                            // What one watches shows wherever it is from.
                            if !isMine {
                                Section(L("calendar.range")) {
                                    ForEach(CalendarWeek.regions, id: \.self) { r in
                                        Toggle(L("calendar.region." + r), isOn: Binding { !hidden.contains(r) } set: { _ in model.settings.calendarHide = CalendarWeek.toggled(r, in: hidden) })
                                            .disabled(CalendarWeek.isLast(r, in: hidden))
                                    }
                                }
                            }
                            Section(L("calendar.layout")) {
                                Picker(L("calendar.layout"), selection: Binding { byTime } set: { preferences.calendarByTime = $0 }) { Text(L("calendar.inParts")).tag(false); Text(L("calendar.byTime")).tag(true) }.pickerStyle(.inline).labelsHidden()
                            }
                        } label: { HStack(spacing: 12) { Icon(.filter, size: 30); Text(L(isMine ? "calendar.watching" : "calendar.range")) }.font(.tvCard) }
                        .padding(.trailing, Measure.side).accessibilityIdentifier("calendar.filter")
                    }
                    .focusSection()
                    strip(shown)
                }
                if week.items.isEmpty, !week.error.isEmpty, !week.isLoading {
                    Notice(.calendar, L("calendar.failed"), week.error, action: L("common.retry")) { Task { await week.refresh() } }.frame(minHeight: 600)
                } else if week.at == 0, week.items.isEmpty {
                    ProgressView().controlSize(.large).frame(maxWidth: .infinity, minHeight: 600)
                } else {
                    if list.isEmpty { Notice(.calendar, L(isMine ? "calendar.emptyMine" : "calendar.empty")).frame(minHeight: 500) }
                    // Not lazy: before tvOS 27 the way down doesn't find a part that isn't there yet.
                    VStack(alignment: .leading, spacing: Measure.rows) {
                        ForEach(CalendarWeek.parts(list, isToday: today?.isToday == true, byTime: byTime, now: now)) { p in
                            VStack(alignment: .leading, spacing: 26) {
                                if !byTime { Text(verbatim: p.id == "day" ? today?.long ?? "" : L("calendar." + p.id)).font(.tvRow).foregroundStyle(.white).padding(.horizontal, Measure.side).accessibilityAddTraits(.isHeader) }
                                TVGrid(shape: .poster) { ForEach(p.items) { AiringCard(item: $0) } }
                            }
                            .focusSection()
                            .id("\(day) \(p.id)").transition(.opacity)
                        }
                    }
                }
            }
            .padding(.bottom, Measure.bottom)
            .motion(.fade, value: day)
            .motion(.fade, value: isMine)
            .motion(.fade, value: byTime)
            .motion(.layout, value: hidden)
            .motion(.fade, value: week.items.isEmpty)
        }
        .pageScroll()
        .opened()
        .defaultFocus($focus, day, priority: .userInitiated)
        // The day follows the focus once it rests.
        .task(id: focus) {
            guard let f = focus, f != day else { return }
            try? await Task.sleep(for: .milliseconds(220))
            if !Task.isCancelled { withMotion(.fade) { day = f } }
        }
        .whenOpen { await week.load() }
        .whenOpen {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                // Only when something moves: a page drawn anew while its menu is open can leave
                // an old tick in it.
                let list = week.shown(mine: isMine).filter { $0.weekday == day }, isToday = days.first { $0.id == day }?.isToday == true
                func parts(_ at: Date) -> [[String]] { CalendarWeek.parts(list, isToday: isToday, byTime: preferences.calendarByTime, now: at).map { [$0.id] + $0.items.map { "\($0.id)" } } }
                let new = CalendarWeek.days()
                if new != days || parts(now) != parts(.now) { withMotion(.layout) { now = .now; days = new } }
            }
        }
    }

    private func strip(_ items: [API.CalendarItem]) -> some View {
        HStack(spacing: 24) {
            ForEach(days) { d in
                let on = d.id == day
                Button { withMotion(.fade) { day = d.id } } label: {
                    VStack(spacing: 4) {
                        Text(verbatim: d.short).font(.tvDetail).opacity(0.7)
                        Text(verbatim: d.number).font(.system(size: 40, weight: .semibold, design: .rounded)).monospacedDigit()
                        Capsule().frame(width: 34, height: 5).opacity(on ? 1 : 0)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonBorderShape(.roundedRectangle(radius: 26)).focused($focus, equals: d.id).startsHere(d.isToday)
                .accessibilityLabel(d.long + " " + d.number).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("day.\(d.id)")
            }
        }
        .padding(.horizontal, Measure.side)
        .focusSection()
        // From the cards back to the day they are of.
        .defaultFocus($focus, day, priority: .userInitiated)
    }
}

/// A show on its day: its time on the cover, which episode, how much of it was seen.
struct AiringCard: View {
    let item: API.CalendarItem
    @Environment(Router.self) private var router
    var body: some View {
        TVCard(title: item.title, subtitle: [item.clock, item.part].filter { !$0.isEmpty }.joined(separator: "  "), art: TVArtwork(image: item.coverUrl, icon: .calendar, progress: item.share),
               action: { router.push(.airing(item)) }) { EmptyView() }
            .overlay(alignment: .topLeading) {
                if item.have { Icon(.play, style: .solid, size: 20).foregroundStyle(.white).frame(width: 40, height: 40).background(.black.opacity(0.6), in: .circle).padding(12).allowsHitTesting(false).accessibilityHidden(true) }
            }
            .accessibilityIdentifier("airing.\(item.title)")
    }
}
