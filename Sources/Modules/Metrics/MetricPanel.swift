import Accessibility
import SwiftUI

/// The large card on top of the System module: the selected metric's
/// current value, average and peak, and an area chart of the last two
/// minutes with a dashed average line. Volume adds a slider.
struct MetricPanel: View {
    let gauge: Gauge
    let history: [MetricSample]
    let now: MetricSample
    var audio: AudioSystemMonitor
    let chartHeight: CGFloat

    var body: some View {
        let series = gauge.series(history)
        HeroCard {
            HStack(spacing: 8) {
                StatusDot(color: gauge.color, size: 7)
                Text(gauge.title)
                    .font(Theme.headlineFont)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                Text(L10n.t(.sysLastMinutes))
                    .font(Theme.captionFont)
                    .foregroundStyle(Theme.textTertiary)
            }
            stats(of: series[0].values)
            MetricChart(gauge: gauge, series: series, top: gauge.chartTop(history: history, now: now), height: chartHeight)
            if gauge == .volume {
                volumeControl
            }
        }
    }

    private func stats(of values: [Double]) -> some View {
        let current = gauge.value(of: now)
        // A falling battery is the worry, so it shows the lowest point.
        let extreme = (gauge == .battery ? values.min() : values.max()) ?? current
        return HStack(alignment: .top, spacing: 0) {
            stat(.sysNow, current, large: true)
            stat(.sysAverage, values.average ?? current)
            stat(gauge == .battery ? .sysLowest : .sysPeak, extreme)
        }
    }

    private func stat(_ label: L10nKey, _ value: Double, large: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L10n.t(label))
                .font(Theme.captionFont)
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
            Text(gauge.format(value))
                .font(large ? Theme.heroFont : Theme.headlineFont)
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(large ? gauge.color : Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var volumeControl: some View {
        HStack(spacing: 10) {
            Button {
                audio.toggleMute()
            } label: {
                Image(systemName: audio.volumeSymbol)
                    .font(Theme.iconSmallFont)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Theme.raisedFill))
                    .contentShape(Circle())
            }
            .buttonStyle(PressableStyle())
            ScrubberBar(fraction: audio.volume, fillColor: gauge.color) { target in
                audio.setVolume(target)
            }
            Text("\(Int((audio.volume * 100).rounded()))%")
                .font(Theme.subFont)
                .fontWeight(.medium)
                .monospacedDigit()
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 40, alignment: .trailing)
        }
    }
}

// MARK: - Charts

/// One line on a chart: a value per tick, newest last.
struct MetricSeries: Equatable {
    let name: String
    let color: Color
    let values: [Double]
}

private extension [Double] {
    var average: Double? { isEmpty ? nil : reduce(0, +) / Double(count) }
}

/// The curves of one metric over a labelled grid. Drawn by hand: Swift
/// Charts rebuilds a view per sample on every tick, which cost more than
/// everything else in the app together.
private struct MetricChart: View {
    let gauge: Gauge
    let series: [MetricSeries]
    /// The value at the upper edge.
    let top: Double
    let height: CGFloat

    /// Between the plot and its labels.
    private static let gap: CGFloat = 4
    private static let timeRowHeight: CGFloat = 13

    var body: some View {
        let ticks = Self.ticks(upTo: top)
        let plotHeight = height - Self.gap - Self.timeRowHeight
        HStack(alignment: .top, spacing: Self.gap) {
            // Each value is centred on its grid line.
            ZStack(alignment: .topTrailing) {
                ForEach(ticks, id: \.self) { tick in
                    label(gauge.axisLabel(tick))
                        .monospacedDigit()
                        .frame(height: 0)
                        .offset(y: plotHeight * (1 - tick / top))
                }
            }
            VStack(alignment: .leading, spacing: Self.gap) {
                plot(ticks: ticks)
                    .frame(height: plotHeight)
                // Each time starts at its grid line, "now" ends at the last one.
                HStack(spacing: 0) {
                    label("−2m").frame(maxWidth: .infinity, alignment: .leading)
                    label("−1m").frame(maxWidth: .infinity, alignment: .leading)
                }
                .overlay(alignment: .trailing) { label(L10n.t(.sysNow).lowercased()) }
                .padding(.horizontal, Self.gap)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(gauge.title)
        .accessibilityChartDescriptor(AudioGraph(title: gauge.title, series: series, top: top))
        .overlay(alignment: .topTrailing) {
            if series.count > 1 { legend }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(Theme.captionFont)
            .foregroundStyle(Theme.textTertiary)
            .fixedSize()
    }

    private func plot(ticks: [Double]) -> some View {
        ZStack {
            GridLines(columns: [0, 0.5, 1], rows: ticks.map { 1 - $0 / top }, rowStart: 2)
                .stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
            ForEach(series, id: \.name) { one in
                MetricCurve(
                    series: one, top: top, fade: (0.35, 0.02),
                    line: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
                )
            }
            if let average = series[0].values.average {
                GridLines(rows: [1 - average / top])
                    .stroke(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 10) {
            ForEach(series, id: \.name) { one in
                HStack(spacing: 4) {
                    Capsule().fill(one.color).frame(width: 10, height: 3)
                    Text(one.name)
                        .font(Theme.captionFont)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.black.opacity(0.4)))
    }

    /// Round values from zero up to `top`, as close to four of them as a
    /// step of 1, 2, 2.5 or 5 allows.
    private static func ticks(upTo top: Double) -> [Double] {
        let unit = pow(10, floor(log10(top)) - 1)
        let steps = [1, 2, 2.5, 5, 10, 20, 25, 50].map { $0 * unit }.filter { $0.rounded() == $0 }
        let step = steps.min { abs(Int(top / $0) - 3) < abs(Int(top / $1) - 3) } ?? top
        return Array(stride(from: 0, through: top, by: step))
    }
}

/// VoiceOver's audio graph of a chart.
private struct AudioGraph: AXChartDescriptorRepresentable {
    let title: String
    let series: [MetricSeries]
    let top: Double

    func makeChartDescriptor() -> AXChartDescriptor {
        let seconds = Double(MetricsModuleView.window - 1) * MetricsModuleView.step
        return AXChartDescriptor(
            title: title,
            summary: nil,
            xAxis: AXNumericDataAxisDescriptor(title: "Time", range: -seconds...0, gridlinePositions: []) { "\(Int($0)) s" },
            yAxis: AXNumericDataAxisDescriptor(title: title, range: 0...top, gridlinePositions: []) { "\(Int($0))" },
            series: series.map { one in
                AXDataSeriesDescriptor(name: one.name, isContinuous: true, dataPoints: one.values.enumerated().map { index, value in
                    AXDataPoint(x: Double(index - one.values.count + 1) * MetricsModuleView.step, y: value)
                })
            }
        )
    }

    func updateChartDescriptor(_ descriptor: AXChartDescriptor) {
        let new = makeChartDescriptor()
        descriptor.title = new.title
        descriptor.yAxis = new.yAxis
        descriptor.series = new.series
    }
}

/// Straight lines across the plot, at fractions of its size.
private struct GridLines: Shape {
    var columns: [Double] = []
    let rows: [Double]
    /// Where the rows start; moves their dashes clear of the first column.
    var rowStart: CGFloat = 0

    nonisolated func path(in rect: CGRect) -> Path {
        Path { path in
            for x in columns {
                path.move(to: CGPoint(x: rect.width * x, y: 0))
                path.addLine(to: CGPoint(x: rect.width * x, y: rect.height))
            }
            for y in rows {
                path.move(to: CGPoint(x: rowStart, y: rect.height * y))
                path.addLine(to: CGPoint(x: rect.width, y: rect.height * y))
            }
        }
    }
}

/// A series as a line over a fill that fades out downwards.
private struct MetricCurve: View {
    let series: MetricSeries
    let top: Double
    /// Opacity of the fill under the highest sample and at the bottom.
    let fade: (from: Double, to: Double)
    let line: StrokeStyle

    var body: some View {
        let peak = (series.values.max() ?? 0) / top
        ZStack {
            LinearGradient(
                colors: [series.color.opacity(fade.from), series.color.opacity(fade.to)],
                startPoint: UnitPoint(x: 0.5, y: 1 - peak), endPoint: .bottom
            )
            .clipShape(CurveShape(values: series.values, top: top, isArea: true))
            CurveShape(values: series.values, top: top, isArea: false).stroke(series.color, style: line)
        }
    }
}

/// A smooth curve through the samples that never overshoots one (monotone
/// cubic), newest sample on the right edge — or the area under it.
private struct CurveShape: Shape {
    let values: [Double]
    let top: Double
    let isArea: Bool

    nonisolated func path(in rect: CGRect) -> Path {
        // A single sample has no line yet.
        guard values.count > 1 else { return Path() }
        let step = rect.width / Double(MetricsModuleView.window - 1)
        let points = values.enumerated().map { index, value in
            CGPoint(x: rect.width - Double(values.count - 1 - index) * step, y: rect.height * (1 - value / top))
        }
        // Rise per step between neighbours, then at each sample.
        let rises = zip(points, points.dropFirst()).map { $1.y - $0.y }
        let inner = zip(rises, rises.dropFirst()).map { before, after in
            before * after <= 0 ? 0 : copysign(min(2 * abs(before), 2 * abs(after), abs(before + after) / 2), before)
        }
        let slopes = [(3 * rises[0] - (inner.first ?? rises[0])) / 2]
            + inner + [(3 * rises[rises.count - 1] - (inner.last ?? rises[0])) / 2]
        return Path { path in
            path.move(to: points[0])
            for index in rises.indices {
                let (from, to) = (points[index], points[index + 1])
                path.addCurve(
                    to: to,
                    control1: CGPoint(x: from.x + step / 3, y: from.y + slopes[index] / 3),
                    control2: CGPoint(x: to.x - step / 3, y: to.y - slopes[index + 1] / 3)
                )
            }
            if isArea {
                path.addLine(to: CGPoint(x: rect.width, y: rect.height))
                path.addLine(to: CGPoint(x: points[0].x, y: rect.height))
                path.closeSubpath()
            }
        }
    }
}

// MARK: - Gauge data

extension Gauge {
    /// The chart lines of a gauge, first one primary.
    @MainActor
    func series(_ history: [MetricSample]) -> [MetricSeries] {
        let values = history.map(value(of:))
        guard self == .network else { return [MetricSeries(name: title, color: color, values: values)] }
        return [
            MetricSeries(name: L10n.t(.sysDownload), color: color, values: values),
            MetricSeries(name: L10n.t(.sysUpload), color: Theme.selection, values: history.map(\.upload)),
        ]
    }

    /// The plotted value of a sample (first series).
    func value(of s: MetricSample) -> Double {
        switch self {
        case .cpu: s.cpu * 100
        case .memory: s.memoryUsed
        case .network: s.download
        case .battery: s.battery
        case .volume: s.volume * 100
        }
    }

    func chartTop(history: [MetricSample], now: MetricSample) -> Double {
        switch self {
        case .cpu, .battery, .volume:
            return 100
        case .memory:
            return max(now.memoryTotal, 1)
        case .network:
            let top = history.map { max($0.download, $0.upload) }.max() ?? 0
            return max(top * 1.2, 100_000)
        }
    }

    func format(_ v: Double) -> String {
        switch self {
        case .cpu, .battery, .volume: "\(Int(v.rounded()))%"
        case .memory: String(format: "%.1f GB", v)
        case .network: Format.rate(v)
        }
    }

    fileprivate func axisLabel(_ v: Double) -> String {
        switch self {
        case .cpu, .battery, .volume: "\(Int(v))"
        case .memory: "\(Int(v.rounded()))G"
        case .network: Format.rate(v).replacingOccurrences(of: "/s", with: "")
        }
    }
}

/// One metric as a card: name, current value and a small chart of the same
/// two minutes. Clicking it puts that metric on the large chart; the card
/// of the metric shown there is highlighted.
struct MetricStatCard: View {
    let gauge: Gauge
    let history: [MetricSample]
    let now: MetricSample
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.groupRadius, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    StatusDot(color: gauge.color, size: 6)
                    Text(gauge.title)
                        .font(Theme.subFont)
                        .fontWeight(.medium)
                        .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
                        .lineLimit(1)
                }
                Text(gauge.format(gauge.value(of: now)))
                    .font(Theme.heroFont)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                MetricCurve(
                    series: gauge.series(history)[0], top: gauge.chartTop(history: history, now: now),
                    fade: (0.3, 0), line: StrokeStyle(lineWidth: 1.4)
                )
                .frame(height: 48)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Theme.raisedFill : Theme.cardFill, in: shape)
            .overlay(shape.stroke(isSelected ? gauge.color.opacity(0.7) : Theme.hairlineSoft, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
