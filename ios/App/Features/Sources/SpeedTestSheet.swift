import Charts
import SwiftUI

/// How fast this phone reads from a server or a folder of it.
struct SpeedTestSheet: View {
    let target: SpeedTarget
    @State private var test = SpeedTest()
    @State private var run = 0
    @State private var picked: Double?
    @Environment(\.accent) private var accent

    private var now: API.SpeedTestProgress { test.now }
    private var samples: [SpeedTest.Sample] { test.samples }
    private var isDone: Bool { test.isDone }

    var body: some View {
        SheetPage(L("servers.speedTest")) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: target.label).font(.system(.headline)).foregroundStyle(.ink1).lineLimit(1)
                        Text(verbatim: now.file.isEmpty ? " " : now.file).font(.footnote).foregroundStyle(.ink3).lineLimit(1).truncationMode(.middle)
                    }
                    HStack(alignment: .lastTextBaseline, spacing: 8) {
                        Text(verbatim: now.mbps > 0 ? text(now.mbps) : "0").font(.system(size: 62, weight: .semibold, design: .rounded)).rolling(now.mbps).foregroundStyle(now.mbps > 0 ? .ink1 : .ink4).accessibilityIdentifier("speed.value")
                        Text(verbatim: "MB/s").font(.system(.title3, weight: .medium)).foregroundStyle(.ink3)
                        Spacer()
                        if !isDone { Spinner(size: 22).foregroundStyle(.ink3).blurFade() }
                    }
                    .accessibilityElement(children: .combine)
                    chart
                    if now.phase == "error" { ErrorLine(now.error.isEmpty ? L("tools.phases.error") : now.error.withoutTrace) }
                    HStack(spacing: 10) {
                        tile(L("speed.rate"), test.rate, "Mbps")
                        tile(L("speed.peak"), test.peak, "MB/s")
                        tile(L("tools.latency"), test.latency, "ms")
                    }
                    PrimaryButton(L("tools.retest"), icon: .rotateCw) { run += 1 }.frame(maxWidth: .infinity).disabled(!isDone).opacity(isDone ? 1 : 0.4).motion(.quick, value: isDone).accessibilityIdentifier("speed.again")
                }
                .padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize).background(.canvas)
        }
        .presentationDetents([.large])
        .task(id: run) { picked = nil; await test.run(target) }
        .onDisappear { test.stop() }
    }

    private func text(_ v: Double) -> String { SpeedTest.text(v) }

    /// One line of six seconds: how evenly it comes.
    private var chart: some View {
        let top = max(1, (samples.map(\.speed).max() ?? 0) * 1.15), at = picked.flatMap { p in samples.min { abs($0.at - p) < abs($1.at - p) } }
        return Chart {
            ForEach(samples) { s in
                AreaMark(x: .value("s", s.at), y: .value("MB/s", s.speed)).foregroundStyle(LinearGradient(colors: [accent.color.opacity(0.2), accent.color.opacity(0)], startPoint: .top, endPoint: .bottom)).interpolationMethod(.monotone)
                LineMark(x: .value("s", s.at), y: .value("MB/s", s.speed)).foregroundStyle(accent.color).lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round)).interpolationMethod(.monotone)
            }
            if let at {
                RuleMark(x: .value("s", at.at)).foregroundStyle(.hairlineStrong).lineStyle(.init(lineWidth: 1))
                PointMark(x: .value("s", at.at), y: .value("MB/s", at.speed)).symbolSize(70).foregroundStyle(accent.color)
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        Text(verbatim: text(at.speed) + " MB/s").font(.system(.caption, weight: .semibold)).monospacedDigit().foregroundStyle(.ink1).padding(.horizontal, 8).padding(.vertical, 4).background(.raised, in: .capsule)
                    }
            }
        }
        .chartXScale(domain: 0...6).chartYScale(domain: 0...top)
        .chartXSelection(value: $picked)
        .chartXAxis { AxisMarks(values: [0, 2, 4, 6]) { v in AxisValueLabel(anchor: v.as(Int.self) == 6 ? .topTrailing : v.as(Int.self) == 0 ? .topLeading : .top) { if let n = v.as(Int.self) { Text(verbatim: "\(n) s").foregroundStyle(.ink3) } } } }
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { v in AxisGridLine().foregroundStyle(.hairline); AxisValueLabel { if let n = v.as(Double.self) { Text(verbatim: n == n.rounded() ? "\(Int(n))" : String(format: "%.1f", n)).foregroundStyle(.ink3) } } } }
        .frame(height: 170)
        .animation(.linear(duration: 0.25), value: samples)
        .accessibilityLabel(L("tools.readSpeed"))
    }

    private func tile(_ title: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(.caption).foregroundStyle(.ink3)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: value).font(.system(.title3, weight: .semibold)).monospacedDigit().foregroundStyle(.ink1).contentTransition(.numericText()).motion(.quick, value: value)
                Text(verbatim: unit).font(.caption2).foregroundStyle(.ink3)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.raised, in: .rect(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
