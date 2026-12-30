import PlayerEngine
import SwiftUI

/// What the file is, as the desktop's 媒体信息 lays it out.
struct MediaInformationSheet: View {
    let ui: PlayerUI
    @State private var rates: API.FileRates?
    @Environment(PlayerSession.self) private var session

    var body: some View {
        SheetPage(L("player.cards.info")) {
            List {
                if let d = ui.engine.details {
                    ForEach(PlaybackFacts.media(d, rates: rates, path: session.item?.path)) { g in
                        Section(g.title) { ForEach(Array(g.lines.enumerated()), id: \.offset) { SettingsValue($0.element.label, $0.element.value) } }
                    }
                } else { EmptyState(.info, L("player.info.waitingData")).listRowBackground(Color.clear) }
            }
            .kitForm()
        }
        .task { rates = try? await Backend.shared.playerFileRates() }
    }
}
