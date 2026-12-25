import AppKit
import Combine
import XCTest
@testable import WatchTower

final class AlertTests: XCTestCase {
    private func time(_ t: Int) -> Date { Date(timeIntervalSince1970: Double(t)) }
    private func frame(_ t: Int, _ cpu: Double?, pressure: MemoryPressure? = nil, wake: Bool = false) -> MetricsSnapshot {
        var frame = MetricsSnapshot(timestamp: time(t), startsNewSeries: wake)
        frame.cpu.totalPercent = cpu
        frame.memory.pressure = pressure
        frame.memory.usedPercent = 99
        return frame
    }

    @MainActor
    func testNineSecondsOnlyTrendAndSixtyFiveSecondsOneEvent() throws {
        let store = MetricsStore()
        var notices: [IncidentNotice] = []
        store.configureAlerts(AlertRules(), notifications: true)
        store.onNotice = { notices.append($0) }
        for i in 0...9 { store.apply(frame(i, 95)) }
        store.apply(frame(10, 5))
        XCTAssertEqual(store.cpuHistory.count, 11)
        XCTAssertTrue(store.incidents.events.isEmpty)
        // Different cadences cross the thresholds at the same actual time.
        for i in [0, 2, 3, 7, 9, 10, 14, 18, 22, 26, 30, 34, 38, 42, 46, 50, 54, 58, 59, 60, 65] {
            store.apply(frame(11 + i, i == 2 ? 98 : 90))
            XCTAssertEqual(store.incidents.events.count, i >= 10 ? 1 : 0)
            XCTAssertEqual(notices.count, i >= 60 ? 1 : 0)
        }
        let event = try XCTUnwrap(store.incidents.events.first)
        XCTAssertEqual(event.start, time(11))
        XCTAssertEqual(event.peakLabel, "98%")
        XCTAssertEqual(notices.first?.id, event.id)
        XCTAssertEqual(notices.first?.time, time(71))
    }

    @MainActor
    func testMonotonicDurationDoesNotRoundUpAnEarlyTick() {
        let store = MetricsStore()
        store.configureAlerts(AlertRules(recordSeconds: 10, notifySeconds: 10), notifications: true)
        var sent: [IncidentNotice] = []
        store.onNotice = { sent.append($0) }
        for (wall, uptime) in [(0, 30.0), (5, 34.8), (10, 39.8), (11, 40.8)] {
            var sample = frame(wall, 97)
            sample.sampleUptime = uptime
            store.apply(sample)
            XCTAssertEqual(store.incidents.events.count, wall == 11 ? 1 : 0)
            XCTAssertEqual(sent.count, wall == 11 ? 1 : 0)
        }
        XCTAssertEqual(store.incidents.events.first?.start, time(0))
    }

    @MainActor
    func testGapInsideOpenIncidentIsNotSelectableAndOldSegmentExpires() throws {
        let store = MetricsStore()
        store.configureAlerts(AlertRules(recordSeconds: 1), notifications: false)
        for i in [0, 1, 2, 45, 46] {
            store.apply(frame(i, i < 3 ? 99 : 92, pressure: i < 3 ? .critical : .warning))
        }
        XCTAssertEqual(store.incidents.events.count, 2)
        for event in store.incidents.events {
            XCTAssertFalse(event.contains(time(20)))
            XCTAssertTrue(event.contains(time(45)))
        }
        for i in stride(from: 50, through: 3620, by: 5) { store.apply(frame(i, 92, pressure: .warning)) }
        for event in store.incidents.events {
            XCTAssertEqual(event.start, time(45))
            XCTAssertFalse(event.contains(time(20)))
            XCTAssertEqual(event.spans.count, 1)
            XCTAssertEqual(event.peakLabel, event.tab == .cpu ? "92%" : "警告")
        }
    }

    @MainActor
    func testMissingReadsSleepAndShortRecoveryNeverBridgeTimers() throws {
        let store = MetricsStore()
        let rule = AlertRules(cpuPercent: 72, recordSeconds: 4, notifySeconds: 7)
        store.configureAlerts(rule, notifications: true)
        var notices: [IncidentNotice] = []
        store.onNotice = { notices.append($0) }
        for i in 0...12 { store.apply(frame(i, i == 3 ? nil : 75, wake: i == 7 || i == 10)) }
        store.apply(frame(35, 96))
        store.apply(frame(38, 73))
        XCTAssertTrue(store.incidents.events.isEmpty)
        store.apply(frame(39, 74))
        let id = try XCTUnwrap(store.incidents.events.first?.id)
        store.apply(frame(40, nil))
        store.apply(frame(41, 75))
        store.apply(frame(46, 75))
        XCTAssertTrue(notices.isEmpty)
        store.apply(frame(48, 75))
        store.apply(frame(49, 69))
        store.apply(frame(50, 75))
        store.apply(frame(58, 75))
        XCTAssertEqual(store.incidents.events.count, 1)
        XCTAssertEqual(notices.map(\.id), [id])
        XCTAssertFalse(store.incidents.events[0].contains(time(40)))
        store.apply(frame(59, 70))
        store.apply(frame(60, nil))
        store.apply(frame(61, 70))
        XCTAssertTrue(store.incidents.events[0].active)
        store.apply(frame(63, 70))
        XCTAssertFalse(store.incidents.events[0].active)
        for i in 64...74 { store.apply(frame(i, 83)) }
        XCTAssertEqual(store.incidents.events.count, 2)
        XCTAssertEqual(notices.count, 2)
        XCTAssertNotEqual(notices.last?.id, id)
    }

    @MainActor
    func testPressureRequiresSystemLevelAndUnknownIsNotRecovery() throws {
        for rule in AlertRules.Pressure.allCases {
            let store = MetricsStore()
            store.configureAlerts(AlertRules(pressure: rule), notifications: true)
            var notices: [IncidentNotice] = []
            store.onNotice = { notices.append($0) }
            store.apply(frame(0, nil))
            store.apply(frame(1, nil, pressure: .normal))
            XCTAssertTrue(store.incidents.events.isEmpty)
            store.apply(frame(2, nil, pressure: .warning))
            XCTAssertEqual(store.incidents.events.count, rule == .warning ? 1 : 0)
            store.apply(frame(3, nil, pressure: .critical))
            store.apply(frame(4, nil))
            let item = try XCTUnwrap(store.incidents.events.first)
            XCTAssertEqual(item.start, time(rule == .warning ? 2 : 3))
            XCTAssertTrue(item.active)
            XCTAssertTrue(item.interrupted)
            store.apply(frame(5, nil, pressure: .critical))
            store.apply(frame(6, nil, pressure: .normal))
            XCTAssertEqual(store.incidents.events.count, 1)
            XCTAssertEqual(store.incidents.events.first?.peakLabel, "严重")
            XCTAssertFalse(store.incidents.events[0].active)
            XCTAssertFalse(store.incidents.events[0].contains(time(4)))
            XCTAssertEqual(notices.map(\.id), [item.id])
        }
    }

    @MainActor
    func testRuleEditsResetPendingOnlyAndUseNewThresholdForRecovery() throws {
        let store = MetricsStore()
        var notices: [IncidentNotice] = []
        store.onNotice = { notices.append($0) }
        store.configureAlerts(AlertRules(), notifications: true)
        for i in 0...9 { store.apply(frame(i, 100, pressure: .warning)) }
        let first = AlertRules(cpuPercent: 75, recordSeconds: 5, notifySeconds: 9)
        store.configureAlerts(first, notifications: true)
        for i in 10...14 { store.apply(frame(i, 80, pressure: .warning)) }
        XCTAssertTrue(store.incidents.events(for: .cpu).isEmpty)
        store.apply(frame(15, 82, pressure: .critical))
        let event = try XCTUnwrap(store.incidents.events(for: .cpu).first)
        XCTAssertEqual(event.start, time(10))
        XCTAssertEqual(event.peakLabel, "82%")
        store.configureAlerts(AlertRules(cpuPercent: 70, recordSeconds: 1, notifySeconds: 1), notifications: true)
        for i in 16...22 { store.apply(frame(i, 71, pressure: .critical)) }
        XCTAssertEqual(notices.map(\.time), [time(0), time(19)])
        XCTAssertEqual(store.incidents.events(for: .cpu).first?.rule, first)
        XCTAssertEqual(store.incidents.events(for: .memory).count, 1)
        store.configureAlerts(AlertRules(), notifications: true)
        store.apply(frame(23, 71))
        store.apply(frame(25, 71))
        XCTAssertEqual(store.incidents.events.count, 2)
        XCTAssertFalse(store.incidents.events(for: .cpu)[0].active)
        XCTAssertTrue(store.incidents.events(for: .memory)[0].active)
    }

    @MainActor
    func testShortPeakCannotBorrowNewerRankingAndNormalRowsAreNeverRetained() throws {
        let store = MetricsStore()
        store.configureAlerts(AlertRules(cpuPercent: 50, recordSeconds: 1), notifications: false)
        store.apply(frame(0, 90))
        var warm = frame(1, 92)
        warm.cpu.processState = .collecting
        store.apply(warm)
        var normal = frame(2, 3, pressure: .normal)
        normal.cpu.processState = .ready
        normal.cpu.topProcesses = [ProcessMetric(id: "unrelated", name: "Later", memoryBytes: 900, cpuPercent: 110, icon: nil)]
        normal.memory.topProcesses = normal.cpu.topProcesses
        store.apply(normal)
        store.apply(frame(5, 0))
        let item = try XCTUnwrap(store.incidents.events.first)
        XCTAssertEqual(item.peakLabel, "92%")
        XCTAssertNil(item.ranking)
        XCTAssertTrue(store.incidents.events(for: .memory).isEmpty)
        XCTAssertFalse(item.active)
        XCTAssertEqual(store.cpuHistory.count, 4)
    }

    @MainActor
    func testSnapshotHasOnlyTopFiveAndRemainsUnchangedAfterExit() throws {
        let store = MetricsStore()
        store.configureAlerts(AlertRules(cpuPercent: 50, recordSeconds: 1), notifications: false)
        store.apply(frame(0, 85))
        var peak = frame(1, 90, pressure: .warning)
        let rows = (1...7).map { i in
            ProcessMetric(id: "/private/id/\(i)", name: "/Applications/Example\(i)", memoryBytes: UInt64(i * 1024),
                          cpuPercent: Double(200 - i), icon: NSImage(size: NSSize(width: 16, height: 16)))
        }
        peak.cpu.processState = .ready
        peak.cpu.topProcesses = rows
        peak.memory.topProcesses = rows.reversed()
        store.apply(peak)
        store.apply(frame(2, 95, pressure: .critical))
        store.apply(frame(3, 0, pressure: .normal))
        store.apply(frame(5, 0, pressure: .normal))
        let cpu = try XCTUnwrap(store.incidents.events(for: .cpu).first?.ranking)
        let memory = try XCTUnwrap(store.incidents.events(for: .memory).first?.ranking)
        XCTAssertEqual(cpu.rows.count, 5)
        XCTAssertEqual(memory.rows.count, 5)
        XCTAssertEqual(cpu.time, time(1))
        XCTAssertEqual(cpu.rows.first?.name, "Example1")
        XCTAssertEqual(memory.rows.first?.name, "Example7")
        XCTAssertEqual(memory.rows.first?.residentBytes, 7168)
        XCTAssertNil(memory.rows.first?.cpuPercent)
        XCTAssertEqual(cpu.rows.first?.cpuPercent, 199)
        XCTAssertNil(cpu.rows.first?.residentBytes)
        XCTAssertFalse(String(describing: cpu).contains("/"))
        for i in 6...2405 { store.apply(frame(i, 5)) }
        XCTAssertTrue(store.history.timeline(for: .cpu).reading(at: time(1))?.isSummary == true)
        XCTAssertEqual(store.incidents.events(for: .cpu).first?.ranking?.rows, cpu.rows)
        store.apply(frame(3606, 1, wake: true))
        XCTAssertTrue(store.incidents.events.isEmpty)
    }

    @MainActor
    func testLongIncidentLosesOldPeakAndRankingWithoutRetrigger() throws {
        let store = MetricsStore()
        store.configureAlerts(AlertRules(cpuPercent: 55, recordSeconds: 1, notifySeconds: 2), notifications: true)
        var notices: [IncidentNotice] = []
        store.onNotice = { notices.append($0) }
        for i in 0...3610 {
            var current = frame(i, i < 3 ? 99 : 64, pressure: i < 3 ? .critical : .warning)
            if i < 3 {
                current.cpu.processState = .ready
                current.cpu.topProcesses = [ProcessMetric(id: "id", name: "Gone", memoryBytes: 500, cpuPercent: 82, icon: nil)]
                current.memory.topProcesses = current.cpu.topProcesses
            }
            store.apply(current)
            if i == 5 { XCTAssertTrue(store.incidents.events.allSatisfy { $0.ranking != nil }) }
        }
        XCTAssertEqual(store.incidents.events.count, 2)
        XCTAssertEqual(notices.count, 2)
        for event in store.incidents.events {
            XCTAssertEqual(event.start, time(10))
            XCTAssertTrue(event.clipped)
            XCTAssertNil(event.ranking)
            XCTAssertEqual(event.peakLabel, event.tab == .cpu ? "64%" : "警告")
        }
        store.shutdown()
        XCTAssertTrue(store.incidents.events.isEmpty)
        XCTAssertNil(store.history.lastDate)
    }
}
