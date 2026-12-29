import AppKit
import Combine
import XCTest
@testable import WatchTower

final class RecordingTests: XCTestCase {
    @MainActor
    private func sample(_ store: MetricsStore, _ action: () -> Void) async {
        let next = expectation(description: "next ordinary sample")
        let token = store.$snapshot.dropFirst().prefix(1).sink { _ in next.fulfill() }
        action()
        await fulfillment(of: [next], timeout: 4)
        token.cancel()
    }

    func testRecordingDoesNotActAsAWindowAndConsumersUnionTheirTargets() {
        for interval in [1.0, 2.0] {
            var schedule = SamplingSchedule()
            schedule.interval = interval
            let one = UUID(), two = UUID(), panel = UUID()
            schedule.recording = true
            XCTAssertTrue(schedule.isBackground && schedule.demand.processes)
            XCTAssertEqual(schedule.cadence, interval * 2)
            schedule.update(id: one, consumer: .compare([7, 8]))
            schedule.update(id: two, consumer: .compare([8, 9]))
            schedule.update(id: panel, tab: .cpu, compact: true)
            XCTAssertEqual(schedule.cadence, interval)
            XCTAssertEqual(schedule.demand, SamplingDemand(cpuRows: 5, recording: true, comparisonPIDs: [7, 8, 9]))
            schedule.update(id: one, consumer: nil)
            XCTAssertEqual(schedule.demand.comparisonPIDs, [8, 9])
            schedule.update(id: two, consumer: nil)
            schedule.update(id: panel, consumer: nil)
            XCTAssertTrue(schedule.isBackground)
            XCTAssertEqual(schedule.cadence, interval * 2)
            XCTAssertEqual(schedule.demand, SamplingDemand(recording: true))
            schedule.recording = false
            XCTAssertFalse(schedule.demand.processes)
        }
    }

    @MainActor
    func testDeadlinesIgnoreWallClockAndNeverResumeExpiredWorkOnWake() async throws {
        var now = ContinuousClock.now
        var scans = 0
        let source = ProcessSampler(listPIDs: { scans += 1; return [getpid()] }, resolve: { _ in ("a", "A", nil) })
        let sampler = MetricsSampler(processSampler: source, readLoad: { _ in (CPUSnapshot(), MemorySnapshot()) })
        let store = MetricsStore(sampler: sampler, continuousNow: { now })
        defer { store.shutdown() }
        await sample(store) { store.start(interval: 60) }
        for length in RecordingLength.allCases {
            let before = scans
            await sample(store) { store.startRecording(length) }
            let session = try XCTUnwrap(store.recording)
            XCTAssertEqual(session.remaining(at: now), Double(length.rawValue * 60))
            store.startRecording(.hour)
            XCTAssertEqual(store.recording?.id, session.id)
            now = now.advanced(by: .seconds(length.rawValue * 60 - 1))
            await sample(store) { store.didWake() }
            XCTAssertEqual(scans, before + 2)
            XCTAssertEqual(store.recording?.remaining(at: now), 1)
            XCTAssertEqual(store.processHistory.latest?.session, session.id)
            XCTAssertTrue(store.processHistory.latest?.rankings.cpu.isEmpty == true)
            now = now.advanced(by: .seconds(1))
            await sample(store) { store.didWake() }
            XCTAssertNil(store.recording)
            XCTAssertEqual(scans, before + 2)
            await sample(store) { store.startRecording(length) }
            XCTAssertNotEqual(store.recording?.id, session.id)
            store.stopRecording()
            await sample(store) { store.didWake() }
            XCTAssertNil(store.recording)
            XCTAssertEqual(scans, before + 3)
        }
        await sample(store) { store.startRecording(.thirty) }
        now = now.advanced(by: .seconds(2400))
        let before = scans
        await sample(store) { store.didWake() }
        XCTAssertEqual(scans, before)
        XCTAssertNil(store.recording)
    }

    @MainActor
    func testLateSampleCannotWriteAfterStopOrIntoNewSession() async throws {
        let entered = expectation(description: "prior recording blocked")
        let release = DispatchSemaphore(value: 0)
        var turn = 0
        let source = ProcessSampler(listPIDs: {
            turn += 1
            if turn == 1 {
                entered.fulfill()
                _ = release.wait(timeout: .now() + 5)
            }
            return [getpid()]
        }, resolve: { _ in ("local", "Local", nil) })
        let sampler = MetricsSampler(processSampler: source, readLoad: { _ in (CPUSnapshot(), MemorySnapshot()) })
        let store = MetricsStore(sampler: sampler)
        defer { store.shutdown() }
        store.start(interval: 60)
        store.startRecording(.fifteen)
        await fulfillment(of: [entered], timeout: 4)
        let original = store.recording?.id
        store.stopRecording()
        store.startRecording(.thirty)
        let accepted = try XCTUnwrap(store.recording?.id)
        XCTAssertNotEqual(original, accepted)
        let finished = expectation(description: "old and new sample return")
        finished.expectedFulfillmentCount = 2
        var counts: [Int] = []
        let token = store.$snapshot.dropFirst().sink { frame in
            counts.append(store.processHistory.count)
            XCTAssertNil(frame.recorded)
            finished.fulfill()
        }
        release.signal()
        await fulfillment(of: [finished], timeout: 4)
        token.cancel()
        XCTAssertEqual(counts, [0, 1])
        XCTAssertEqual(store.processHistory.latest?.session, accepted)
        XCTAssertTrue(store.processHistory.latest?.rankings.cpu.isEmpty == true)
        XCTAssertEqual(turn, 2)
    }

    @MainActor
    func testTwoAlertsAndAllVisibleConsumersShareOneScanThenGoIdle() async {
        var tick = -1, scans = 0, notices = 0
        let source = ProcessSampler(listPIDs: { scans += 1; return [getpid()] }, resolve: { _ in ("a", "App", nil) })
        let sampler = MetricsSampler(processSampler: source, clock: {
            tick += 1
            return SampleTime(date: Date(timeIntervalSince1970: Double(tick)), uptime: Double(tick))
        }, readLoad: { _ in
            var memory = MemorySnapshot()
            memory.pressure = tick == 0 ? .normal : .warning
            return (CPUSnapshot(state: .ready, totalPercent: 98), memory)
        })
        let store = MetricsStore(sampler: sampler)
        defer { store.shutdown() }
        store.onNotice = { _ in notices += 1 }
        store.configureAlerts(AlertRules(recordSeconds: 1, notifySeconds: 1), notifications: false)
        let consumers: [SamplingConsumer] = [.page(.memory, compact: true), .processList,
                                             .page(.cpu, compact: false), .compare([getpid()])]
        let ids = consumers.map { _ in UUID() }
        await sample(store) {
            store.start(interval: 60)
            store.startRecording(.thirty)
        }
        XCTAssertEqual(scans, 1)
        XCTAssertNil(store.snapshot.allProcesses)
        await sample(store) {
            for (id, consumer) in zip(ids, consumers) { store.updateConsumer(id: id, consumer: consumer) }
        }
        XCTAssertEqual(scans, 2)
        XCTAssertEqual(store.incidents.events.count, 2)
        XCTAssertEqual(store.processHistory.count, 2)
        XCTAssertNotNil(store.processHistory.latest?.rankings.cpu.first)
        XCTAssertNotNil(store.snapshot.comparisons?.rows[getpid()])
        XCTAssertNotNil(store.snapshot.allProcesses?.first)
        XCTAssertEqual(store.snapshot.cpu.topProcesses.count, 1)
        XCTAssertEqual(store.snapshot.memory.topProcesses.count, 1)
        for id in ids { store.updateConsumer(id: id, consumer: nil) }
        await sample(store) { store.didWake() }
        XCTAssertEqual(scans, 3)
        XCTAssertEqual(store.processHistory.count, 3)
        XCTAssertNil(store.snapshot.comparisons)
        XCTAssertNil(store.snapshot.allProcesses)
        store.stopRecording()
        await sample(store) { store.didWake() }
        XCTAssertEqual(scans, 3)
        XCTAssertEqual(notices, 0)
        XCTAssertEqual(store.processHistory.count, 3)
        store.shutdown()
        XCTAssertNil(store.recording)
        XCTAssertEqual(store.processHistory.count, 0)
        XCTAssertTrue(store.incidents.events.isEmpty)
    }
}
