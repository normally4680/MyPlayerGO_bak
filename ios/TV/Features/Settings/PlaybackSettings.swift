import PlayerEngine
import SwiftUI

struct PlaybackSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    /// The desktop's; -1: to the next keyframe. The iPhone has every second up to 60: one in between is shown too.
    static let jumps = [1, 2, 3, 5, 10, 15, 20, 30, 45, 60, -1]

    var body: some View {
        @Bindable var model = model
        @Bindable var own = Preferences.shared
        SettingsFrame(SettingsPage.playback.title, .icon(.playPause)) {
            SetSection(L("settings.playback.groupSeek")) {
                jump("settings.playback.seekBackLabel", $model.settings.seekBackSec)
                jump("settings.playback.seekForwardLabel", $model.settings.seekForwardSec)
            }
            SetSection(L("settings.sections.playback")) {
                SetToggle(L("settings.playback.autoNextLabel"), isOn: $model.settings.autoNext).accessibilityIdentifier("playback.autoNext")
                SetChoice(L("settings.playback.endActionLabel"), Binding { model.settings.endAction == "loop" ? "loop" : "close" } set: { model.settings.endAction = $0 },
                          [("close", L("tv.endClose")), ("loop", L("settings.playback.endLoop"))]).accessibilityIdentifier("playback.end")
                SetChoice(L("settings.playback.musicEndLabel"), Binding { model.settings.musicEnd == "stop" ? "stop" : "next" } set: { model.settings.musicEnd = $0 },
                          [("next", L("settings.playback.musicEndNext")), ("stop", L("settings.playback.musicEndStop"))])
                SetToggle(L("settings.playback.lyricsLabel"), isOn: Binding { !model.settings.lyricsOff } set: { model.settings.lyricsOff = !$0 })
                SetToggle(L("settings.playback.lyricsOnlineLabel"), isOn: Binding { !model.settings.lyricsOnlineOff } set: { model.settings.lyricsOnlineOff = !$0 })
                SetToggle(L("settings.playback.rememberProgressLabel"), isOn: $model.settings.rememberProgress)
            }
            SetSection(L("prefs.group.controls")) {
                SetChoice(L("prefs.hideControls"), Binding { ["5", "10", "never"].contains(model.settings.fullscreenHideChrome) ? model.settings.fullscreenHideChrome : "3" } set: { model.settings.fullscreenHideChrome = $0 },
                          ["3", "5", "10"].map { ($0, L("settings.playback.seekSeconds", ["n": $0])) } + [("never", L("settings.playback.hideChromeNever"))])
                SetToggle(L("prefs.netSpeed"), isOn: $model.settings.showNetSpeed)
                SetChoice(L("tv.timeAtTheRight"), $own.showsTotalTime, [(false, L("tv.timeLeft")), (true, L("pl.totalTime"))]).accessibilityIdentifier("playback.time")
            }
            SetSection(L("skip.settings.group")) {
                SetToggle(L("skip.settings.autoIntro"), isOn: $model.settings.skipAutoIntro)
                SetToggle(L("skip.settings.autoOutro"), isOn: $model.settings.skipAutoOutro)
                SetToggle(L("skip.settings.next"), isOn: $model.settings.skipNext)
            }
            SetSection(L("settings.playback.groupLang")) {
                SetLink(L("settings.playback.prefAudioLabel"), TrackLanguages.summary(model.settings.audioLangs)) { router.push(.setting(.audioLanguages)) }.accessibilityIdentifier("playback.audio")
                SetLink(L("settings.playback.prefSubLabel"), TrackLanguages.summary(model.settings.subLangs)) { router.push(.setting(.subtitleLanguages)) }.accessibilityIdentifier("playback.subtitles")
            }
            SetSection("Dolby Vision Profile 7") {
                SetChoice(L("prefs.fel"), $own.felHandling, FELHandling.available.map { ($0, L("prefs.fel.\($0.rawValue)")) })
            }
        }
    }

    private func jump(_ key: String, _ seconds: Binding<Int>) -> some View {
        SetStep(L(key), Binding { seconds.wrappedValue < 0 ? -1 : max(1, seconds.wrappedValue) } set: { seconds.wrappedValue = $0 }, Self.jumps) { $0 < 0 ? L("settings.playback.seekKeyframe") : L("settings.playback.seekSeconds", ["n": $0]) }.accessibilityIdentifier(key)
    }
}

/// Preferred languages in their order.
struct LanguageOrder: View {
    let title: String
    let icon: IconName
    let path: WritableKeyPath<API.SoftwareSettings, [String]>
    let allowsOriginal: Bool
    @Environment(AppModel.self) private var model
    @FocusState private var focus: String?

    var body: some View {
        let chosen = model.settings[keyPath: path]
        let rest = TrackLanguages.all.filter { !chosen.contains($0) && (allowsOriginal || $0 != "orig") }
        SettingsFrame(title, .icon(icon)) {
            if !chosen.isEmpty {
                SetSection {
                    ForEach(Array(chosen.enumerated()), id: \.element) { i, l in
                        SetMoving(title: TrackLanguages.name(l), value: "\(i + 1)", index: i, count: chosen.count) { model.settings[keyPath: path].shift(i, by: $0) } extra: {
                            Button(role: .destructive) { withMotion(.layout) { model.settings[keyPath: path].removeAll { $0 == l } }; stay(chosen, i) } label: { Label(L("common.remove"), icon: .trash) }
                        }
                        .focused($focus, equals: l).accessibilityIdentifier("language.\(l)")
                    }
                }
            }
            SetSection(L(chosen.isEmpty ? "settings.playback.followFileDefault" : "settings.playback.addLang")) {
                ForEach(Array(rest.enumerated()), id: \.element) { i, l in
                    Button { withMotion(.layout) { model.settings[keyPath: path].append(l) }; stay(rest, i) } label: { HStack { RowText(TrackLanguages.name(l)); Icon(.plus, size: 30) } }.focused($focus, equals: l).accessibilityIdentifier("language.add.\(l)")
                }
            }
        }
    }

    /// The row goes to the other list: the focus stays in this one, at its place.
    private func stay(_ list: [String], _ i: Int) {
        guard list.count > 1 else { return }
        let next = list[i + 1 < list.count ? i + 1 : i - 1]
        Task { try? await Task.sleep(for: .milliseconds(60)); focus = next }
    }
}
