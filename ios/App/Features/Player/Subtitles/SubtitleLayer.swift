import PlayerEngine
import SwiftUI
import UIKit

/// The subtitles over the picture, both of them. In Picture in Picture the
/// engine draws them itself.
struct SubtitleLayer: View {
    let ui: PlayerUI
    let metrics: PlayerMetrics
    @Environment(AppModel.self) private var model

    var body: some View {
        let e = ui.engine
        let video = e.details?.video?.displaySize ?? CGSize(width: 16, height: 9), fills = e.aspect == .fill, isTable = metrics.pose == .table
        let input = SubtitleInput(
            style: model.subtitleStyle, picture: PictureFrame.rect(of: video, in: metrics.film(video, fills: fills), fills: fills),
            coded: e.details?.video.map { CGSize(width: $0.width, height: $0.height) } ?? video,
            screen: isTable ? metrics.stage.size : metrics.size, bottomInset: metrics.isLandscape || isTable ? 0 : metrics.insets.bottom, page: metrics.pose == .book ? metrics.stage.width : nil,
            primary: e.selectedSubtitleTrack, secondary: e.selectedSecondarySubtitleTrack,
            header: e.subtitles.assHeader, secondHeader: e.secondarySubtitles.assHeader, fonts: e.attachedFonts.count,
            isHidden: e.pictureInPicture.isActive,
            ceiling: ui.showsControls && !ui.isAdjusting && metrics.pose == .flat ? ui.controlsTop : .infinity, sample: ui.isAdjusting ? L("pl.sample") : nil,
            light: model.subtitleStyle.light(overHDR: e.details?.video.map { $0.dynamicRange != .sdr } ?? false))
        Surface(ui: ui, input: input).allowsHitTesting(false).accessibilityHidden(true)
    }

    private struct Surface: UIViewRepresentable {
        let ui: PlayerUI
        let input: SubtitleInput
        func makeUIView(context: Context) -> SubtitleView { SubtitleView(engine: ui.engine) }
        func updateUIView(_ v: SubtitleView, context: Context) { v.take(input) }
        static func dismantleUIView(_ v: SubtitleView, coordinator: ()) { v.stop() }
    }
}
