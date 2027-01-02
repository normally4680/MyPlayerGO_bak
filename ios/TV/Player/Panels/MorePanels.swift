import PlayerEngine
import SwiftUI

struct MorePanel: View {
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session

    private var hasFullLayer: Bool {
        guard let d = session.engine.details?.video?.dolbyVision, d.profile == 7 else { return false }
        return d.enhancementLayer != .mel
    }

    var body: some View {
        let e = session.engine
        if session.kind == .video, e.canSeek, e.timeline.position > 20 { PanelRow(title: L("detail.fromStart")) { remote.goToStart() }.accessibilityIdentifier("player.more.start") }
        PanelRow(title: L("player.cards.aspect"), value: L(e.aspect == .fill ? "pl.fill" : "pl.fit")) { withMotion(.layout) { e.aspect = e.aspect == .fill ? .fit : .fill } }.accessibilityIdentifier("player.more.aspect")
        if hasFullLayer { PanelLink(title: "Dolby Vision Profile 7", value: L("pl.fel.\(e.felHandling.rawValue)"), to: .fel) }
        if e.discTitles.count > 1 { PanelLink(title: L("pl.discTitle"), value: e.discTitles.first { $0.id == e.selectedDiscTitle }?.listTitle ?? "", to: .discTitles).accessibilityIdentifier("player.more.disc") }
        if e.hasPicture { PanelRow(title: L("player.screenshot"), value: Shots.shared.isBusy ? L("player.loading") : "") { remote.takeShot() }.accessibilityIdentifier("player.more.shot") }
        PanelLine()
        PanelLink(title: L("pl.sleep"), value: SleepPanel.value(session.sleepTimer), to: .sleep).accessibilityIdentifier("player.more.sleep")
        PanelRow(title: L("tv.timeAtTheRight"), value: L(Preferences.shared.showsTotalTime ? "pl.totalTime" : "tv.timeLeft")) { withMotion(.quick) { Preferences.shared.showsTotalTime.toggle() } }.accessibilityIdentifier("player.more.time")
        PanelToggle(title: L("player.stats.title"), isOn: remote.showsStatistics) { remote.showsStatistics = $0 }.accessibilityIdentifier("player.more.statistics")
        PanelLink(title: L("player.cards.info"), to: .information).accessibilityIdentifier("player.more.information")
    }
}

struct SleepPanel: View {
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session

    static func value(_ t: SleepTimer) -> String {
        if let at = t.endsAt { return PlayerText.clock(at) }
        return L(t.choice == .end ? "pl.sleepEnd" : "common.off")
    }

    var body: some View {
        let t = session.sleepTimer
        SleepChoices(timer: t) { remote.closePanel() }
    }
}

/// Also on the page of the music.
struct SleepChoices: View {
    let timer: SleepTimer
    let done: () -> Void
    var body: some View {
        PanelChoice(title: L("common.off"), isOn: timer.choice == nil) { timer.set(nil); done() }
        ForEach(SleepTimer.minutes, id: \.self) { n in
            PanelChoice(title: L("pl.minutes", ["n": n]), isOn: timer.choice == .minutes(n)) { timer.set(.minutes(n)); done() }.accessibilityIdentifier("player.sleep.\(n)")
        }
        PanelChoice(title: L("pl.sleepEnd"), isOn: timer.choice == .end) { timer.set(.end); done() }
    }
}

struct FelPanel: View {
    @Environment(PlayerSession.self) private var session
    @State private var refused: String?
    var body: some View {
        let e = session.engine
        ForEach(FELHandling.available, id: \.self) { h in
            PanelChoice(title: L("pl.fel.\(h.rawValue)"), details: h == .dualLayer ? [L("pl.fel.noAtmos")] : [], isOn: e.felHandling == h) {
                refused = nil
                Task { do { try await e.setFELHandling(h) } catch is CancellationError {} catch { refused = L("common.operationFailed") } }
            }
        }
        if let refused { PanelNote(text: refused, isError: true) }
    }
}

/// What the file is, as the desktop's 媒体信息 lays it out. Its groups take the
/// focus one after the other: so it scrolls.
struct InformationPanel: View {
    @Environment(PlayerSession.self) private var session
    @State private var rates: API.FileRates?
    var body: some View {
        if let d = session.engine.details {
            ForEach(PlaybackFacts.media(d, rates: rates, path: session.kind == .live ? nil : session.item?.path)) { InformationGroup(group: $0) }
                .task { rates = try? await Backend.shared.playerFileRates() }
        } else { PanelNote(text: L("player.info.waitingData"), isBusy: true) }
    }
}

private struct InformationGroup: View {
    let group: PlaybackFacts.Group
    @FocusState private var isFocused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: group.title).font(.system(size: 25, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            ForEach(Array(group.lines.enumerated()), id: \.offset) { _, l in
                HStack(alignment: .firstTextBaseline, spacing: 30) {
                    Text(verbatim: l.label).foregroundStyle(.white.opacity(0.72)).fixedSize()
                    Spacer(minLength: 0)
                    Text(verbatim: l.value).monospacedDigit().multilineTextAlignment(.trailing).foregroundStyle(.white)
                }
                .font(.system(size: 26, weight: .medium))
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(isFocused ? .regular : .identity, in: .rect(cornerRadius: 24, style: .continuous))
        .motion(.quick, value: isFocused)
        .focusable().focused($isFocused)
        .accessibilityElement(children: .combine)
    }
}
