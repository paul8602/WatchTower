import AppKit
import Combine
import XCTest
@testable import WatchTower

final class MetricsStoreTests: XCTestCase {
    private final class Count: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        @discardableResult
        func increment() -> Int { lock.withLock { count += 1; return count } }
    }

    @MainActor
    func testBusySamplingCoalescesWindowsAndDiscardsPreWakeResult() async {
        let entered = expectation(description: "first clock read")
        let release = DispatchSemaphore(value: 0)
        let reads = Count()
        // Coalescing depends on the clock, not the number of apps or IconServices on the runner.
        let process = ProcessSampler(listPIDs: { [getpid()] }, resolve: { _ in ("self", "Self", nil) })
        let sampler = MetricsSampler(processSampler: process) {
            let turn = reads.increment()
            if turn == 1 {
                entered.fulfill()
                _ = release.wait(timeout: .now() + 4)
            }
            return SampleTime(date: Date(timeIntervalSince1970: Double(turn)), uptime: Double(turn))
        }
        let store = MetricsStore(sampler: sampler)
        let finished = expectation(description: "post-wake read")
        var samples: [MetricsSnapshot] = []
        let token = store.$snapshot.dropFirst().sink { snapshot in
            samples.append(snapshot)
            finished.fulfill()
        }
        store.start(interval: 60)
        store.start(interval: 60)
        await fulfillment(of: [entered], timeout: 3)
        let one = UUID(), two = UUID(), panel = UUID()
        for _ in 0..<20 {
            store.updateConsumer(id: one, tab: .memory, compact: false)
            store.updateConsumer(id: two, tab: .cpu, compact: false)
            store.updateConsumer(id: panel, tab: .cpu, compact: true)
            store.updateConsumer(id: panel, tab: nil, compact: true)
            store.updateConsumer(id: two, tab: nil, compact: false)
        }
        store.didWake()
        release.signal()
        await fulfillment(of: [finished], timeout: 4)
        token.cancel()
        XCTAssertEqual(reads.value, 2)
        XCTAssertEqual(samples.count, 1)
        XCTAssertEqual(samples.first?.timestamp.timeIntervalSince1970, 2)
        XCTAssertEqual(samples.first?.startsNewSeries, true)
        XCTAssertTrue(store.cpuHistory.isEmpty)
    }

    @MainActor
    func testCaptureRequestsShareOneWarmupAndOneDeltaThenStop() async {
        let scans = Count()
        let lists = ProcessSampler(listPIDs: {
            scans.increment()
            return [getpid()]
        }, resolve: { _ in ("self", "Self", nil) })
        let store = MetricsStore(sampler: MetricsSampler(processSampler: lists))
        let captured = expectation(description: "two consumers of the same capture")
        captured.expectedFulfillmentCount = 2
        var captures: [MetricsSnapshot] = []
        store.start(interval: 1)
        for _ in 0..<2 {
            store.requestProcessSnapshot { snapshot in
                captures.append(snapshot)
                captured.fulfill()
            }
        }
        await fulfillment(of: [captured], timeout: 6)
        XCTAssertEqual(scans.value, 2)
        XCTAssertEqual(captures.count, 2)
        XCTAssertEqual(captures.first?.timestamp, captures.last?.timestamp)
        XCTAssertEqual(captures.first?.cpu.topProcesses.first?.name, "Self")
        XCTAssertEqual(captures.first?.memory.topProcesses.first?.name, "Self")
        XCTAssertTrue(store.snapshot.memory.topProcesses.isEmpty)
        XCTAssertTrue(store.snapshot.cpu.topProcesses.isEmpty)
        let idle = expectation(description: "return to system-only sampling")
        let token = store.$snapshot.dropFirst().sink { _ in idle.fulfill() }
        await fulfillment(of: [idle], timeout: 5)
        token.cancel()
        XCTAssertEqual(scans.value, 2)
    }

    @MainActor
    func testVolumeNotificationsReopeningAndNoWorkWhileHidden() async {
        let queries = Count()
        let disk = DiskSampler {
            let number = queries.increment()
            return [DiskVolumeMetric(name: "vol-\(number)", path: "/", totalBytes: 5000, freeBytes: 4000)]
        }
        let store = MetricsStore(sampler: MetricsSampler(diskSampler: disk))
        let id = UUID()
        func next(_ action: () -> Void) async {
            let event = expectation(description: "updated snapshot")
            let token = store.$snapshot.dropFirst().sink { _ in event.fulfill() }
            action()
            await fulfillment(of: [event], timeout: 3)
            token.cancel()
        }
        await next {
            store.start(interval: 60)
            store.updateConsumer(id: id, tab: .disk, compact: false)
        }
        XCTAssertEqual(store.snapshot.disk.volumes.first?.name, "vol-1")
        for event in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            await next { NSWorkspace.shared.notificationCenter.post(name: event, object: nil) }
        }
        XCTAssertEqual(store.snapshot.disk.volumes.first?.name, "vol-3")
        await next {
            store.updateConsumer(id: id, tab: .network, compact: false)
            store.volumesChanged()
        }
        XCTAssertTrue(store.snapshot.disk.volumes.isEmpty)
        XCTAssertEqual(queries.value, 3)
        await next { store.updateConsumer(id: id, tab: .disk, compact: false) }
        XCTAssertEqual(store.snapshot.disk.volumes.first?.name, "vol-4")
        XCTAssertFalse(store.snapshot.startsNewSeries)
    }
}
