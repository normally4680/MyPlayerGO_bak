import PlayerEngine
import SwiftUI

struct AudioPanel: View {
    @Environment(PlayerSession.self) private var session
    @FocusState private var focus: Int?
    /// Each change costs the picture a short pause: only the last of quick ones counts.
    @State private var delay: Double?
    @State private var waiting: Task<Void, Never>?

    var body: some View {
        let e = session.engine
        ForEach(e.audioTracks) { t in
            PanelChoice(title: PlayerText.name(t), details: PlayerText.details(t), isOn: t.id == e.selectedAudioTrack) { e.selectAudioTrack(t.id); session.rememberTracks() }
                .focused($focus, equals: t.id).accessibilityIdentifier("player.audio.\(t.id)")
        }
        .onAppear { focus = e.selectedAudioTrack }
        if session.kind != .live {
            PanelLine()
            PanelStepper(title: L("player.delay.label"), value: delay ?? e.audioDelay, range: -2...2, step: 0.05, text: { L("player.delay.seconds", ["sec": PlayerText.signed($0)]) }) { new in
                delay = new
                waiting?.cancel()
                waiting = Task {
                    try? await Task.sleep(for: .milliseconds(600))
                    guard !Task.isCancelled else { return }
                    e.audioDelay = new
                    session.rememberTracks()
                }
            }
            .accessibilityIdentifier("player.audio.delay")
        }
    }
}

struct SpeedPanel: View {
    @Environment(PlayerSession.self) private var session
    @FocusState private var focus: Double?
    private static let presets = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 3]

    var body: some View {
        let e = session.engine, r = e.rate
        ForEach(Self.presets.filter { e.rateRange.contains($0) }, id: \.self) { p in
            PanelChoice(title: PlayerText.speed(p), isOn: abs(p - r) < 0.001) { set(p) }
                .focused($focus, equals: p).accessibilityIdentifier("player.speed.\(String(format: "%g", p))")
        }
        .onAppear { focus = Self.presets.min { abs($0 - r) < abs($1 - r) } }
        PanelLine()
        PanelStepper(title: L("common.custom"), value: r, range: e.rateRange, step: 0.05, home: 1, text: { PlayerText.speed($0) }) { set($0) }.accessibilityIdentifier("player.speed.fine")
    }

    private func set(_ r: Double) {
        let e = session.engine, new = min(max((r * 20).rounded() / 20, e.rateRange.lowerBound), e.rateRange.upperBound)
        withMotion(.quick) { e.rate = new }
        PlayerSession.rememberedRate = new
    }
}
