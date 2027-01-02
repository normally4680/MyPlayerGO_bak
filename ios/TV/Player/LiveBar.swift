import PlayerEngine
import SwiftUI

/// The place of the line for a channel: 直播, what is on and how far it is, or
/// how the connection does; a line to go back in where the server keeps it.
struct LiveBar: View {
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session
    @State private var channel: API.ChannelView?
    @State private var turn = 0

    private var engine: any PlaybackEngine { session.engine }
    private var isBehind: Bool { engine.timeline.liveRange != nil && engine.timeline.secondsBehindLive > 12 }

    var body: some View {
        let state = session.liveState.state, isBad = state == "failed" || state == "reconnecting"
        VStack(alignment: .leading, spacing: 18) {
            if remote.canMove, let r = engine.timeline.liveRange { rewind(r) } else { programmeLine }
            HStack(spacing: 24) {
                HStack(spacing: 12) {
                    Circle().fill(isBad || isBehind ? .white.opacity(0.4) : Color(hex: "#F2484D")).frame(width: 14, height: 14)
                    Text(verbatim: L("iptv.player.live")).fontWeight(.bold)
                }
                if let n = channel?.number, n > 0 { Text(verbatim: "\(n)").monospacedDigit().foregroundStyle(.white.opacity(0.6)) }
                if !engine.wantsToPlay, !isBad { Icon(.pause, style: .solid, size: 28).transition(.opacity) }
                ZStack(alignment: .leading) {
                    switch state {
                    case "reconnecting":
                        HStack(spacing: 18) {
                            ProgressView().controlSize(.small).tint(.white)
                            Text(verbatim: L("iptv.player.reconnecting"))
                            if session.liveState.attempt > 1 { Text(verbatim: L("iptv.player.attempt", ["n": session.liveState.attempt, "max": session.liveState.max])).foregroundStyle(.white.opacity(0.6)) }
                        }
                        .transition(.opacity)
                    case "failed":
                        HStack(spacing: 24) {
                            Text(verbatim: L("iptv.player.signalLost"))
                            // A click does it.
                            Text(verbatim: L("iptv.player.retry")).fontWeight(.semibold).padding(.horizontal, 26).frame(height: 50).chosenGlass(.capsule)
                        }
                        .transition(.opacity).accessibilityIdentifier("player.live.retry")
                    default: words.transition(.opacity)
                    }
                }
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 29, weight: .medium)).frame(height: 50)
        }
        .foregroundStyle(.white)
        .frame(maxHeight: .infinity, alignment: .top)
        .motion(.fade, value: state)
        .task(id: "\(session.request?.channelId ?? "") \(turn)") {
            guard let id = session.request?.channelId, !id.isEmpty else { return }
            let c = try? await Backend.shared.iptvChannelInfo(id)
            withMotion(.fade) { channel = c }
            // Again when the programme ends.
            let end = Double(c?.now?.stop ?? 0) / 1000 - Date.now.timeIntervalSince1970
            try? await Task.sleep(for: .seconds(end > 0 ? min(end + 2, 1800) : 300))
            if !Task.isCancelled { turn += 1 }
        }
    }

    private static func clock(_ ms: Int) -> String { PlayerText.clock(Date(timeIntervalSince1970: Double(ms) / 1000)) }

    @ViewBuilder private var programmeLine: some View {
        if let p = channel?.now { OnAirLine(programme: p).frame(height: 8).clipShape(.capsule) } else { Color.clear.frame(height: 7).glassEffect(.regular.tint(.white.opacity(0.42)), in: .capsule) }
    }

    @ViewBuilder private var words: some View {
        if let p = channel?.now {
            HStack(spacing: 22) {
                Text(verbatim: p.title).fontWeight(.semibold)
                Text(verbatim: Self.clock(p.start) + "–" + Self.clock(p.stop)).monospacedDigit().foregroundStyle(.white.opacity(0.65)).fixedSize()
                Spacer(minLength: 30)
                if let n = channel?.next {
                    Text(verbatim: L("iptv.player.upNext")).foregroundStyle(.white.opacity(0.65)).fixedSize()
                    Text(verbatim: n.title)
                    Text(verbatim: Self.clock(n.start)).monospacedDigit().foregroundStyle(.white.opacity(0.65)).fixedSize()
                }
            }
        } else if channel != nil { Text(verbatim: L("iptv.noGuide")).foregroundStyle(.white.opacity(0.65)) }
    }

    /// Back as far as the channel is kept.
    private func rewind(_ r: ClosedRange<Double>) -> some View {
        let t = engine.timeline.position, all = max(1, r.upperBound - r.lowerBound), behind = r.upperBound - t
        return HStack(spacing: 22) {
            GeometryReader { g in
                Capsule().fill(.white).frame(width: g.size.width * min(1, max(0, (t - r.lowerBound) / all))).frame(maxWidth: .infinity, alignment: .leading).glassEffect(.regular.tint(.white.opacity(0.42)), in: .capsule)
            }
            .frame(height: 8)
            if isBehind { Text(verbatim: "−" + PlayerText.time(behind)).font(.tvFacts).monospacedDigit().foregroundStyle(.white.opacity(0.75)) }
        }
        .frame(height: 14)
    }
}
