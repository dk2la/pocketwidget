import Darwin
import Foundation
import Observation
import OSLog

/// Samples CPU load, memory pressure and network throughput. All readings
/// come from Mach/BSD calls — cheap, but pointless while nobody is looking,
/// so nothing runs here on its own: the System module asks for each sample.
@MainActor
@Observable
final class SystemStatsService {
    /// 0...1 across all cores.
    private(set) var cpuUsage: Double = 0
    /// Bytes.
    private(set) var memoryUsed: UInt64 = 0
    let memoryTotal = ProcessInfo.processInfo.physicalMemory
    /// Bytes per second.
    private(set) var downloadRate: Double = 0
    private(set) var uploadRate: Double = 0

    /// Demo mode: readings are a gentle random walk instead of Mach calls,
    /// so the strip looks alive without depending on what the Mac is doing.
    private(set) var isDemo = false
    @ObservationIgnored private var demoCPU = 0.28
    @ObservationIgnored private var demoDownload: Double = 2_600_000
    @ObservationIgnored private var demoTick = 0

    @ObservationIgnored private var previousLoad: host_cpu_load_info?
    @ObservationIgnored private var previousTraffic: (rx: UInt64, tx: UInt64, at: Date)?
    @ObservationIgnored private var didLogFirstSample = false
    private let log = Logger(subsystem: "com.dk2la.pocket", category: "stats")

    /// `mach_host_self()` hands out a fresh send right on every call and
    /// they are never returned, so the port is fetched once and kept.
    private let hostPort: mach_port_t
    private let pageSize: UInt64

    init() {
        hostPort = mach_host_self()
        var size: vm_size_t = 0
        host_page_size(hostPort, &size)
        pageSize = UInt64(size)
    }

    /// The very first sample has no baseline for the CPU and network deltas;
    /// later ones do, across a pause too, so the next open shows a value at once.
    func sample() {
        if isDemo {
            sampleDemo()
            return
        }
        sampleCPU()
        sampleMemory()
        sampleNetwork()

        if !didLogFirstSample {
            didLogFirstSample = true
            log.info("""
            first sample: cpu=\(Int(self.cpuUsage * 100), privacy: .public)% \
            mem=\(self.memoryUsed / 1_073_741_824, privacy: .public)/\(self.memoryTotal / 1_073_741_824, privacy: .public)GB \
            net rx=\(Int(self.downloadRate), privacy: .public)B/s
            """)
        }
    }

    // MARK: - Demo mode

    func enterDemo() {
        guard !isDemo else { return }
        isDemo = true
        demoCPU = 0.28
        demoDownload = 2_600_000
        demoTick = 0
        sampleDemo()
    }

    func exitDemo() {
        guard isDemo else { return }
        isDemo = false
        previousLoad = nil
        previousTraffic = nil
        sample()
    }

    private func sampleDemo() {
        demoTick += 1
        demoCPU = min(max(demoCPU + Double.random(in: -0.07...0.07), 0.14), 0.62)
        cpuUsage = demoCPU
        let breath = 0.54 + 0.02 * sin(Double(demoTick) / 5)
        memoryUsed = UInt64(Double(memoryTotal) * breath)
        demoDownload = min(max(demoDownload + Double.random(in: -900_000...900_000), 400_000), 9_500_000)
        downloadRate = demoDownload
        uploadRate = max(60_000, demoDownload * 0.12 + Double.random(in: -50_000...50_000))
    }

    // MARK: - CPU

    private func sampleCPU() {
        guard let load = hostStatistics(HOST_CPU_LOAD_INFO, host_cpu_load_info()) else { return }
        // Ticks of all cores since boot: user, system, idle, nice. The
        // counters are 32-bit and wrap.
        let ticks = load.cpu_ticks
        if let previous = previousLoad?.cpu_ticks {
            let busy = Double(ticks.0 &- previous.0) + Double(ticks.1 &- previous.1) + Double(ticks.3 &- previous.3)
            let idle = Double(ticks.2 &- previous.2)
            if busy + idle > 0 { cpuUsage = busy / (busy + idle) }
        }
        previousLoad = load
    }

    private func hostStatistics<Info>(_ flavor: Int32, _ empty: Info) -> Info? {
        var info = empty
        var count = mach_msg_type_number_t(MemoryLayout<Info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(hostPort, flavor, $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info : nil
    }

    // MARK: - Memory

    private func sampleMemory() {
        guard let pages = hostStatistics(HOST_VM_INFO64, vm_statistics64()) else { return }
        // "Used" the way Activity Monitor counts it: app + wired + compressed.
        memoryUsed = (UInt64(pages.internal_page_count)
            + UInt64(pages.wire_count)
            + UInt64(pages.compressor_page_count)) * pageSize
    }

    // MARK: - Network

    private func sampleNetwork() {
        var addrs: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrs) == 0 else { return }
        defer { freeifaddrs(addrs) }

        var rx: UInt64 = 0
        var tx: UInt64 = 0
        var pointer = addrs
        while let current = pointer {
            defer { pointer = current.pointee.ifa_next }
            guard let sockaddr = current.pointee.ifa_addr,
                  sockaddr.pointee.sa_family == UInt8(AF_LINK),
                  let dataPointer = current.pointee.ifa_data
            else { continue }
            // Physical interfaces only — skip loopback, tunnels, bridges.
            guard strncmp(current.pointee.ifa_name, "en", 2) == 0 else { continue }
            let data = dataPointer.assumingMemoryBound(to: if_data.self).pointee
            rx += UInt64(data.ifi_ibytes)
            tx += UInt64(data.ifi_obytes)
        }

        let now = Date()
        if let previous = previousTraffic {
            let elapsed = now.timeIntervalSince(previous.at)
            // The kernel counters are 32-bit and wrap — skip that sample.
            if elapsed > 0, rx >= previous.rx, tx >= previous.tx {
                downloadRate = Double(rx - previous.rx) / elapsed
                uploadRate = Double(tx - previous.tx) / elapsed
            }
        }
        previousTraffic = (rx, tx, now)
    }
}
