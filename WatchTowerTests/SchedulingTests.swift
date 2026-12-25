import AppKit
import Combine
import XCTest
@testable import WatchTower

final class SchedulingTests: XCTestCase {
    func testTwoWindowsAndPanelCanLeaveInAnyOrder() {
        var schedule = SamplingSchedule()
        let first = UUID(), second = UUID(), panel = UUID()
        XCTAssertTrue(schedule.isBackground)
        XCTAssertEqual(schedule.cadence, 2)
        for _ in 0..<5 {
            XCTAssertTrue(schedule.update(id: first, tab: .cpu, compact: false))
            XCTAssertFalse(schedule.update(id: first, tab: .cpu, compact: false))
            schedule.update(id: second, tab: .disk, compact: false)
            schedule.update(id: panel, tab: .memory, compact: true)
            XCTAssertEqual(schedule.demand, SamplingDemand(cpuRows: 10, memoryRows: 5, volumes: true))
            schedule.update(id: first, tab: nil, compact: false)
            XCTAssertFalse(schedule.update(id: first, tab: nil, compact: false))
            XCTAssertEqual(schedule.cadence, 1)
            schedule.update(id: second, tab: nil, compact: false)
            XCTAssertEqual(schedule.cadence, 1)
            XCTAssertEqual(schedule.demand, SamplingDemand(memoryRows: 5))
            schedule.update(id: panel, tab: nil, compact: true)
            XCTAssertTrue(schedule.isBackground)
            XCTAssertEqual(schedule.cadence, 2)
            XCTAssertEqual(schedule.demand, SamplingDemand())
        }
        schedule.interval = 2
        XCTAssertEqual(schedule.cadence, 4)
        schedule.update(id: first, tab: .gpu, compact: false)
        XCTAssertEqual(schedule.cadence, 2)
        XCTAssertFalse(schedule.demand.processes)
        schedule.update(id: first, tab: .network, compact: false)
        XCTAssertFalse(schedule.demand.processes)
    }

    func testLargestVisibleListDeterminesIconDemand() {
        var schedule = SamplingSchedule()
        let small = UUID(), full = UUID()
        schedule.update(id: small, tab: .cpu, compact: true)
        schedule.update(id: full, tab: .cpu, compact: false)
        XCTAssertEqual(schedule.demand.cpuRows, 10)
        schedule.update(id: full, tab: .memory, compact: false)
        XCTAssertEqual(schedule.demand, SamplingDemand(cpuRows: 5, memoryRows: 10))
        schedule.update(id: full, tab: nil, compact: false)
        XCTAssertEqual(schedule.demand, SamplingDemand(cpuRows: 5))
    }
}
