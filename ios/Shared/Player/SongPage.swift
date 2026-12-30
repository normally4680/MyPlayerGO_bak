import Observation
import PlayerEngine
import SwiftUI

/// The song that plays: its tags, its words, and the colour of its cover.
@Observable
final class SongPage {
    private(set) var info = API.MusicInfo()
    private(set) var tone: Color?
    let lyrics = SongWords()

    func cover(_ session: PlayerSession) -> String { info.coverUrl.isEmpty ? session.item?.posterUrl ?? "" : info.coverUrl }
    func title(_ session: PlayerSession) -> String { info.title.isEmpty ? session.title : info.title }

    /// Changes when there is something new to read.
    static func mark(_ session: PlayerSession) -> String { "\(session.request?.displayPath ?? "") \(session.engine.details != nil)" }

    func readInfo(_ session: PlayerSession) async {
        guard session.request != nil, var i = try? await Backend.shared.playerMusicInfo(), !Task.isCancelled else { return }
        // The backend reads no tags of a media server's song; the player has them.
        if let d = session.engine.details {
            if i.artist.isEmpty { i.artist = d.artist ?? "" }
            if i.album.isEmpty { i.album = d.album ?? "" }
        }
        withMotion(.fade) { info = i }
    }

    func followWords(_ session: PlayerSession, on: Bool) async {
        await lyrics.follow(session.request?.displayPath ?? "", ready: session.engine.details != nil, on: on)
    }

    func takeTone(_ cover: String) async {
        guard !cover.isEmpty, let c = await ImageStore.shared.tone(cover) else { withMotion(.fade) { tone = nil }; return }
        withAnimation(.smooth(duration: 0.6)) { tone = Self.page(c) }
    }

    /// The cover's colour, dark enough for white words.
    static func page(_ c: UIColor, brightest: CGFloat = 0.32) -> Color {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: nil)
        return Color(hue: h, saturation: min(s * 1.05, 0.62), brightness: min(max(b, 0.16), brightest))
    }
}
