import XCTest
@testable import WatchTower

final class MetricsTests: XCTestCase {
    func testUnavailableIsNotZero() {
        XCTAssertEqual(ByteFormat.rate(nil, state: .collecting), "采集中")
        XCTAssertEqual(ByteFormat.rate(nil, state: .unavailable), "不可用")
        XCTAssertEqual(ByteFormat.rate(0), "0 B/s")
        XCTAssertEqual(ByteFormat.percent(nil), "--")
        XCTAssertEqual(ByteFormat.percent(0), "0%")
    }

    func testMonotonicTimeAndClockDiscontinuities() {
        let start = SampleTime(date: Date(timeIntervalSince1970: 100), uptime: 10)
        func elapsed(wall: Double, uptime: Double) -> TimeInterval? {
            SampleTime(date: start.date.addingTimeInterval(wall), uptime: 10 + uptime).elapsed(since: start)
        }
        XCTAssertNil(start.elapsed(since: nil))
        XCTAssertNil(elapsed(wall: 0, uptime: 0))
        XCTAssertEqual(elapsed(wall: 2.01, uptime: 2), 2)
        XCTAssertNil(elapsed(wall: 3600, uptime: 2))
        XCTAssertNil(elapsed(wall: -100, uptime: 2))
    }

    @MainActor
    func testSamplerUsesSingleClockReadingAndResetsAllRateBaselines() {
        var reads = 0
        let start = Date(timeIntervalSince1970: 1000)
        let process = ProcessSampler(listPIDs: { [getpid()] }, resolve: { _ in ("self", "Self", nil) })
        let sampler = MetricsSampler(processSampler: process) {
            defer { reads += 1 }
            return SampleTime(date: start.addingTimeInterval(Double(reads)), uptime: Double(reads))
        }
        let cold = sampler.sample(demand: SamplingDemand(cpuRows: 5, memoryRows: 5))
        XCTAssertTrue(cold.startsNewSeries)
        XCTAssertEqual(cold.timestamp, start)
        let next = sampler.sample(demand: SamplingDemand(cpuRows: 5, memoryRows: 5))
        XCTAssertFalse(next.startsNewSeries)
        XCTAssertEqual(next.timestamp, start.addingTimeInterval(1))
        sampler.resetBaseline()
        let wake = sampler.sample(demand: SamplingDemand(cpuRows: 5, memoryRows: 5))
        XCTAssertEqual(reads, 3)
        XCTAssertTrue(wake.startsNewSeries)
        for snapshot in [cold, wake] {
            XCTAssertNil(snapshot.cpu.totalPercent)
            XCTAssertTrue(snapshot.cpu.corePercents.isEmpty)
            XCTAssertTrue(snapshot.cpu.topProcesses.isEmpty)
            XCTAssertNil(snapshot.disk.readBytesPerSecond)
            XCTAssertNil(snapshot.disk.writeBytesPerSecond)
            XCTAssertNil(snapshot.network.downloadBytesPerSecond)
            XCTAssertNil(snapshot.network.uploadBytesPerSecond)
            XCTAssertNil(snapshot.memory.pageInBytesPerSecond)
            XCTAssertNil(snapshot.memory.pageOutBytesPerSecond)
        }
    }

    func testCPUWarmupTopologyChangeAndRecovery() {
        let cpu = CPUSampler()
        let start: CPUSampler.Ticks = (1, 1, 1, 1)
        let first = cpu.sample([start], elapsed: nil)
        XCTAssertNil(first.totalPercent)
        XCTAssertTrue(first.corePercents.isEmpty)
        XCTAssertEqual(first.state, .collecting)
        XCTAssertEqual(cpu.sample([(1, 1, 6, 1)], elapsed: 1).totalPercent, 0)
        XCTAssertEqual(cpu.sample([(2, 2, 8, 1)], elapsed: 1).totalPercent, 50)
        XCTAssertNil(cpu.sample([start], elapsed: 1).totalPercent)
        XCTAssertNil(cpu.sample([start, start], elapsed: 1).totalPercent)
        let active = cpu.sample([(5, 1, 1, 1), start], elapsed: 1)
        XCTAssertEqual(active.totalPercent, 100)
        XCTAssertEqual(active.corePercents, [100, nil])
        XCTAssertEqual(cpu.sample([], elapsed: 1).state, .unavailable)
        XCTAssertNil(cpu.sample([start], elapsed: 1).totalPercent)
        XCTAssertNil(cpu.sample([(3, 2, 1, 1)], elapsed: nil).totalPercent)
    }

    func testPagingUsesRealElapsedTimeAndRejectsRollback() {
        let memory = MemorySampler()
        func sample(_ pageins: UInt64?, dt: Double? = 1) -> MemorySnapshot {
            var stats = vm_statistics64()
            stats.pageins = pageins ?? 0
            stats.pageouts = 11
            return memory.sample(stats: pageins == nil ? nil : stats, total: 65536, pageSize: 4096, elapsed: dt)
        }
        XCTAssertNil(sample(5, dt: nil).pageInBytesPerSecond)
        XCTAssertEqual(sample(9, dt: 2).pageInBytesPerSecond, 8192)
        XCTAssertEqual(sample(9).pageOutBytesPerSecond, 0)
        XCTAssertNil(sample(1).pageInBytesPerSecond)
        XCTAssertEqual(sample(nil).pagingState, .unavailable)
        XCTAssertNil(sample(100).pageInBytesPerSecond)
        XCTAssertNil(sample(150, dt: nil).pageInBytesPerSecond)
    }

    func testMemoryCountsDoNotWrapOrDoubleCountSpeculativePages() {
        var stats = vm_statistics64()
        stats.internal_page_count = 2
        stats.purgeable_count = 3
        stats.free_count = 10
        stats.speculative_count = 2
        stats.external_page_count = 4
        let memory = MemorySampler().sample(stats: stats, total: 1_048_576, pageSize: 4096, elapsed: nil)
        XCTAssertEqual(memory.appBytes, 0)
        XCTAssertEqual(memory.availableBytes, 17 * 4096)
    }

    func testOnlyKnownPressureLevelsAreUsed() {
        XCTAssertEqual(MemoryPressure(rawValue: 1), .normal)
        XCTAssertEqual(MemoryPressure(rawValue: 2), .warning)
        XCTAssertEqual(MemoryPressure(rawValue: 4), .critical)
        XCTAssertNil(MemoryPressure(rawValue: 0))
        XCTAssertNil(MemoryPressure(rawValue: 95))
    }

    func testHighMemoryUsageDoesNotImplyPressureAndEmptyCPUHasNoThermalReading() {
        var stats = vm_statistics64()
        stats.internal_page_count = 99
        let memory = MemorySampler().sample(stats: stats, total: 100 * 4096, pageSize: 4096, elapsed: nil)
        XCTAssertEqual(memory.usedPercent, 99)
        XCTAssertNil(memory.pressure)
        XCTAssertNil(MetricsSnapshot.empty.cpu.thermalState)
        XCTAssertNotNil(CPUSampler().sample(elapsed: nil).thermalState)
    }

    func testMissingAndMalformedGPUFieldsDoNotBecomeZero() {
        let partial = GPUSampler.snapshot(name: "GPU", stats: [
            "Device Utilization %": 101, "Renderer Utilization %": 0, "In use system memory": -1
        ])
        XCTAssertNil(partial.utilizationPercent)
        XCTAssertNil(partial.tilerPercent)
        XCTAssertNil(partial.usedMemoryBytes)
        XCTAssertEqual(partial.rendererPercent, 0)
        XCTAssertNil(GPUSampler.snapshot(name: nil, stats: [:]).utilizationPercent)
    }

    @MainActor
    func testHistoryUsesOneTimestampAndBreaksAtMissingSamples() {
        let store = MetricsStore()
        var first = MetricsSnapshot(timestamp: Date(timeIntervalSince1970: 100))
        first.cpu.totalPercent = 44
        first.memory.usedPercent = 38
        first.gpu.utilizationPercent = 0
        first.network.downloadBytesPerSecond = 0
        first.network.uploadBytesPerSecond = 0
        first.disk.readBytesPerSecond = 5
        first.disk.writeBytesPerSecond = 10
        store.apply(first)
        let all = [store.cpuHistory, store.memoryHistory, store.networkHistory, store.diskHistory, store.gpuHistory]
        XCTAssertTrue(all.allSatisfy { $0.first?.date == first.timestamp })
        XCTAssertEqual(store.diskHistory.last?.value, 15)
        var incomplete = MetricsSnapshot(timestamp: first.timestamp.addingTimeInterval(1))
        incomplete.network.downloadBytesPerSecond = 200
        store.apply(incomplete)
        XCTAssertEqual(store.networkHistory.count, 1)
        XCTAssertEqual(store.diskHistory.count, 1)
        first.timestamp.addTimeInterval(2)
        store.apply(first)
        XCTAssertEqual(store.networkHistory.map(\.value), [0, 0])
        XCTAssertNotEqual(store.gpuHistory[0].segment, store.gpuHistory[1].segment)
        first.startsNewSeries = true
        first.timestamp.addTimeInterval(70)
        store.apply(first)
        XCTAssertNotEqual(store.memoryHistory[1].segment, store.memoryHistory[2].segment)
    }
}
