import Foundation
import Observation

struct SpeedTarget: Hashable { var label: String, server: String, path = "/", isFile = false }

/// How fast this device reads from a server or a folder of it: six seconds.
@Observable
final class SpeedTest {
    struct Sample: Identifiable, Hashable { var at: Double, speed: Double; var id: Double { at } }

    private(set) var now = API.SpeedTestProgress()
    private(set) var samples: [Sample] = []
    var isDone: Bool { now.phase == "done" || now.phase == "error" }

    static func text(_ v: Double) -> String { v >= 100 ? "\(Int(v.rounded()))" : String(format: "%.1f", v) }
    /// In Mbps, "—" before there is one.
    var rate: String { now.mbps > 0 ? "\(Int((now.mbps * 8.388608).rounded()))" : "—" }
    var peak: String { now.peakMbps > 0 ? Self.text(now.peakMbps) : "—" }
    var latency: String { now.latencyMs > 0 ? (now.latencyMs < 10 ? String(format: "%.1f", now.latencyMs) : "\(Int(now.latencyMs.rounded()))") : "—" }

    func run(_ target: SpeedTarget) async {
        withMotion(.quick) { now = API.SpeedTestProgress(); samples = [] }
        let events = Backend.shared.events(API.Events.speedTest), id: Int
        do { id = try await Backend.shared.speedTestStart(target.server, path: target.path, isFile: target.isFile) } catch { now.phase = "error"; now.error = error.localizedDescription; return }
        var last = (bytes: 0, ms: 0)
        for await p in events where p.id == id {
            withMotion(.quick) { now = p }
            if p.phase == "reading" || p.phase == "done", p.elapsedMs - last.ms >= 200 {
                // What came since the last look, not the mean so far.
                samples.append(.init(at: min(6, Double(p.elapsedMs) / 1000), speed: Double(p.bytes - last.bytes) / 1_048_576 / (Double(p.elapsedMs - last.ms) / 1000)))
                last = (p.bytes, p.elapsedMs)
            }
            if p.phase == "done" { Haptics.success(); return }
            if p.phase == "error" { Haptics.error(); return }
        }
    }

    func stop() { Task { try? await Backend.shared.speedTestCancel() } }
}
