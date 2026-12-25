import AppKit
import XCTest
@testable import WatchTower

final class OnDemandTests: XCTestCase {
    @MainActor
    func testBackgroundAndNonRankingPagesSkipDetailsAndResumeWithCleanCPU() {
        var scans = 0
        var queries = 0
        var icons = 0
        var t: TimeInterval = 0
        let processes = ProcessSampler(listPIDs: {
            scans += 1
            return [getpid()]
        }, resolve: { _ in ("app", "App", "/App") }, loadIcon: { _ in
            icons += 1
            return NSImage(size: NSSize(width: 32, height: 32))
        })
        let disk = DiskSampler { queries += 1; return [] }
        let sampler = MetricsSampler(processSampler: processes, diskSampler: disk) {
            t += 1
            return SampleTime(date: Date(timeIntervalSince1970: t), uptime: t)
        }
        let id = UUID()
        var schedule = SamplingSchedule()
        for _ in MenuBarDisplayMode.allCases {
            for tab in [nil, .gpu, .network, nil] as [MetricTab?] {
                schedule.update(id: id, tab: tab, compact: true)
                let result = sampler.sample(demand: schedule.demand)
                XCTAssertTrue(result.cpu.topProcesses.isEmpty)
                XCTAssertTrue(result.memory.topProcesses.isEmpty)
                XCTAssertEqual(result.timestamp.timeIntervalSince1970, t)
                XCTAssertFalse(result.startsNewSeries && t > 1)
            }
        }
        XCTAssertEqual(scans, 0)
        XCTAssertEqual(queries, 0)
        let both = SamplingDemand(cpuRows: 5, memoryRows: 10)
        let cold = sampler.sample(demand: both)
        XCTAssertTrue(cold.cpu.topProcesses.isEmpty)
        XCTAssertEqual(cold.memory.topProcesses.first?.id, "app")
        XCTAssertEqual(scans, 1)
        let ready = sampler.sample(demand: both)
        XCTAssertEqual(ready.cpu.topProcesses.first?.id, "app")
        XCTAssertEqual(scans, 2)
        XCTAssertEqual(icons, 1)
        let diskOnly = sampler.sample(demand: SamplingDemand(volumes: true))
        XCTAssertTrue(diskOnly.cpu.topProcesses.isEmpty)
        XCTAssertEqual(scans, 2)
        XCTAssertEqual(processes.cachedIdentities, 0)
        XCTAssertEqual(processes.cachedIcons, 0)
        XCTAssertEqual(queries, 1)
        let resumed = sampler.sample(demand: both)
        XCTAssertTrue(resumed.cpu.topProcesses.isEmpty)
        XCTAssertEqual(resumed.cpu.processState, .collecting)
        XCTAssertEqual(resumed.memory.topProcesses.first?.id, "app")
        XCTAssertFalse(resumed.startsNewSeries)
    }

    func testVolumeCacheExpiresWithoutInterruptingThroughput() {
        var reads = 0
        let disk = DiskSampler {
            reads += 1
            return [DiskVolumeMetric(name: "A", path: "/", totalBytes: 10000, freeBytes: UInt64(9000 - reads * 100))]
        }
        for t in 0...32 {
            let result = disk.sample([19: Counters(input: 42, output: UInt64(100 * t))], elapsed: 1)
            if t > 0 { XCTAssertEqual(result.writeBytesPerSecond, 100) }
            XCTAssertTrue(result.volumes.isEmpty)
            let list = disk.volumes(at: Double(t))
            XCTAssertEqual(list.first?.freeBytes, UInt64(8900 - (t / 15) * 100))
        }
        XCTAssertEqual(reads, 3)
        disk.invalidateVolumes()
        XCTAssertEqual(disk.volumes(at: 33).first?.freeBytes, 8600)
        XCTAssertEqual(disk.sample([19: Counters(input: 42, output: 3300)], elapsed: 1).writeBytesPerSecond, 100)
        XCTAssertEqual(reads, 4)
    }

    @MainActor
    func testReusingIconDoesNotMutateAnEarlierSnapshot() {
        var loads = 0
        let sampler = ProcessSampler(loadIcon: { _ in
            loads += 1
            return NSImage(size: NSSize(width: 32, height: 32))
        })
        func sample() -> ProcessMetric? {
            sampler.sample(pids: [1], demand: SamplingDemand(memoryRows: 5), elapsed: 1) { _ in
                .init(started: 1, cpuTicks: 0, memoryBytes: 1, id: "app", name: "App", path: "/App")
            }.memory.first
        }
        let first = sample()
        let displayedSize = NSSize(width: 24, height: 24)
        first?.icon?.size = displayedSize
        let next = sample()
        XCTAssertTrue(first?.icon === next?.icon)
        XCTAssertEqual(first?.icon?.size, displayedSize)
        XCTAssertEqual(loads, 1)
    }

    @MainActor
    func testCacheLimitsIdentityReuseAndVisibleIconSelection() {
        var lookups = 0
        var loadedPaths: [String] = []
        let sampler = ProcessSampler(resolve: { pid in
            lookups += 1
            let name = "app-\(pid)-\(lookups)"
            return (name, name, "/" + name)
        }, loadIcon: { path in
            loadedPaths.append(path)
            return NSImage(size: NSSize(width: 32, height: 32))
        })
        let pids = (1...3000).map { pid_t($0) }
        func take(_ ids: [pid_t], _ start: UInt64, _ demand: SamplingDemand, tick: UInt64) -> ProcessSampler.Ranking {
            sampler.sample(pids: ids, demand: demand, elapsed: 1) { pid in
                let identity = sampler.identity(for: pid, started: start)
                return .init(started: start, cpuTicks: UInt64(4000 - pid) * tick,
                             memoryBytes: UInt64(pid), id: identity.id, name: identity.name, path: identity.path)
            }
        }
        let detail = SamplingDemand(cpuRows: 10, memoryRows: 5)
        let first = take(pids, 1, detail, tick: 1)
        XCTAssertEqual(sampler.cachedIdentities, ProcessSampler.identityLimit)
        XCTAssertEqual(loadedPaths, first.memory.map { "/" + $0.name })
        XCTAssertEqual(loadedPaths.count, 5)
        let second = take(pids, 1, detail, tick: 2)
        XCTAssertEqual(second.cpu.count, 10)
        XCTAssertEqual(second.memory.count, 5)
        XCTAssertLessThanOrEqual(sampler.cachedIcons, 15)
        XCTAssertEqual(lookups, 6000 - ProcessSampler.identityLimit)
        let last = take([1], 1, detail, tick: 3)
        XCTAssertEqual(last.cpu.first?.name, "app-1-1")
        XCTAssertEqual(sampler.cachedIdentities, 1)
        XCTAssertEqual(sampler.cachedIcons, 1)
        let replacement = take([1], 2, detail, tick: 4)
        XCTAssertTrue(replacement.cpu.isEmpty)
        XCTAssertNotEqual(replacement.memory.first?.name, last.memory.first?.name)
        XCTAssertEqual(loadedPaths.last, replacement.memory.first.map { "/" + $0.name })
        XCTAssertFalse(last.memory.first?.icon === replacement.memory.first?.icon)
        let before = loadedPaths.count
        let capture = take(pids, 2, SamplingDemand(capture: true), tick: 5)
        XCTAssertEqual(capture.memory.count, 10)
        XCTAssertTrue(capture.memory.allSatisfy { $0.icon == nil })
        XCTAssertEqual(loadedPaths.count, before)
        XCTAssertEqual(sampler.cachedIcons, 0)
        sampler.reset()
        XCTAssertEqual(sampler.cachedIdentities, 0)
    }
}
