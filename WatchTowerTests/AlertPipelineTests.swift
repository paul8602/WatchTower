import AppKit
import Combine
import XCTest
@testable import WatchTower

final class AlertPipelineTests: XCTestCase {
    @MainActor
    private func sample(_ store: MetricsStore, trigger: () -> Void) async {
        let ready = expectation(description: "next snapshot")
        let token = store.$snapshot.dropFirst().prefix(1).sink { _ in ready.fulfill() }
        trigger()
        await fulfillment(of: [ready], timeout: 5)
        token.cancel()
    }

    @MainActor
    func testSimultaneousIncidentsShareScanUseRealDeltaThenStop() async throws {
        var tick = -1
        var scans = 0
        var icons = 0
        let source = ProcessSampler(listPIDs: { scans += 1; return [getpid()] },
                                    resolve: { _ in ("self", "Test runner", "/private/Test runner") },
                                    loadIcon: { _ in icons += 1; return NSImage() })
        let sampler = MetricsSampler(processSampler: source, clock: {
            tick += 1
            return SampleTime(date: Date(timeIntervalSince1970: Double(tick)), uptime: Double(tick))
        }, readLoad: { _ in
            var memory = MemorySnapshot()
            memory.pressure = tick == 0 ? .normal : .warning
            return (CPUSnapshot(state: .ready, totalPercent: 92), memory)
        })
        let store = MetricsStore(sampler: sampler)
        defer { store.shutdown() }
        store.configureAlerts(AlertRules(recordSeconds: 1), notifications: false)
        await sample(store) { store.start(interval: 60) }
        XCTAssertEqual(scans, 0)
        let id = UUID()
        // Changing non-ranking pages requests a tick with zero live process rows.
        await sample(store) { store.updateConsumer(id: id, tab: .network, compact: true) }
        XCTAssertEqual(scans, 1)
        XCTAssertEqual(store.incidents.events.count, 2)
        let mem = try XCTUnwrap(store.incidents.events(for: .memory).first?.ranking)
        XCTAssertEqual(mem.time.timeIntervalSince1970, 1)
        XCTAssertGreaterThan(mem.rows[0].residentBytes ?? 0, 0)
        XCTAssertNil(store.incidents.events(for: .cpu).first?.ranking)
        await sample(store) { store.updateConsumer(id: id, tab: .gpu, compact: true) }
        XCTAssertEqual(scans, 2)
        let cpu = try XCTUnwrap(store.incidents.events(for: .cpu).first?.ranking)
        XCTAssertEqual(cpu.time.timeIntervalSince1970, 2)
        XCTAssertGreaterThan(cpu.rows[0].cpuPercent ?? 0, 0)
        XCTAssertEqual(cpu.rows[0].name, "Test runner")
        await sample(store) { store.updateConsumer(id: id, tab: .network, compact: true) }
        XCTAssertEqual(scans, 2)
        XCTAssertEqual(icons, 0)
        XCTAssertTrue(store.snapshot.cpu.topProcesses.isEmpty)
        XCTAssertTrue(store.snapshot.memory.topProcesses.isEmpty)
        XCTAssertEqual(store.incidents.events(for: .memory).first?.ranking?.time, mem.time)
    }

    @MainActor
    func testSampleReadBeforeSaveCannotStartNewRuleEvenIfReturnedAfterSave() async throws {
        let reached = expectation(description: "system values already read")
        let release = DispatchSemaphore(value: 0)
        var tick = -1
        let sampler = MetricsSampler(processSampler: ProcessSampler(listPIDs: { [] }), clock: {
            tick += 1
            return SampleTime(date: Date(timeIntervalSince1970: Double(tick)), uptime: Double(tick))
        }, readLoad: { _ in
            let cpu = CPUSnapshot(state: .ready, totalPercent: 85)
            var memory = MemorySnapshot()
            memory.pressure = .warning
            if tick == 0 {
                reached.fulfill()
                _ = release.wait(timeout: .now() + 6)
            }
            return (cpu, memory)
        })
        let store = MetricsStore(sampler: sampler)
        defer { store.shutdown() }
        store.start(interval: 60)
        await fulfillment(of: [reached], timeout: 3)
        store.configureAlerts(AlertRules(cpuPercent: 80, recordSeconds: 1), notifications: false)
        await sample(store) { release.signal() }
        XCTAssertEqual(store.cpuHistory.count, 1)
        XCTAssertEqual(store.incidents.events.map(\.tab), [.memory])
        let id = UUID()
        await sample(store) { store.updateConsumer(id: id, tab: .network, compact: true) }
        XCTAssertTrue(store.incidents.events(for: .cpu).isEmpty)
        await sample(store) { store.updateConsumer(id: id, tab: .gpu, compact: true) }
        let cpu = try XCTUnwrap(store.incidents.events(for: .cpu).first)
        XCTAssertEqual(cpu.start.timeIntervalSince1970, 1)
        XCTAssertNil(cpu.ranking)
        XCTAssertEqual(store.incidents.events(for: .memory).count, 1)
    }

    @MainActor
    func testRuleChangeBackToSameValueStillInvalidatesOldSample() {
        var evaluator = AlertEvaluator()
        let previous = evaluator.revision
        evaluator.configure(AlertRules(pressure: .critical), notifications: true)
        evaluator.configure(AlertRules(), notifications: false)
        var frame = MetricsSnapshot()
        frame.memory.pressure = .warning
        XCTAssertTrue(evaluator.evaluate(frame, sampledUnder: previous, maxGap: 10).isEmpty)
        let current = evaluator.revision
        let actions = evaluator.evaluate(frame, sampledUnder: current, maxGap: 10)
        XCTAssertEqual(actions.map(\.tab), [.memory])
        XCTAssertFalse(actions[0].notify)
    }
}
