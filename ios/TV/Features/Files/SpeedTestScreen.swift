import Charts
import SwiftUI

/// How fast this Apple TV reads from a server, a folder or a file.
struct SpeedTestScreen: View {
    let target: SpeedTarget
    @State private var test = SpeedTest()
    @State private var run = 0

    var body: some View {
        let now = test.now
        VStack(alignment: .leading, spacing: 44) {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: L("servers.speedTest")).font(.tvPage).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
                Text(verbatim: [target.label, now.file].filter { !$0.isEmpty }.joined(separator: "    ")).font(.tvFacts).foregroundStyle(.white.opacity(0.6)).lineLimit(1).truncationMode(.middle)
            }
            HStack(alignment: .top, spacing: 90) {
                VStack(alignment: .leading, spacing: 40) {
                    HStack(alignment: .lastTextBaseline, spacing: 18) {
                        Text(verbatim: SpeedTest.text(now.mbps)).font(.system(size: 150, weight: .semibold, design: .rounded)).rolling(now.mbps).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6).accessibilityIdentifier("speed.value")
                        Text(verbatim: "MB/s").font(.tvRow).foregroundStyle(.white.opacity(0.6))
                    }
                    .frame(height: 170)
                    fact(L("speed.rate"), test.rate, "Mbps"); fact(L("speed.peak"), test.peak, "MB/s"); fact(L("tools.latency"), test.latency, "ms")
                }
                .frame(width: 560, alignment: .leading)
                VStack(alignment: .leading, spacing: 24) {
                    chart
                    // Its place is there from the start.
                    Text(verbatim: now.phase == "error" ? (now.error.isEmpty ? L("tools.phases.error") : now.error.withoutTrace) : " ").font(.tvFacts).foregroundStyle(.bad).lineLimit(2, reservesSpace: true).accessibilityIdentifier("speed.error")
                }
            }
            Button { if test.isDone { run += 1 } } label: {
                HStack(spacing: 18) { if test.isDone { Icon(.rotateCw, size: 34) } else { ProgressView().frame(width: 34, height: 34) }; Text(verbatim: L("tools.retest")) }.padding(.horizontal, 12)
            }
            .accessibilityIdentifier("speed.again")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Measure.side).padding(.top, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .ignoresSafeArea(edges: .horizontal)
        .opened()
        .task(id: run) { await test.run(target) }
        .onDisappear { test.stop() }
    }

    private func fact(_ title: String, _ value: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: title).foregroundStyle(.white.opacity(0.6)).frame(width: 200, alignment: .leading)
            Text(verbatim: value).font(.tvRow).foregroundStyle(.white).monospacedDigit().contentTransition(.numericText()).motion(.quick, value: value)
            Text(verbatim: unit).foregroundStyle(.white.opacity(0.6))
        }
        .font(.tvFacts).accessibilityElement(children: .combine)
    }

    private var chart: some View {
        let top = max(1, (test.samples.map(\.speed).max() ?? 0) * 1.15)
        return Chart(test.samples) { s in
            AreaMark(x: .value("s", s.at), y: .value("MB/s", s.speed)).foregroundStyle(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0)], startPoint: .top, endPoint: .bottom)).interpolationMethod(.monotone)
            LineMark(x: .value("s", s.at), y: .value("MB/s", s.speed)).foregroundStyle(.white).lineStyle(.init(lineWidth: 5, lineCap: .round, lineJoin: .round)).interpolationMethod(.monotone)
        }
        .chartXScale(domain: 0...6).chartYScale(domain: 0...top)
        .chartXAxis { AxisMarks(values: [0, 2, 4, 6]) { v in AxisValueLabel(anchor: v.as(Int.self) == 6 ? .topTrailing : v.as(Int.self) == 0 ? .topLeading : .top) { if let n = v.as(Int.self) { Text(verbatim: "\(n) s").font(.tvDetail).foregroundStyle(.white.opacity(0.55)) } } } }
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { v in AxisGridLine().foregroundStyle(.white.opacity(0.12)); AxisValueLabel { if let n = v.as(Double.self) { Text(verbatim: n == n.rounded() ? "\(Int(n))" : String(format: "%.1f", n)).font(.tvDetail).foregroundStyle(.white.opacity(0.55)) } } } }
        .frame(height: 400)
        .animation(.linear(duration: 0.25), value: test.samples)
        .accessibilityLabel(L("tools.readSpeed"))
    }
}
