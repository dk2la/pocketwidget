import XCTest

/// The System module's "top processes" list: CPU % from two libproc
/// snapshots, the ranking, and how the values read.
final class ProcessLoadTests: XCTestCase {
    private func snapshot(at seconds: Double, _ entries: [(Int32, Double, UInt64)]) -> ProcessSnapshot {
        ProcessSnapshot(
            takenAt: UInt64(seconds * 1e9),
            processes: entries.map {
                ProcessSnapshot.Entry(pid: $0.0, cpuTime: UInt64($0.1 * 1e9), resident: $0.2)
            }
        )
    }

    // MARK: - CPU from two samples

    func testCPUIsTimeDeltaOverWallTime() {
        let old = snapshot(at: 10, [(1, 5, 0), (2, 1, 0)])
        let new = snapshot(at: 12, [(1, 6, 100), (2, 4, 200)])
        let loads = ProcessLoad.heaviest(ProcessLoad.loads(previous: old, current: new), count: 5) { "p\($0)" }
        let byPid = Dictionary(uniqueKeysWithValues: loads.map { ($0.pid, $0) })
        XCTAssertEqual(byPid[1]?.cpu ?? -1, 0.5, accuracy: 1e-9)
        // More than one core: 3 s of CPU in 2 s of wall time.
        XCTAssertEqual(byPid[2]?.cpu ?? -1, 1.5, accuracy: 1e-9)
        XCTAssertEqual(byPid[2]?.resident, 200)
        XCTAssertEqual(byPid[2]?.name, "p2")
    }

    func testNewProcessHasNoCPUYetButKeepsMemory() {
        let old = snapshot(at: 0, [(1, 1, 0)])
        let new = snapshot(at: 2, [(1, 1, 0), (7, 30, 512)])
        let load = ProcessLoad.loads(previous: old, current: new).first { $0.pid == 7 }
        XCTAssertEqual(load?.cpu, 0)
        XCTAssertEqual(load?.resident, 512)
    }

    func testVanishedProcessIsDropped() {
        let old = snapshot(at: 0, [(1, 1, 0), (2, 1, 0)])
        let new = snapshot(at: 2, [(1, 2, 0)])
        XCTAssertEqual(ProcessLoad.loads(previous: old, current: new).map(\.pid), [1])
    }

    func testCounterGoingBackwardsReadsAsZero() {
        // A reused pid restarts its CPU time from zero.
        let old = snapshot(at: 0, [(3, 50, 0)])
        let new = snapshot(at: 2, [(3, 1, 0)])
        XCTAssertEqual(ProcessLoad.loads(previous: old, current: new).first?.cpu, 0)
    }

    func testNoBaselineOrNoElapsedTimeReadsAsZero() {
        let new = snapshot(at: 2, [(1, 9, 64)])
        XCTAssertEqual(ProcessLoad.loads(previous: nil, current: new).first?.cpu, 0)
        XCTAssertEqual(ProcessLoad.loads(previous: new, current: new).first?.cpu, 0)
        let earlier = snapshot(at: 1, [(1, 10, 64)])
        XCTAssertEqual(ProcessLoad.loads(previous: new, current: earlier).first?.cpu, 0)
    }

    func testMachTicksConvertWithTheTimebase() {
        // Apple silicon: 125/3 ns per tick.
        XCTAssertEqual(MachTime.nanoseconds(24_000_000, numer: 125, denom: 3), 1_000_000_000)
        XCTAssertEqual(MachTime.nanoseconds(42, numer: 1, denom: 1), 42)
        XCTAssertEqual(MachTime.nanoseconds(42, numer: 1, denom: 0), 42)
        // No overflow on large counters.
        XCTAssertEqual(MachTime.nanoseconds(UInt64.max / 2, numer: 125, denom: 125), UInt64.max / 2)
    }

    // MARK: - Ranking

    private func load(_ pid: Int32, cpu: Double, mem: UInt64) -> ProcessLoad {
        ProcessLoad(pid: pid, name: "p\(pid)", cpu: cpu, resident: mem)
    }

    func testTopByCPU() {
        let loads = [load(1, cpu: 0.1, mem: 900), load(2, cpu: 0.9, mem: 10), load(3, cpu: 0.5, mem: 50)]
        XCTAssertEqual(ProcessLoad.top(loads, by: .cpu, count: 2).map(\.pid), [2, 3])
    }

    func testTopByMemory() {
        let loads = [load(1, cpu: 0.1, mem: 900), load(2, cpu: 0.9, mem: 10), load(3, cpu: 0.5, mem: 50)]
        XCTAssertEqual(ProcessLoad.top(loads, by: .memory, count: 5).map(\.pid), [1, 3, 2])
    }

    func testTiesBreakOnTheOtherValueThenPid() {
        let loads = [load(9, cpu: 0, mem: 10), load(4, cpu: 0, mem: 30), load(2, cpu: 0, mem: 10)]
        XCTAssertEqual(ProcessLoad.top(loads, by: .cpu, count: 3).map(\.pid), [4, 2, 9])
        let same = [load(5, cpu: 0.2, mem: 1), load(3, cpu: 0.2, mem: 1)]
        XCTAssertEqual(ProcessLoad.top(same, by: .memory, count: 2).map(\.pid), [3, 5])
    }

    func testHeaviestCoversBothRankingsOnce() {
        let loads = [load(1, cpu: 0.1, mem: 900), load(2, cpu: 0.9, mem: 10), load(3, cpu: 0, mem: 5), load(4, cpu: 0.8, mem: 950)]
        let heaviest = ProcessLoad.heaviest(loads, count: 2) { "p\($0)" }
        XCTAssertEqual(heaviest.map(\.pid), [2, 4, 1])
        for key in [ProcessSortKey.cpu, .memory] {
            XCTAssertEqual(ProcessLoad.top(heaviest, by: key, count: 2), ProcessLoad.top(loads, by: key, count: 2))
        }
    }

    func testTopHandlesShortAndEmptyLists() {
        XCTAssertTrue(ProcessLoad.top([], by: .cpu, count: 5).isEmpty)
        XCTAssertEqual(ProcessLoad.top([load(1, cpu: 0, mem: 0)], by: .cpu, count: 5).count, 1)
        XCTAssertTrue(ProcessLoad.top([load(1, cpu: 0, mem: 0)], by: .cpu, count: 0).isEmpty)
    }

    func testSortKeyFollowsTheLargeChart() {
        XCTAssertEqual(ProcessSortKey(gauge: .cpu), .cpu)
        XCTAssertEqual(ProcessSortKey(gauge: .memory), .memory)
        for gauge in [Gauge.network, .battery, .volume] {
            XCTAssertEqual(ProcessSortKey(gauge: gauge), .cpu)
        }
    }

    // MARK: - Formatting

    func testCPUFormatting() {
        XCTAssertEqual(ProcessLoad.formatCPU(0), "0%")
        XCTAssertEqual(ProcessLoad.formatCPU(0.0004), "0%")
        XCTAssertEqual(ProcessLoad.formatCPU(0.0123), "1.2%")
        XCTAssertEqual(ProcessLoad.formatCPU(0.0996), "10%")
        XCTAssertEqual(ProcessLoad.formatCPU(0.456), "46%")
        XCTAssertEqual(ProcessLoad.formatCPU(2.5), "250%")
        XCTAssertEqual(ProcessLoad.formatCPU(-1), "0%")
    }

    func testMemoryFormatting() {
        XCTAssertEqual(ProcessLoad.formatMemory(0), "0 MB")
        XCTAssertEqual(ProcessLoad.formatMemory(300 * 1024), "0.3 MB")
        XCTAssertEqual(ProcessLoad.formatMemory(5 * 1_048_576 + 400_000), "5.4 MB")
        XCTAssertEqual(ProcessLoad.formatMemory(512 * 1_048_576), "512 MB")
        XCTAssertEqual(ProcessLoad.formatMemory(1_023 * 1_048_576), "1023 MB")
        XCTAssertEqual(ProcessLoad.formatMemory(1_288_490_189), "1.2 GB")
        XCTAssertEqual(ProcessLoad.formatMemory(20 * 1_073_741_824), "20.0 GB")
    }
}

/// Names for processes that are not apps: the full executable name instead
/// of libproc's 32-character one, helpers tied to their app, and versioned
/// binaries named after their folder.
final class ProcessNameTests: XCTestCase {
    func testNoPathKeepsTheShortName() {
        XCTAssertEqual(ProcessName.display(path: nil, shortName: "launchd"), "launchd")
        XCTAssertEqual(ProcessName.display(path: "", shortName: "launchd"), "launchd")
    }

    func testLongerBasenameBeatsTruncatedShortName() {
        let path = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/"
            + "Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"
        XCTAssertEqual(
            ProcessName.display(path: path, shortName: "Google Chrome Helper (Renderer"),
            "Google Chrome Helper (Renderer)"
        )
        XCTAssertEqual(ProcessName.display(path: "/usr/libexec/trustd", shortName: "trustd"), "trustd")
    }

    func testHelperInsideAppGetsTheAppName() {
        XCTAssertEqual(
            ProcessName.display(path: "/Applications/Docker.app/Contents/MacOS/com.docker.backend", shortName: "com.docker.backe"),
            "Docker com.docker.backend"
        )
        XCTAssertEqual(
            ProcessName.display(path: "/Applications/Safari.app/Contents/MacOS/Safari", shortName: "Safari"),
            "Safari"
        )
        XCTAssertEqual(
            ProcessName.display(path: "/Applications/PyCharm.app/Contents/MacOS/pycharm", shortName: "pycharm"),
            "PyCharm"
        )
    }

    func testHelperSuffixThatDoesNotFitStaysBare() {
        let helper = String(repeating: "x", count: 40)
        XCTAssertEqual(
            ProcessName.display(path: "/Applications/Some Long App.app/Contents/MacOS/\(helper)", shortName: "x"),
            helper
        )
    }

    func testVersionedBinaryIsNamedAfterItsFolder() {
        XCTAssertEqual(
            ProcessName.display(path: "/Users/me/.local/share/claude/versions/2.1.332", shortName: "2.1.332"),
            "claude"
        )
        XCTAssertEqual(ProcessName.display(path: "/opt/node/bin/1.0", shortName: "1.0"), "node")
        XCTAssertEqual(
            ProcessName.display(path: "/Users/me/.local/share/claude/2.1.332", shortName: "2.1.332"),
            "claude"
        )
        XCTAssertEqual(ProcessName.display(path: "/opt/tool/12", shortName: "12"), "tool")
        XCTAssertEqual(ProcessName.display(path: "/opt/python3.12", shortName: "python3.12"), "python3.12")
    }
}
