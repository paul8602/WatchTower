import XCTest
@testable import WatchTower

final class ProcessSamplerTests: XCTestCase {
    private typealias Reading = ProcessSampler.Reading

    private func row(_ id: String, memory: UInt64 = 0, cpuSeconds: Double = 0, start: UInt64 = 1) -> Reading {
        Reading(started: start, cpuTicks: UInt64((cpuSeconds / ProcessSampler.secondsPerTick).rounded()),
                memoryBytes: memory, id: id, name: id)
    }

    func testLastOf400ProcessesCanLeadBothCharts() {
        let pids = ProcessSampler.allPIDs { buffer, bytes in
            if let buffer {
                XCTAssertGreaterThanOrEqual(Int(bytes), 400 * MemoryLayout<pid_t>.stride)
                let slots = buffer.assumingMemoryBound(to: pid_t.self)
                for index in 0..<400 { slots[index] = pid_t(index + 1) }
            }
            return 400
        }
        XCTAssertEqual(pids.count, 400)
        let sampler = ProcessSampler()
        let first = sampler.sample(pids: pids, demand: SamplingDemand(cpuRows: 12, memoryRows: 12), elapsed: nil) { self.row(String($0), memory: UInt64($0)) }
        XCTAssertEqual(first.memory.first?.id, "400")
        XCTAssertTrue(first.cpu.isEmpty)
        XCTAssertEqual(first.cpuState, .collecting)
        let second = sampler.sample(pids: pids, demand: SamplingDemand(cpuRows: 12, memoryRows: 12), elapsed: 2) {
            self.row(String($0), memory: UInt64($0), cpuSeconds: $0 == 400 ? 1 : 0)
        }
        for count in [5, 10] {
            XCTAssertEqual(second.cpu.prefix(count).first?.id, "400")
            XCTAssertEqual(second.memory.prefix(count).first?.id, "400")
            XCTAssertEqual(second.cpu.prefix(count).count, count)
        }
        XCTAssertEqual(second.cpu.first?.cpuPercent ?? -1, 50, accuracy: 0.0001)
    }

    func testEnumerationRetriesIfListGrows() {
        var fills = 0
        let ids = ProcessSampler.allPIDs { buffer, bytes in
            guard let buffer else { return 1 }
            fills += 1
            let count = min(40, Int(bytes) / MemoryLayout<pid_t>.stride)
            for n in 0..<count { buffer.assumingMemoryBound(to: pid_t.self)[n] = Int32(n + 1) }
            return Int32(count)
        }
        XCTAssertEqual(fills, 2)
        XCTAssertEqual(ids.last, 40)
        XCTAssertTrue(ProcessSampler.allPIDs { _, _ in -1 }.isEmpty)
    }

    func testMissingProcessesAndDuplicateIDsDoNotCorruptAppTotals() {
        let sampler = ProcessSampler()
        let ids: [pid_t] = [0, 1, 2, 2, 3, 4]
        _ = sampler.sample(pids: ids, demand: SamplingDemand(cpuRows: 10, memoryRows: 10), elapsed: nil) { _ in self.row("App") }
        let result = sampler.sample(pids: ids, demand: SamplingDemand(cpuRows: 10, memoryRows: 10), elapsed: 1) { pid in
            guard pid == 1 || pid == 2 else { return nil }
            return self.row("App", memory: 500, cpuSeconds: 0.75)
        }
        XCTAssertEqual(result.memory.count, 1)
        XCTAssertEqual(result.memory.first?.memoryBytes, 1000)
        XCTAssertEqual(result.cpu.first?.cpuPercent ?? -1, 150, accuracy: 0.001)
    }

    func testPIDReuseFailureAndWakeRequireFreshBaselines() {
        let sampler = ProcessSampler()
        func take(_ reading: Reading?, elapsed: TimeInterval? = 1) -> ProcessSampler.Ranking {
            sampler.sample(pids: [7], demand: SamplingDemand(cpuRows: 5, memoryRows: 5), elapsed: elapsed) { _ in reading }
        }
        _ = take(row("old", cpuSeconds: 1))
        let replacement = row("new", cpuSeconds: 4, start: 2)
        XCTAssertTrue(take(replacement).cpu.isEmpty)
        XCTAssertEqual(take(replacement).cpu.first?.cpuPercent, 0)
        XCTAssertEqual(take(nil).cpuState, .unavailable)
        XCTAssertTrue(take(replacement).cpu.isEmpty)
        XCTAssertTrue(take(replacement, elapsed: nil).cpu.isEmpty)
        XCTAssertTrue(take(row("new", cpuSeconds: 1, start: 2)).cpu.isEmpty)
    }

    func testMachUnits() {
        var info = mach_timebase_info_data_t()
        XCTAssertEqual(mach_timebase_info(&info), KERN_SUCCESS)
        let oneSecond = 1e9 * Double(info.denom) / Double(info.numer)
        XCTAssertEqual(oneSecond * ProcessSampler.secondsPerTick, 1, accuracy: 1e-8)
    }
}
