import SwiftUI

/// "System" module: one large card on top with the chart of the selected
/// metric (current / average / peak over the last two minutes), and below
/// it, under a "Metrics" heading, a card with a small chart for each metric,
/// then the processes loading the Mac most. Clicking a card selects it; the
/// choice is remembered.
struct MetricsModuleView: View {
    var stats: SystemStatsService
    var processes: ProcessMonitor
    var power: PowerSourceMonitor
    var audio: AudioSystemMonitor
    var settings: AppSettings

    /// Starts empty on every open: nothing is sampled in the background.
    @State private var history: [MetricSample] = []

    /// Sampling step and window of the charts.
    nonisolated static let step: Double = 2
    nonisolated static let window = 60

    private var focus: Gauge { settings.systemMetric }

    var body: some View {
        let now = currentSample
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        MetricPanel(
                            gauge: focus,
                            history: history,
                            now: now,
                            audio: audio,
                            chartHeight: MetricGrid.chartHeight(available: proxy.size.height)
                        )
                        // A fresh panel per gauge: the charts cross-fade
                        // instead of morphing one series into another.
                        .id(focus)
                        .transition(.opacity)
                        cards(width: proxy.size.width, now: now)
                        TopProcessesSection(loads: processes.loads, gauge: focus, isDemo: stats.isDemo)
                    }
                }
            }
            ModuleFootnote(systemName: "eye", text: L10n.t(.sysLiveNote))
        }
        .task { try? await watch() }
    }

    // MARK: - Cards

    /// Every metric as a card with a small chart, in rows that share the
    /// width evenly.
    private func cards(width: CGFloat, now: MetricSample) -> some View {
        let all = Gauge.allCases
        let rows = MetricGrid.rows(width: width, count: all.count)
        let starts = rows.indices.map { rows[..<$0].reduce(0, +) }
        return VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: L10n.t(.sysMetricsSection))
            VStack(spacing: MetricGrid.spacing) {
                ForEach(rows.indices, id: \.self) { row in
                    HStack(spacing: MetricGrid.spacing) {
                        ForEach(all[starts[row]..<starts[row] + rows[row]]) { gauge in
                            MetricStatCard(
                                gauge: gauge,
                                history: history,
                                now: now,
                                isSelected: gauge == focus
                            ) {
                                withAnimation(.snappy) { settings.systemMetric = gauge }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Sampling

    private var currentSample: MetricSample {
        MetricSample(
            cpu: stats.cpuUsage,
            memoryUsed: Double(min(stats.memoryUsed, stats.memoryTotal)) / 1_073_741_824,
            memoryTotal: Double(stats.memoryTotal) / 1_073_741_824,
            download: stats.downloadRate,
            upload: stats.uploadRate,
            battery: Double(power.percent),
            volume: audio.volume
        )
    }

    /// One clock for every reading, so the charts line up and a tick redraws
    /// the module once. Runs until the module leaves the screen.
    private func watch() async throws {
        processes.dropBaseline()
        await sample(keeping: 0)
        // The first pass may lack a baseline, so a second follows quickly
        // and takes its place.
        try await Task.sleep(for: .milliseconds(500))
        await sample(keeping: 0)
        while true {
            try await Task.sleep(for: .seconds(Self.step))
            await sample(keeping: Self.window - 1)
        }
    }

    private func sample(keeping kept: Int) async {
        await processes.sample()
        stats.sample()
        history = history.suffix(kept) + [currentSample]
    }
}

// MARK: - Model

extension Gauge {
    @MainActor var title: String {
        switch self {
        case .cpu: "CPU"
        case .memory: L10n.t(.sysMemory)
        case .network: L10n.t(.sysNetwork)
        case .battery: L10n.t(.sysBattery)
        case .volume: L10n.t(.sysVolume)
        }
    }

    /// Series color.
    var color: Color {
        switch self {
        case .cpu: Theme.accent
        case .memory: Color(red: 0.34, green: 0.58, blue: 0.95) // #5794F2
        case .network: Theme.accent
        case .battery: Color(red: 0.98, green: 0.87, blue: 0.16) // #FADE2A
        case .volume: Color(red: 0.72, green: 0.47, blue: 0.85) // #B877D9
        }
    }
}

/// One tick of every series.
struct MetricSample {
    var cpu: Double
    var memoryUsed: Double
    var memoryTotal: Double
    var download: Double
    var upload: Double
    var battery: Double
    var volume: Double
}

enum Format {
    static func gigabytes(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    static func rateParts(_ rate: Double) -> (value: String, unit: String) {
        switch rate {
        case ..<1_000: ("0", "KB/s")
        case ..<1_000_000: (String(format: "%.0f", rate / 1_000), "KB/s")
        case ..<1_000_000_000: (String(format: "%.1f", rate / 1_000_000), "MB/s")
        default: (String(format: "%.1f", rate / 1_000_000_000), "GB/s")
        }
    }

    static func rate(_ rate: Double) -> String {
        let parts = rateParts(rate)
        return "\(parts.value) \(parts.unit)"
    }
}
