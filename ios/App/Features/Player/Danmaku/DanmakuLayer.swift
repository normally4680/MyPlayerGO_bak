import PlayerEngine
import SwiftUI

/// 弹幕 over the picture.
struct DanmakuLayer: View {
    let ui: PlayerUI
    let metrics: PlayerMetrics
    @Environment(PlayerSession.self) private var session
    @AppStorage("danmakuDensity") private var density = 100

    var body: some View {
        let s = session.danmaku
        let comments = ui.demoComments ?? session.comments
        let isOn = (s.on || ui.demoComments != nil) && !comments.isEmpty && !ui.engine.pictureInPicture.isActive
        let video = ui.engine.details?.video?.displaySize ?? CGSize(width: 16, height: 9)
        let fills = ui.engine.aspect == .fill, film = metrics.film(video, fills: fills)
        let picture = PictureFrame.rect(of: video, in: film, fills: fills).intersection(film)
        // Sideways over the whole width, upright over the picture.
        let area = metrics.isLandscape ? CGRect(x: 0, y: picture.minY, width: metrics.size.width, height: picture.height) : picture
        ZStack {
            if isOn {
                DanmakuStage(engine: ui.engine, comments: comments, revision: s.rev, style: s.style, density: density, offset: Double(s.offsetMs) / 1000)
                    .frame(width: area.width, height: area.height).position(x: area.midX, y: area.midY)
                    // Steps back while there are words and buttons to read.
                    .opacity(Double(s.style.opacity == 0 ? 80 : s.style.opacity) / 100 * (ui.showsControls && ui.card != .danmaku && metrics.pose != .table ? 0.22 : 1))
                    .motion(.fade, value: ui.showsControls)
                    .transition(.opacity)
            }
        }
        .motion(.fade, value: isOn)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
