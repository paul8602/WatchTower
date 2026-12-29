import AppKit
import XCTest
@testable import WatchTower

final class ProcessListTests: XCTestCase {
    func testIndividualProcessesAreNotGroupedOrLimitedBySummaryOrIconCache() throws {
        var icons = 0
        let sampler = ProcessSampler(loadIcon: { _ in
            icons += 1
            return NSImage(size: NSSize(width: 16, height: 16))
        })
        let ids = (1...1500).map { pid_t($0) }
        func sample(_ ticks: UInt64, _ demand: SamplingDemand) -> ProcessSampler.Ranking {
            sampler.sample(pids: ids, demand: demand, elapsed: 1) { pid in
                .init(started: 1, cpuTicks: pid == 42 ? ticks : 0, memoryBytes: UInt64(pid),
                      id: "app", name: "App", path: "/App", processName: "Helper")
            }
        }
        let first = sample(0, SamplingDemand(allProcesses: true))
        XCTAssertEqual(first.all?.count, ids.count)
        XCTAssertTrue(first.all?.allSatisfy { $0.cpuPercent == nil } == true)
        XCTAssertTrue(first.memory.isEmpty)
        XCTAssertTrue(first.cpu.isEmpty)
        XCTAssertEqual(icons, 0)

        let demand = SamplingDemand(cpuRows: 5, memoryRows: 10, capture: true, allProcesses: true)
        let next = sample(UInt64((1 / ProcessSampler.secondsPerTick).rounded()), demand)
        let rows = try XCTUnwrap(next.all)
        XCTAssertEqual(Set(rows.map(\.id)).count, ids.count)
        XCTAssertEqual(rows.last?.pid, 1500)
        XCTAssertEqual(rows.last?.name, "Helper")
        XCTAssertEqual(rows.last?.memoryBytes, 1500)
        XCTAssertEqual(rows.last?.cpuPercent, 0)
        XCTAssertEqual(rows[41].cpuPercent ?? -1, 100, accuracy: 0.001)
        XCTAssertEqual(next.memory.count, 1)
        XCTAssertEqual(next.memory.first?.memoryBytes, 1500 * 1501 / 2)
        XCTAssertEqual(next.cpu.first?.cpuPercent, rows[41].cpuPercent)
        XCTAssertEqual(icons, 1)
        XCTAssertNil(sample(0, SamplingDemand(capture: true)).all)
    }

    func testProtectedKernelMissingAndReusedPIDs() throws {
        let sampler = ProcessSampler()
        var start: UInt64 = 7
        func scan() -> [ProcessListEntry] {
            sampler.sample(pids: [0, -1, 42, 42, 5, 5, 6], demand: SamplingDemand(allProcesses: true),
                           elapsed: 1, fallbackName: { $0 == 5 ? "system" : nil }) { pid in
                guard pid == 42 else { return nil }
                return .init(started: start, cpuTicks: start, memoryBytes: 0, id: "a", name: "a")
            }.all ?? []
        }
        let rows = scan()
        XCTAssertEqual(rows.map(\.pid), [0, 42, 5, 6])
        XCTAssertEqual(rows.map(\.name), ["kernel_task", "a", "system", "未知进程"])
        XCTAssertNil(rows.first?.memoryBytes)
        XCTAssertNil(rows.last?.cpuPercent)
        XCTAssertEqual(rows[1].memoryBytes, 0)
        XCTAssertEqual(scan()[1].cpuPercent, 0)
        start += 1
        let replacement = scan()[1]
        XCTAssertNotEqual(replacement.id, rows[1].id)
        XCTAssertNil(replacement.cpuPercent)
    }

    @MainActor
    func testFilteringAndSortingPreserveZeroAndPutMissingCountersLast() async {
        let state = ProcessListState()
        let entries: [ProcessListEntry] = [
            .init(pid: 81, started: 2, name: "Node", application: "Editor", memoryBytes: 0, cpuPercent: 105),
            .init(pid: 12, started: 1, name: "Node", application: "Editor", memoryBytes: 300, cpuPercent: 0),
            .init(pid: 6, started: nil, name: "System", application: nil, memoryBytes: nil, cpuPercent: nil)
        ]
        func ids() -> [pid_t] { state.rows(in: entries).map(\.pid) }
        XCTAssertEqual(ids(), [12, 81, 6])
        state.query = "  node  "
        XCTAssertEqual(ids(), [12, 81])
        state.query = "editor"
        XCTAssertEqual(ids(), [12, 81])
        state.query = "81"
        XCTAssertEqual(ids(), [81])
        state.query = "no match"
        XCTAssertTrue(ids().isEmpty)
        state.showAll(byCPU: true)
        XCTAssertEqual(ids(), [81, 12, 6])
        state.order = [KeyPathComparator(\.cpuSort)]
        XCTAssertEqual(ids(), [12, 81, 6])
        state.order = [KeyPathComparator(\.pid)]
        XCTAssertEqual(ids(), [6, 12, 81])
        state.order = [KeyPathComparator(\.name)]
        XCTAssertEqual(ids(), [12, 81, 6])
        state.showAll(byCPU: false)
        XCTAssertEqual(ids(), [12, 81, 6])
    }

    @MainActor
    func testListPanelAndCaptureShareAScanThenReleaseDetailDemand() async {
        var scans = 0
        let processes = ProcessSampler(listPIDs: { scans += 1; return [getpid()] },
                                       resolve: { _ in ("self", "Self", nil) })
        let sampler = MetricsSampler(processSampler: processes)
        var schedule = SamplingSchedule()
        let window = UUID(), panel = UUID()
        schedule.update(id: window, consumer: .processList)
        schedule.update(id: panel, tab: .memory, compact: true)
        var request = schedule.demand
        request.capture = true
        let first = sampler.sample(demand: request)
        XCTAssertEqual(first.allProcesses?.first?.pid, getpid())
        XCTAssertEqual(first.memory.topProcesses.count, 1)
        XCTAssertEqual(scans, 1)
        schedule.update(id: window, consumer: nil)
        let second = sampler.sample(demand: schedule.demand)
        XCTAssertNil(second.allProcesses)
        XCTAssertEqual(second.memory.topProcesses.count, 1)
        XCTAssertEqual(scans, 2)
        schedule.update(id: panel, consumer: nil)
        XCTAssertTrue(schedule.isBackground)
        XCTAssertNil(sampler.sample(demand: schedule.demand).allProcesses)
        XCTAssertEqual(scans, 2)
    }
}
